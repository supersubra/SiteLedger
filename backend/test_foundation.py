"""Additive masters, work breakdowns and exact contractor package access."""
import base64
import hashlib
import os
import sqlite3
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from uuid import uuid4

import httpx

from backend.app import Allowance, BUILDING, PROJECT, app, initialize, password_digest, transaction


class ProjectFoundation(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        env = patch.dict(os.environ, SITELEDGER_DB=str(Path(self.folder.name) / "ledger.sqlite"),
                         SITELEDGER_DEMO_PASSWORD="test")
        env.start()
        self.addCleanup(env.stop)
        initialize()
        self.api = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://demo")
        self.addAsyncCleanup(self.api.aclose)
        self.headers = {}
        for account in ("headoffice", "technician", "supervisor", "siteengineer", "pm"):
            await self.login(account, "test")

    async def login(self, account, password="personal"):
        result = await self.api.post("/v1/login", json={"account": account, "password": password})
        self.assertEqual(result.status_code, 200, result.text)
        self.headers[account] = {"Authorization": "Bearer " + result.json()["token"]}
        return result.json()

    async def get(self, path, actor="headoffice", **params):
        return await self.api.get("/v1/" + path, params=params, headers=self.headers[actor])

    async def office(self, path, data):
        return await self.api.post("/v1/office/" + path, json=data, headers=self.headers["headoffice"])

    async def node(self, name, parent_id=None, project=PROJECT):
        response = await self.office("work-packages", {"project": project, "name": name, "parent_id": parent_id})
        self.assertEqual(response.status_code, 200, response.text)
        return response.json()

    async def contractor(self, account, company_name):
        company = await self.office("contractors", {"name": company_name, "trade": "Electrical"})
        self.assertEqual(company.status_code, 200, company.text)
        company = company.json()
        salt = "af" * 16
        credential = salt + ":" + password_digest("personal", salt)
        with transaction() as db:
            db.execute("INSERT INTO accounts VALUES(?,?,?)", (account, "contractor", credential))
            db.execute("INSERT INTO contractor_accounts(account,contractor_id) VALUES(?,?)", (account, company["id"]))
        await self.login(account)
        return company

    async def grant(self, account, package_id, assigned=True):
        response = await self.office("package-assignments", {
            "account": account, "package_id": package_id, "assigned": assigned})
        self.assertEqual(response.status_code, 200, response.text)

    def claim_payload(self):
        return dict(client_id=str(uuid4()), project=PROJECT, building=BUILDING, kind="Daily",
                    expense_date="2026-12-01", days=3, rate_paise=40000, description="Site stay",
                    filename="voucher.pdf", receipt=base64.b64encode(b"%PDF-demo").decode())

    async def test_master_validation_duplicates_and_office_only_access(self):
        for resource in ("customers", "contractors"):
            for name in (" ", "bad\nname", "x" * 121):
                self.assertEqual((await self.office(resource, {"name": name})).status_code, 422)
            created = await self.office(resource, {"name": "  MNO Electrical  "})
            self.assertEqual(created.status_code, 200, created.text)
            self.assertEqual(created.json()["name"], "MNO Electrical")
            self.assertIsInstance(created.json()["id"], int)
            duplicate = await self.office(resource, {"name": "mno electrical"})
            self.assertEqual(duplicate.status_code, 409)
            rows = (await self.get("office/" + resource)).json()
            self.assertEqual(rows, [created.json()])
        for actor in (None, "technician", "supervisor", "siteengineer", "pm"):
            headers = self.headers.get(actor, {})
            expected = 401 if actor is None else 403
            for path in ("customers", "contractors", "project-settings", "work-packages",
                         "package-assignments", "contractor-accounts"):
                response = await self.api.get("/v1/office/" + path,
                                              params={"project": PROJECT}, headers=headers)
                self.assertEqual(response.status_code, expected, (actor, path, response.text))
            for path, body in (("customers", {"name": "Blocked"}),
                               ("contractors", {"name": "Blocked"}),
                               ("project-settings", {"project": PROJECT, "customer_id": None, "breakdown_depth": 2}),
                               ("work-packages", {"project": PROJECT, "name": "Blocked", "parent_id": None}),
                               ("package-assignments", {"account": "technician", "package_id": 1, "assigned": True})):
                response = await self.api.post("/v1/office/" + path, json=body, headers=headers)
                self.assertEqual(response.status_code, expected, (actor, path, response.text))

    async def test_customer_link_depth_and_hierarchy_invariants(self):
        defaults = (await self.get("office/project-settings", project=PROJECT)).json()
        self.assertEqual(defaults, {"project": PROJECT, "customer_id": None, "breakdown_depth": 3})
        customer = (await self.office("customers", {"name": "CityCare", "contact": "Accounts"})).json()
        settings = {"project": PROJECT, "customer_id": customer["id"], "breakdown_depth": 2}
        response = await self.office("project-settings", settings)
        self.assertEqual(response.status_code, 200, response.text)
        self.assertEqual((await self.get("office/project-settings", project=PROJECT)).json(), settings)
        root = await self.node("Internal electrification")
        leaf = await self.node("Lighting", root["id"])
        self.assertEqual((root["level"], leaf["level"]), (1, 2))
        self.assertEqual(leaf["parent_id"], root["id"])
        self.assertEqual((await self.office("work-packages", {
            "project": PROJECT, "parent_id": leaf["id"], "name": "Too deep"})).status_code, 422)
        self.assertEqual((await self.office("work-packages", {
            "project": PROJECT, "parent_id": root["id"], "name": " lighting "})).status_code, 409)
        second = await self.node("Fire and ELV")
        await self.node("Lighting", second["id"])  # Duplicate names under different parents are valid.
        self.assertEqual((await self.office("project-settings", dict(settings, breakdown_depth=3))).status_code, 409)
        self.assertEqual((await self.office("project-settings", settings)).status_code, 200)
        self.assertEqual((await self.office("project-settings", dict(settings, customer_id=None))).status_code, 200)
        self.assertEqual((await self.office("project-settings", dict(settings, customer_id=999999))).status_code, 404)
        self.assertEqual((await self.office("projects", {"project": "Other", "buildings": ["Main"]})).status_code, 200)
        self.assertEqual((await self.office("work-packages", {
            "project": "Other", "parent_id": root["id"], "name": "Cross-project"})).status_code, 422)
        other_root = await self.node("Internal", project="Other")
        other_sub = await self.node("Power", other_root["id"], project="Other")
        other_leaf = await self.node("Sockets", other_sub["id"], project="Other")
        self.assertEqual(other_leaf["level"], 3)
        self.assertEqual((await self.office("work-packages", {
            "project": "Other", "parent_id": other_leaf["id"], "name": "Fourth"})).status_code, 422)
        for resource in ("project-settings", "work-packages", "package-assignments"):
            self.assertEqual((await self.get("office/" + resource, project="Missing")).status_code, 404)
        for depth in (1, 4, "2", True):
            self.assertEqual((await self.office("project-settings", dict(settings, breakdown_depth=depth))).status_code, 422)
        for name in ("", "bad\nname", "x" * 121):
            self.assertEqual((await self.office("work-packages", {
                "project": PROJECT, "name": name, "parent_id": None})).status_code, 422)

    async def test_identifier_validation_rejects_coercion_and_sqlite_overflow(self):
        for value in (True, "1", 1.5, 0, -1, 2 ** 63):
            for path, body in (
                ("project-settings", {"project": PROJECT, "customer_id": value, "breakdown_depth": 3}),
                ("work-packages", {"project": PROJECT, "name": "Unsafe parent", "parent_id": value}),
                ("package-assignments", {"account": "missing", "package_id": value, "assigned": True}),
            ):
                response = await self.office(path, body)
                self.assertEqual(response.status_code, 422, (path, value, response.text))
        self.assertEqual((await self.get("office/work-packages", project=PROJECT)).json(), [])

    async def test_exact_package_grants_live_revocation_and_identity_isolation(self):
        company = await self.contractor("mno.one", "MNO Cabling")
        await self.contractor("other.one", "Other Electrical")
        parent = await self.node("Internal electrification")
        child = await self.node("Earthing", parent["id"])
        hidden = await self.node("Power", parent["id"])
        await self.grant("mno.one", parent["id"])
        await self.grant("mno.one", parent["id"])  # Idempotent grant under an already-issued token.
        visible = (await self.get("contractor/packages", "mno.one")).json()
        self.assertEqual(visible, [{key: parent[key] for key in ("id", "project", "level", "name")}])
        self.assertNotIn("parent_id", visible[0])
        self.assertEqual((await self.get("contractor/packages", "other.one")).json(), [])
        await self.grant("mno.one", child["id"])
        await self.grant("mno.one", parent["id"], False)
        visible = (await self.get("contractor/packages", "mno.one")).json()
        self.assertEqual([node["id"] for node in visible], [child["id"]])
        self.assertNotIn(hidden["id"], [node["id"] for node in visible])
        records = (await self.get("office/package-assignments", project=PROJECT)).json()
        self.assertEqual(records, [{"account": "mno.one", "package_id": child["id"]}])
        accounts = (await self.get("office/contractor-accounts")).json()
        self.assertIn({"account": "mno.one", "contractor_id": company["id"],
                       "contractor_name": "MNO Cabling"}, accounts)
        self.assertTrue(all(set(row) == {"account", "contractor_id", "contractor_name"} for row in accounts))
        employees = (await self.get("office/employees")).json()
        self.assertNotIn("mno.one", [row["account"] for row in employees])
        await self.grant("mno.one", child["id"], False)
        await self.grant("mno.one", child["id"], False)
        initialize()
        self.assertEqual((await self.get("contractor/packages", "mno.one")).json(), [])
        self.assertEqual((await self.login("mno.one"))["locations"], [])
        for actor in ("technician", "headoffice"):
            self.assertEqual((await self.get("contractor/packages", actor)).status_code, 403)
        response = await self.api.get("/v1/contractor/packages")
        self.assertEqual(response.status_code, 401)

    async def test_package_grants_cannot_promote_employee_or_contractor_project_scope(self):
        await self.contractor("mno.one", "MNO Cabling")
        package = await self.node("Earthing")
        for account, package_id, assigned, expected in (("technician", package["id"], True, 404),
                                                       ("missing", package["id"], True, 404),
                                                       ("mno.one", 999999, True, 404),
                                                       ("mno.one", package["id"], "false", 422)):
            response = await self.office("package-assignments", {
                "account": account, "package_id": package_id, "assigned": assigned})
            self.assertEqual(response.status_code, expected, response.text)
        await self.grant("mno.one", package["id"])
        response = await self.office("assignments", {"account": "mno.one", "project": PROJECT, "assigned": True})
        self.assertEqual(response.status_code, 422)
        # Even a stale legacy project assignment cannot grant contractor employee privileges.
        with transaction() as db:
            db.execute("INSERT INTO assignments VALUES(?,?)", ("mno.one", PROJECT))
        claim = await self.api.post("/v1/claims", json=self.claim_payload(), headers=self.headers["technician"])
        self.assertEqual(claim.status_code, 200, claim.text)
        number = claim.json()["id"]
        self.assertEqual((await self.get("me", "mno.one")).json()["locations"], [])
        self.assertEqual((await self.get("claims", "mno.one")).json(), [])
        self.assertEqual((await self.get(f"claims/{number}/receipt", "mno.one")).status_code, 404)
        self.assertEqual((await self.api.post(f"/v1/claims/{number}/decision", headers=self.headers["mno.one"],
                                              json={"action": "Approve", "version": 1})).status_code, 404)
        self.assertEqual((await self.api.post("/v1/claims", headers=self.headers["mno.one"],
                                              json=self.claim_payload())).status_code, 403)
        self.assertEqual((await self.get("comparison", "mno.one", project=PROJECT, building=BUILDING)).status_code, 422)
        for path in ("customers", "contractors", "projects", "employees", "contractor-accounts",
                     "work-packages", "project-settings", "package-assignments"):
            self.assertEqual((await self.get("office/" + path, "mno.one", project=PROJECT)).status_code, 403)
        self.assertEqual((await self.get("me", "technician")).json()["locations"],
                         [{"project": PROJECT, "building": BUILDING}])

    async def test_existing_paid_claim_survives_additive_schema_and_lost_ack_retry(self):
        # Create the schema shipped before masters/packages, with a real serialized historical claim.
        old_path = str(Path(self.folder.name) / "legacy.sqlite")
        payload = self.claim_payload()
        serialized = Allowance(**payload).model_dump_json()
        digest = hashlib.sha256(serialized.encode()).hexdigest()
        with sqlite3.connect(old_path) as db:
            db.executescript("""
                CREATE TABLE accounts(id TEXT PRIMARY KEY, role TEXT NOT NULL, credential TEXT);
                CREATE TABLE buildings(project TEXT,building TEXT,PRIMARY KEY(project,building));
                CREATE TABLE assignments(account TEXT,project TEXT,PRIMARY KEY(account,project));
                CREATE TABLE sessions(token TEXT PRIMARY KEY,actor TEXT,expires INTEGER);
                CREATE TABLE claims(id INTEGER PRIMARY KEY,client_id TEXT UNIQUE NOT NULL,owner TEXT NOT NULL,
                    digest TEXT NOT NULL,details TEXT NOT NULL,amount INTEGER NOT NULL,status TEXT NOT NULL,
                    reviewer TEXT,version INTEGER NOT NULL);
                CREATE TABLE events(claim INTEGER,version INTEGER,actor TEXT,action TEXT,
                    at TEXT DEFAULT CURRENT_TIMESTAMP,PRIMARY KEY(claim,version));
                CREATE TABLE payments(claim INTEGER PRIMARY KEY,paid_on TEXT,reference TEXT);
                CREATE TABLE postings(claim INTEGER PRIMARY KEY,project TEXT,building TEXT,head TEXT,amount INTEGER);
            """)
            db.execute("INSERT INTO accounts VALUES('technician','technician',NULL)")
            db.execute("INSERT INTO buildings VALUES(?,?)", (PROJECT, BUILDING))
            db.execute("INSERT INTO assignments VALUES('technician',?)", (PROJECT,))
            db.execute("INSERT INTO claims VALUES(1,?,'technician',?,?,120000,'Paid',NULL,5)",
                       (payload["client_id"], digest, serialized))
            db.execute("INSERT INTO payments VALUES(1,'2026-12-01','LEGACY')")
            db.execute("INSERT INTO postings VALUES(1,?,?,'Site overhead',120000)", (PROJECT, BUILDING))
            db.execute("INSERT INTO events(claim,version,actor,action) VALUES(1,5,'headoffice','Pay')")
        with patch.dict(os.environ, SITELEDGER_DB=old_path):
            initialize()
            await self.login("technician", "test")
            await self.login("headoffice", "test")
            customer = (await self.office("customers", {"name": "Historical customer"})).json()
            settings = {"project": PROJECT, "customer_id": customer["id"], "breakdown_depth": 2}
            self.assertEqual((await self.office("project-settings", settings)).status_code, 200)
            root = await self.node("Internal")
            leaf = await self.node("Historical cabling", root["id"])
            quotation = {"client_id": str(uuid4()), "project": PROJECT, "description": "After legacy upgrade",
                         "base_revision_id": None, "incorporated_variation_ids": [], "lines": [{
                             "package_id": leaf["id"], "description": "Cable", "cost_head": "Material",
                             "unit": "m", "quantity_milli": 100000, "rate_paise": 8000,
                             "gst_basis_points": 1800, "source_variation_id": None}]}
            original_id = None
            for rate in (8000, 8500):
                quotation["client_id"] = str(uuid4())
                quotation["base_revision_id"] = original_id
                quotation["lines"][0]["rate_paise"] = rate
                created = await self.api.post("/v1/commercial/quotations", json=quotation,
                                              headers=self.headers["headoffice"])
                self.assertEqual(created.status_code, 200, created.text)
                original_id = created.json()["id"]
                for action in ("Submit", "Approve"):
                    approved = await self.api.post(f"/v1/commercial/quotations/{original_id}/decision",
                                                   json={"action": action}, headers=self.headers["headoffice"])
                    self.assertEqual(approved.status_code, 200, approved.text)
            initialize()
            commercial = (await self.get("commercial", project=PROJECT)).json()
            self.assertEqual([q["status"] for q in commercial["quotations"]], ["Superseded", "Approved"])
            self.assertEqual([q["lines"][0]["rate_paise"] for q in commercial["quotations"]], [8000, 8500])
            retry = await self.api.post("/v1/claims", json=payload, headers=self.headers["technician"])
            self.assertEqual(retry.status_code, 200, retry.text)
            self.assertEqual(retry.json()["status"], "Paid")
            payment = await self.api.post("/v1/claims/1/decision", headers=self.headers["headoffice"], json={
                "action": "Pay", "version": 4, "payment_date": "2026-12-01", "reference": "LEGACY"})
            self.assertEqual(payment.status_code, 200, payment.text)
            with transaction() as db:
                row = db.execute("SELECT details,digest,client_id,amount,version FROM claims WHERE id=1").fetchone()
                self.assertEqual(tuple(row), (serialized, digest, payload["client_id"], 120000, 5))
                self.assertEqual(tuple(db.execute("SELECT COUNT(*),SUM(amount) FROM postings").fetchone()), (1, 120000))
                self.assertEqual(tuple(db.execute("SELECT account,project FROM assignments").fetchone()),
                                 ("technician", PROJECT))
            total = (await self.get("comparison")).json()
            self.assertEqual((total["postings"], total["actual_paise"]), (1, 120000))

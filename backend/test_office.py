"""Office management and live authorization regression tests against the real API."""
import base64
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from uuid import uuid4

import httpx

from backend.app import BUILDING, PROJECT, app, initialize, password_digest, transaction


class OfficeManagement(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        env = patch.dict(os.environ, SITELEDGER_DB=str(Path(folder.name) / "ledger.sqlite"),
                         SITELEDGER_DEMO_PASSWORD="test")
        env.start()
        self.addCleanup(env.stop)
        initialize()
        self.api = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://demo")
        self.addAsyncCleanup(self.api.aclose)
        self.headers = {}
        salt = "ac" * 16
        credential = salt + ":" + password_digest("personal", salt)
        with transaction() as db:
            for account, role in (("field.one", "technician"), ("field.two", "technician"),
                                  ("site.lead", "supervisor"), ("site.eng", "siteengineer")):
                db.execute("INSERT INTO accounts VALUES(?,?,?)", (account, role, credential))
        for account in ("headoffice", "technician", "supervisor", "siteengineer", "pm",
                        "field.one", "field.two", "site.lead", "site.eng"):
            response = await self.api.post("/v1/login", json={
                "account": account, "password": "personal" if "." in account else "test"})
            self.assertEqual(response.status_code, 200, response.text)
            self.headers[account] = {"Authorization": "Bearer " + response.json()["token"]}

    async def office(self, path, body):
        return await self.api.post("/v1/office/" + path, json=body, headers=self.headers["headoffice"])

    async def assign(self, account, project, assigned=True):
        response = await self.office("assignments", {"account": account, "project": project,
                                                       "assigned": assigned})
        self.assertEqual(response.status_code, 200, response.text)

    def payload(self, project, building):
        return dict(client_id=str(uuid4()), project=project, building=building,
                    kind="Daily", expense_date="2026-12-01", days=3, rate_paise=40000,
                    description="Site stay", filename="voucher.pdf",
                    receipt=base64.b64encode(b"%PDF-demo").decode())

    async def test_office_authentication_validation_and_catalog(self):
        writes = [("projects", {"project": "New job", "buildings": ["Main"]}),
                  ("buildings", {"project": PROJECT, "building": "New"}),
                  ("assignments", {"project": PROJECT, "account": "field.one", "assigned": True})]
        for account in (None, "technician", "supervisor", "siteengineer", "pm", "field.one"):
            headers = self.headers.get(account, {})
            expected = 401 if account is None else 403
            for path in ("projects", "employees"):
                response = await self.api.get("/v1/office/" + path, headers=headers)
                self.assertEqual(response.status_code, expected)
            for path, body in writes:
                response = await self.api.post("/v1/office/" + path, headers=headers, json=body)
                self.assertEqual(response.status_code, expected)

        for body in ({"project": " ", "buildings": ["Main"]},
                     {"project": "New job", "buildings": []},
                     {"project": "New job", "buildings": ["Main", " Main "]},
                     {"project": "Bad\nname", "buildings": ["Main"]},
                     {"project": "x" * 121, "buildings": ["Main"]},
                     {"project": "New job", "buildings": [""]}):
            self.assertEqual((await self.office("projects", body)).status_code, 422)
        created = await self.office("projects", {"project": " New job ", "buildings": [" Main ", "Annex"]})
        self.assertEqual(created.json(), {"project": "New job", "buildings": ["Annex", "Main"]})
        duplicate = await self.office("projects", {"project": "New job", "buildings": ["Other"]})
        self.assertEqual(duplicate.status_code, 409)
        self.assertEqual((await self.office("buildings", {"project": "Missing", "building": "A"})).status_code, 404)
        self.assertEqual((await self.office("buildings", {"project": "New job", "building": " "})).status_code, 422)
        self.assertEqual((await self.office("buildings", {"project": "New job", "building": "Main"})).status_code, 409)
        self.assertEqual((await self.office("buildings", {"project": "New job", "building": "Workshop"})).status_code, 200)
        projects = (await self.api.get("/v1/office/projects", headers=self.headers["headoffice"])).json()
        self.assertIn({"project": "New job", "buildings": ["Annex", "Main", "Workshop"]}, projects)
        for account, project, assigned, status in (("missing", "New job", True, 404),
                                                  ("field.one", "Missing", True, 404),
                                                  ("field.one", "New job", "false", 422)):
            response = await self.office("assignments", {"account": account, "project": project, "assigned": assigned})
            self.assertEqual(response.status_code, status)
        for assigned in (True, True, False, False):
            await self.assign("field.one", "New job", assigned)
        employees = (await self.api.get("/v1/office/employees", headers=self.headers["headoffice"])).json()
        self.assertTrue(all(set(employee) == {"account", "role", "projects"} for employee in employees))
        self.assertIn({"account": "field.one", "role": "technician", "projects": []}, employees)

    async def test_two_jobs_and_revocation_during_existing_sessions(self):
        jobs = (("Coimbatore hospital", "Main"), ("Coimbatore factory", "Workshop"))
        for project, building in jobs:
            self.assertEqual((await self.office("projects", {"project": project, "buildings": [building]})).status_code, 200)
        for account, project in (("field.one", jobs[0][0]), ("field.two", jobs[1][0]),
                                 ("site.lead", jobs[0][0]), ("site.eng", jobs[0][0])):
            await self.assign(account, project)
        for account, (project, building) in zip(("field.one", "field.two"), jobs):
            # The token predates the assignment; both existing session and fresh login reflect it.
            expected = [{"project": project, "building": building}]
            me = await self.api.get("/v1/me", headers=self.headers[account])
            self.assertEqual(me.json()["locations"], expected)
            login = await self.api.post("/v1/login", json={"account": account, "password": "personal"})
            self.assertEqual(login.json()["locations"], expected)
        first, second = (self.payload(*job) for job in jobs)
        claim = (await self.api.post("/v1/claims", json=first, headers=self.headers["field.one"])).json()
        other = await self.api.post("/v1/claims", json=second, headers=self.headers["field.two"])
        self.assertEqual(other.status_code, 200, other.text)
        rows = (await self.api.get("/v1/claims", headers=self.headers["field.one"])).json()
        self.assertEqual([row["id"] for row in rows], [claim["id"]])
        receipt_path = f"/v1/claims/{claim['id']}/receipt"
        decision_path = f"/v1/claims/{claim['id']}/decision"
        self.assertEqual((await self.api.get(receipt_path, headers=self.headers["field.two"])).status_code, 404)
        self.assertEqual((await self.api.post("/v1/claims", json=first, headers=self.headers["field.two"])).status_code, 422)
        queued = self.payload(*jobs[0])
        # Revoke access using Head Office, retaining each employee's already-issued token.
        for account in ("field.one", "site.lead"):
            await self.assign(account, jobs[0][0], False)
            self.assertEqual((await self.api.get("/v1/me", headers=self.headers[account])).json()["locations"], [])
            self.assertEqual((await self.api.get("/v1/claims", headers=self.headers[account])).json(), [])
            self.assertEqual((await self.api.get(receipt_path, headers=self.headers[account])).status_code, 404)
            forbidden = await self.api.post(decision_path, json={"action": "Approve", "version": 1},
                                            headers=self.headers[account])
            self.assertEqual(forbidden.status_code, 404)
            comparison = await self.api.get("/v1/comparison", params={"project": jobs[0][0], "building": jobs[0][1]},
                                            headers=self.headers[account])
            self.assertEqual(comparison.status_code, 422)
        for payload in (queued, first):  # Includes a lost-acknowledgment retry of an existing claim.
            response = await self.api.post("/v1/claims", json=payload, headers=self.headers["field.one"])
            self.assertEqual(response.status_code, 422)
            self.assertIn("saved claims", response.json()["detail"])
        with transaction() as db:
            self.assertEqual(db.execute("SELECT COUNT(*) FROM claims").fetchone()[0], 2)
        # History and serialized project identity survive revocation and later reassignment.
        initialize()
        await self.assign("field.one", jobs[0][0])
        await self.assign("site.lead", jobs[0][0])
        retry = await self.api.post("/v1/claims", json=first, headers=self.headers["field.one"])
        self.assertEqual(retry.json(), claim)
        for actor, action in (("site.lead", "Approve"), ("site.eng", "Approve"),
                              ("headoffice", "Mark payable"), ("headoffice", "Pay")):
            extra = {"payment_date": "2026-12-01", "reference": "OFFICE-TEST"} if action == "Pay" else {}
            response = await self.api.post(decision_path, headers=self.headers[actor],
                                            json={"action": action, "version": claim["version"], **extra})
            self.assertEqual(response.status_code, 200, response.text)
            claim = response.json()
        self.assertEqual((claim["project"], claim["building"]), jobs[0])
        with transaction() as db:
            posting = db.execute("SELECT * FROM postings WHERE claim=?", (claim["id"],)).fetchone()
            self.assertEqual((posting["project"], posting["building"], posting["amount"]), (*jobs[0], 120000))

    async def test_restart_preserves_revoked_demo_assignments_and_existing_claims(self):
        payload = self.payload(PROJECT, BUILDING)
        claim = (await self.api.post("/v1/claims", json=payload, headers=self.headers["technician"])).json()
        with transaction() as db:
            before = tuple(db.execute("SELECT details,digest FROM claims WHERE id=?", (claim["id"],)).fetchone())
        await self.assign("technician", PROJECT, False)
        initialize()
        self.assertEqual((await self.api.get("/v1/me", headers=self.headers["technician"])).json()["locations"], [])
        retry = await self.api.post("/v1/claims", json=payload, headers=self.headers["technician"])
        self.assertEqual(retry.status_code, 422)
        with transaction() as db:
            after = tuple(db.execute("SELECT details,digest FROM claims WHERE id=?", (claim["id"],)).fetchone())
        self.assertEqual(before, after)
        office_claims = (await self.api.get("/v1/claims", headers=self.headers["headoffice"])).json()
        self.assertEqual(office_claims[0]["id"], claim["id"])

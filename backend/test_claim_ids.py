"""Claim lookups validate SQLite IDs before querying while preserving record scope."""
import base64
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from uuid import uuid4

import httpx

from backend.app import BUILDING, PROJECT, app, initialize, password_digest, transaction


class ClaimIdentifiers(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        env = patch.dict(os.environ, SITELEDGER_DB=str(Path(folder.name) / "claims.sqlite"),
                         SITELEDGER_DEMO_PASSWORD="test")
        env.start()
        self.addCleanup(env.stop)
        initialize()
        salt = "ab" * 16
        credential = salt + ":" + password_digest("test", salt)
        with transaction() as db:
            contractor = db.execute(
                "INSERT INTO contractors(name,name_key,trade) VALUES('MNO','mno','Electrical')"
            ).lastrowid
            db.execute("INSERT INTO accounts VALUES('mno.one','contractor',?)", (credential,))
            db.execute("INSERT INTO contractor_accounts VALUES('mno.one',?)", (contractor,))
            # A stale employee assignment must not make the contractor a claim reviewer.
            db.execute("INSERT INTO assignments VALUES('mno.one',?)", (PROJECT,))
        self.api = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://demo")
        self.addAsyncCleanup(self.api.aclose)
        self.headers = {}
        for account in ("technician", "supervisor", "mno.one"):
            response = await self.api.post("/v1/login", json={"account": account, "password": "test"})
            self.assertEqual(response.status_code, 200, response.text)
            self.headers[account] = {"Authorization": "Bearer " + response.json()["token"]}
        payload = dict(client_id=str(uuid4()), project=PROJECT, building=BUILDING, kind="Daily",
                       expense_date="2026-12-01", days=3, rate_paise=40000, description="Site stay",
                       filename="voucher.pdf", receipt=base64.b64encode(b"%PDF-demo").decode())
        response = await self.api.post("/v1/claims", json=payload, headers=self.headers["technician"])
        self.assertEqual(response.status_code, 200, response.text)
        self.claim = response.json()

    async def lookup(self, identifier, endpoint, actor):
        headers = self.headers.get(actor, {})
        path = f"/v1/claims/{identifier}/{endpoint}"
        if endpoint == "receipt":
            return await self.api.get(path, headers=headers)
        return await self.api.post(path, headers=headers, json={"action": "Approve", "version": 1})

    async def test_invalid_ids_are_validation_errors_for_employee_and_contractor(self):
        for actor in ("supervisor", "mno.one"):
            for identifier in (0, -1, 2 ** 63, 2 ** 100, "not-an-id"):
                for endpoint in ("receipt", "decision"):
                    with self.subTest(actor=actor, identifier=identifier, endpoint=endpoint):
                        response = await self.lookup(identifier, endpoint, actor)
                        self.assertEqual(response.status_code, 422, response.text)
        with transaction() as db:
            self.assertEqual(tuple(db.execute("SELECT status,version FROM claims").fetchone()), ("Submitted", 1))
            self.assertEqual(db.execute("SELECT COUNT(*) FROM events").fetchone()[0], 1)

    async def test_valid_missing_ids_and_contractor_denials_keep_record_scope(self):
        for actor in ("supervisor", "mno.one"):
            for identifier in (999999, 2 ** 63 - 1):
                for endpoint in ("receipt", "decision"):
                    response = await self.lookup(identifier, endpoint, actor)
                    self.assertEqual(response.status_code, 404, response.text)
        for endpoint in ("receipt", "decision"):
            response = await self.lookup(self.claim["id"], endpoint, "mno.one")
            self.assertEqual(response.status_code, 404, response.text)
            response = await self.lookup(self.claim["id"], endpoint, None)
            self.assertEqual(response.status_code, 401, response.text)
        receipt = await self.lookup(self.claim["id"], "receipt", "supervisor")
        self.assertEqual(receipt.status_code, 200, receipt.text)
        self.assertEqual(base64.b64decode(receipt.json()["receipt"]), b"%PDF-demo")
        decision = await self.lookup(self.claim["id"], "decision", "supervisor")
        self.assertEqual(decision.status_code, 200, decision.text)
        self.assertEqual(decision.json()["reviewer"], "siteengineer")
        self.assertEqual(decision.json()["version"], 2)

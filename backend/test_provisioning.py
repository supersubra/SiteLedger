"""Provisioning stays separate from office grants and never expands employee scope."""
import contextlib
import io
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import httpx

from backend.app import app, initialize, password_digest, transaction
from backend.create_contractor_account import main


class ContractorProvisioning(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        env = patch.dict(os.environ, SITELEDGER_DB=str(Path(folder.name) / "ledger.sqlite"))
        env.start()
        self.addCleanup(env.stop)
        initialize()
        with transaction() as db:
            self.contractor_id = db.execute(
                "INSERT INTO contractors(name,name_key,trade) VALUES('MNO Cabling','mno cabling','Cabling')"
            ).lastrowid
        self.api = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://demo")
        self.addAsyncCleanup(self.api.aclose)

    def provision(self, account="MNO.One", contractor_id=None, passwords=("private-pass", "private-pass")):
        args = ["create_contractor_account", account, str(contractor_id or self.contractor_id)]
        with patch("sys.argv", args), patch("getpass.getpass", side_effect=passwords) as prompt:
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                main()
            return prompt.call_count

    async def test_linked_password_account_has_no_initial_grants_or_employee_scope(self):
        self.assertEqual(self.provision(), 2)
        with transaction() as db:
            account = dict(db.execute("SELECT * FROM accounts WHERE id='mno.one'").fetchone())
            link = tuple(db.execute("SELECT * FROM contractor_accounts WHERE account='mno.one'").fetchone())
            self.assertEqual(link, ("mno.one", self.contractor_id))
            self.assertEqual(account["role"], "contractor")
            salt, digest = account["credential"].split(":")
            self.assertEqual(digest, password_digest("private-pass", salt))
            self.assertNotIn("private-pass", account["credential"])
            self.assertEqual(db.execute("SELECT COUNT(*) FROM assignments WHERE account='mno.one'").fetchone()[0], 0)
            self.assertEqual(db.execute("SELECT COUNT(*) FROM package_assignments WHERE account='mno.one'").fetchone()[0], 0)
        response = await self.api.post("/v1/login", json={"account": "MNO.ONE", "password": "private-pass"})
        self.assertEqual(response.status_code, 200, response.text)
        self.assertEqual(response.json()["locations"], [])
        token = {"Authorization": "Bearer " + response.json()["token"]}
        self.assertEqual((await self.api.get("/v1/contractor/packages", headers=token)).json(), [])
        bad = await self.api.post("/v1/login", json={"account": "mno.one", "password": "wrong"})
        self.assertEqual(bad.status_code, 401)

    async def test_invalid_provisioning_never_creates_partial_accounts(self):
        for account, contractor, passwords in (
            ("unknown", 999999, ()),
            ("technician", self.contractor_id, ()),
            ("bad\naccount", self.contractor_id, ()),
            ("mismatch", self.contractor_id, ("first", "different")),
            ("empty", self.contractor_id, ("",)),
        ):
            with self.assertRaises(SystemExit):
                self.provision(account, contractor, passwords)
        with transaction() as db:
            self.assertEqual(db.execute("SELECT COUNT(*) FROM contractor_accounts").fetchone()[0], 0)
            self.assertEqual(db.execute("SELECT COUNT(*) FROM accounts WHERE role='contractor'").fetchone()[0], 0)
        self.provision()
        with self.assertRaises(SystemExit):
            self.provision(passwords=())
        with transaction() as db:
            self.assertEqual(db.execute("SELECT COUNT(*) FROM contractor_accounts").fetchone()[0], 1)

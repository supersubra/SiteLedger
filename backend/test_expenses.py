"""Expense cycles, permissions, routing and one-posting financial invariants."""
import base64
import hashlib
import json
import unittest
from uuid import uuid4

from backend.app import initialize, transaction
from backend import test_workflow as workflow_helpers


class Expenses(unittest.IsolatedAsyncioTestCase):
    asyncSetUp = workflow_helpers.Workflow.asyncSetUp
    payload = workflow_helpers.Workflow.payload
    submit = workflow_helpers.Workflow.submit
    decision = workflow_helpers.Workflow.decision
    comparison = workflow_helpers.Workflow.comparison

    async def create(self, category="Allowance", actor="technician", rate=50000):
        payload = dict(self.payload(1, rate), category=category)
        if category in ("Stay rent", "Tool rental"):
            payload.update(period_start="2026-11-01", period_end="2026-11-30", vendor="Hire vendor")
        if category == "Tool rental":
            payload["tool_reference"] = "SCAFFOLD-1"
        response = await self.api.post("/v1/claims", json=payload, headers=self.headers[actor])
        self.assertEqual(response.status_code, 200, response.text)
        return payload, response.json()

    async def act(self, claim, actor, action, **extra):
        response = await self.decision(claim, actor, action, **extra)
        self.assertEqual(response.status_code, 200, response.text)
        return response.json()

    async def approved(self, category="Allowance", actor="technician", rate=50000):
        payload, claim = await self.create(category, actor, rate)
        while claim["status"] == "Submitted":
            claim = await self.act(claim, claim["reviewer"], "Approve")
        return payload, claim

    async def corrected(self, returned, payload):
        new_payload = dict(payload, client_id=str(uuid4()), description="Corrected details", rate_paise=70000,
                           receipt=base64.b64encode(b"%PDF-corrected").decode())
        body = {"version": returned["version"], "claim": new_payload}
        response = await self.api.post(f"/v1/claims/{returned['id']}/resubmit", json=body,
                                       headers=self.headers["technician"])
        self.assertEqual(response.status_code, 200, response.text)
        return new_payload, body, response.json()

    async def test_six_categories_and_rental_threshold_supervisor_route(self):
        for category in ("Allowance", "Stay rent", "Travel", "Tool rental", "Petty purchase", "Other"):
            for actor in ("technician", "supervisor"):
                _, claim = await self.create(category, actor)
                expected = ["supervisor", "siteengineer"] if actor == "technician" else ["siteengineer"]
                if category == "Tool rental":
                    expected.append("pm")
                self.assertEqual(claim["route"], expected)
                self.assertEqual(claim["reviewer"], expected[0])
                self.assertEqual(claim["missing_reviewers"], [])
                self.assertEqual((await self.decision(claim, actor, "Approve")).status_code, 403)
                for reviewer in expected:
                    claim = await self.act(claim, reviewer, "Approve")
                self.assertEqual(claim["status"], "Approved")
        for paise, reviewers in ((1000000, ["siteengineer"]), (1000001, ["siteengineer", "pm"])):
            _, claim = await self.create(actor="supervisor", rate=paise)
            self.assertEqual(claim["route"], reviewers)

    async def test_return_resubmit_preserves_snapshots_and_lost_ack_retries(self):
        payload, claim = await self.create()
        original_serialized = None
        with transaction() as db:
            original_serialized = tuple(db.execute("SELECT details,digest FROM claims WHERE id=?", (claim["id"],)).fetchone())
        claim = await self.act(claim, "supervisor", "Approve")
        for action in ("Return", "Reject"):
            response = await self.decision(claim, "siteengineer", action, reason="   ")
            self.assertEqual(response.status_code, 422)
        returned = await self.act(claim, "siteengineer", "Return", reason="Correct the amount")
        self.assertEqual(returned["status"], "Returned")
        new_payload, body, revised = await self.corrected(returned, payload)
        self.assertEqual((revised["cycle"], revised["reviewer"], revised["amount"]), (2, "supervisor", 70000))
        self.assertEqual([s["rate_paise"] for s in revised["submissions"]], [50000, 70000])
        self.assertEqual([(e["action"], e["cycle"]) for e in revised["history"]],
                         [("Submit", 1), ("Approve", 1), ("Return", 1), ("Resubmit", 2)])
        self.assertEqual(revised["history"][2]["reason"], "Correct the amount")
        self.assertNotIn("receipt", json.dumps(revised))
        retry = await self.api.post(f"/v1/claims/{returned['id']}/resubmit", json=body,
                                    headers=self.headers["technician"])
        self.assertEqual(retry.json(), revised)
        stale = await self.api.post(f"/v1/claims/{returned['id']}/resubmit",
                                    json=dict(body, claim=dict(new_payload, client_id=str(uuid4()))),
                                    headers=self.headers["technician"])
        self.assertEqual(stale.status_code, 409)
        old_ack = await self.submit(payload)
        self.assertEqual(old_ack.status_code, 200, old_ack.text)
        self.assertEqual(old_ack.json()["client_id"], payload["client_id"])
        self.assertEqual(old_ack.json()["cycle"], 2)
        self.assertEqual((await self.submit(dict(payload, days=2))).status_code, 409)
        wrong_endpoint = await self.submit(new_payload)
        self.assertEqual(wrong_endpoint.status_code, 409)
        for cycle, expected in ((1, payload["receipt"]), (2, new_payload["receipt"])):
            response = await self.api.get(f"/v1/claims/{returned['id']}/receipt?cycle={cycle}", headers=self.headers["supervisor"])
            self.assertEqual(response.json()["receipt"], expected)
        with transaction() as db:
            snapshot = tuple(db.execute("SELECT details,digest FROM claim_submissions WHERE claim=? AND cycle=1", (claim["id"],)).fetchone())
            self.assertEqual(snapshot, original_serialized)
            self.assertEqual(hashlib.sha256(snapshot[0].encode()).hexdigest(), snapshot[1])
        initialize()
        listed = (await self.api.get("/v1/claims", headers=self.headers["technician"])).json()
        self.assertEqual(listed[0], revised)

    async def test_rejections_are_terminal_and_cancellation_is_owner_only_and_unpaid(self):
        _, claim = await self.create()
        self.assertEqual((await self.decision(claim, "supervisor", "Cancel")).status_code, 403)
        rejected = await self.act(claim, "supervisor", "Reject", reason="Duplicate expenditure")
        self.assertEqual(rejected["status"], "Rejected")
        self.assertEqual((await self.decision(rejected, "technician", "Cancel")).status_code, 409)
        response = await self.api.post(f"/v1/claims/{rejected['id']}/resubmit", headers=self.headers["technician"],
                                       json={"version": rejected["version"], "claim": self.payload(1, 500)})
        self.assertEqual(response.status_code, 409)
        for stage in ("Submitted", "Returned", "Approved", "Payable", "Paid"):
            _, claim = await self.create()
            if stage == "Returned":
                claim = await self.act(claim, "supervisor", "Return", reason="Missing details")
            elif stage in ("Approved", "Payable", "Paid"):
                for reviewer in ("supervisor", "siteengineer"):
                    claim = await self.act(claim, reviewer, "Approve")
            if stage in ("Payable", "Paid"):
                claim = await self.act(claim, "headoffice", "Mark payable")
            if stage == "Paid":
                claim = await self.act(claim, "headoffice", "Pay", payment_date="2026-12-02", reference="PAY-1")
                self.assertEqual((await self.decision(claim, "technician", "Cancel")).status_code, 409)
            else:
                cancelled = await self.act(claim, "technician", "Cancel")
                self.assertEqual(cancelled["status"], "Cancelled")
                self.assertIsNone(cancelled["reviewer"])
                self.assertEqual((await self.decision(cancelled, "technician", "Cancel")).status_code, 409)
        with transaction() as db:
            self.assertEqual(db.execute("SELECT COUNT(*) FROM postings").fetchone()[0], 1)

    async def test_head_office_return_rejection_and_allocation_reset(self):
        payload, claim = await self.approved("Other")
        self.assertEqual((await self.decision(claim, "headoffice", "Mark payable")).status_code, 422)
        payable = await self.act(claim, "headoffice", "Mark payable", cost_head="Direct labor")
        self.assertEqual(payable["allocation"]["actor"], "headoffice")
        returned = await self.act(payable, "headoffice", "Return", reason="Need correction")
        _, _, corrected = await self.corrected(returned, payload)
        self.assertIsNone(corrected["allocation"])
        self.assertIsNone(corrected["cost_head"])
        marked = [e for e in corrected["history"] if e["action"] == "Mark payable"]
        self.assertEqual([(e["cycle"], e["cost_head"], e["actor"]) for e in marked], [(1, "Direct labor", "headoffice")])
        with transaction() as db:
            self.assertEqual(tuple(db.execute("SELECT cycle,head,actor FROM claim_allocation_history WHERE claim=?",
                                               (corrected["id"],)).fetchone()), (1, "Direct labor", "headoffice"))
        for reviewer in ("supervisor", "siteengineer"):
            corrected = await self.act(corrected, reviewer, "Approve")
        self.assertEqual((await self.decision(corrected, "headoffice", "Mark payable")).status_code, 422)
        rejected = await self.act(corrected, "headoffice", "Reject", reason="Cannot reimburse")
        self.assertEqual(rejected["status"], "Rejected")

    async def test_posting_heads_payment_retry_and_comparison_do_not_mislabel_material(self):
        for category, head in (("Allowance", "Site overhead"), ("Stay rent", "Site overhead"),
                               ("Travel", "Site overhead"), ("Tool rental", "Site overhead"),
                               ("Petty purchase", "Material"), ("Other", "Direct labor")):
            _, claim = await self.approved(category)
            extra = {"cost_head": head} if category == "Other" else {}
            if category == "Petty purchase":
                bad = await self.decision(claim, "headoffice", "Mark payable", cost_head="Site overhead")
                self.assertEqual(bad.status_code, 422)
            payable = await self.act(claim, "headoffice", "Mark payable", **extra)
            for _ in range(2):
                paid = await self.act(payable, "headoffice", "Pay", payment_date="2026-12-02", reference="P-" + category)
                self.assertEqual(paid["cost_head"], head)
        with transaction() as db:
            rows = dict(db.execute("SELECT head,SUM(amount) FROM postings GROUP BY head"))
            self.assertEqual(rows, {"Site overhead": 200000, "Material": 50000, "Direct labor": 50000})
            self.assertEqual(db.execute("SELECT COUNT(*) FROM payments").fetchone()[0], 6)
        totals = await self.comparison()
        self.assertEqual((totals["postings"], totals["actual_paise"]), (4, 200000))

    async def test_live_revocation_resubmit_scope_and_missing_reviewers(self):
        payload, claim = await self.create()
        returned = await self.act(claim, "supervisor", "Return", reason="Correct details")
        with transaction() as db:
            db.execute("DELETE FROM assignments WHERE account='technician'")
        response = await self.api.post(f"/v1/claims/{claim['id']}/resubmit", headers=self.headers["technician"],
                                       json={"version": returned["version"], "claim": dict(payload, client_id=str(uuid4()))})
        self.assertEqual(response.status_code, 404)
        self.assertEqual((await self.submit(payload)).status_code, 422)
        self.assertEqual((await self.api.get(f"/v1/claims/{claim['id']}/receipt?cycle=1", headers=self.headers["technician"])).status_code, 404)
        with transaction() as db:
            db.execute("DELETE FROM assignments WHERE account='siteengineer'")
        _, supervisor_claim = await self.create(actor="supervisor")
        self.assertEqual(supervisor_claim["missing_reviewers"], ["siteengineer"])
        self.assertEqual((await self.decision(supervisor_claim, "siteengineer", "Approve")).status_code, 404)
        self.assertEqual((await self.decision(supervisor_claim, "supervisor", "Approve")).status_code, 403)
        self.assertEqual((await self.decision(supervisor_claim, "headoffice", "Mark payable")).status_code, 403)

    async def test_validation_periods_strict_versions_historical_receipt_ids(self):
        payload, claim = await self.create()
        for category, extra in (("Stay rent", {}), ("Tool rental", {}),
                                ("Travel", {"period_start": "2026-12-02"}),
                                ("Travel", {"period_start": "2026-12-02", "period_end": "2026-12-01"})):
            response = await self.submit(dict(payload, client_id=str(uuid4()), category=category, **extra))
            self.assertEqual(response.status_code, 422)
        for version in (True, "1", 0, 2 ** 64):
            response = await self.api.post(f"/v1/claims/{claim['id']}/decision", headers=self.headers["supervisor"],
                                           json={"version": version, "action": "Approve"})
            self.assertEqual(response.status_code, 422)
        for cycle in (0, -1, 2 ** 64):
            response = await self.api.get(f"/v1/claims/{claim['id']}/receipt?cycle={cycle}", headers=self.headers["supervisor"])
            self.assertEqual(response.status_code, 422)

    async def test_legacy_outbox_payload_keeps_serialized_bytes_and_digest(self):
        from backend.app import Allowance
        payload = self.payload(3, 40000)
        expected = Allowance(**payload).model_dump_json(exclude_unset=True)
        response = await self.submit(payload)
        self.assertEqual(response.status_code, 200, response.text)
        claim = response.json()
        with transaction() as db:
            before = tuple(db.execute("SELECT details,digest,client_id,version FROM claims WHERE id=?", (claim["id"],)).fetchone())
            self.assertEqual(before[0], expected)
            self.assertEqual(set(json.loads(before[0])), set(payload))
            self.assertEqual(before[1], hashlib.sha256(expected.encode()).hexdigest())
            # Simulate upgrading an existing record with no cycle tables populated.
            db.execute("DELETE FROM claim_submissions WHERE claim=?", (claim["id"],))
        initialize()
        self.assertEqual((await self.submit(payload)).status_code, 200)
        with transaction() as db:
            after = tuple(db.execute("SELECT details,digest,client_id,version FROM claims WHERE id=?", (claim["id"],)).fetchone())
            self.assertEqual(before, after)
            snapshot = db.execute("SELECT details,digest FROM claim_submissions WHERE claim=?", (claim["id"],)).fetchone()
            self.assertEqual(tuple(snapshot), before[:2])

"""Tool custody, immutable command replay and one rental claim per explicit period."""
import hashlib
import json
import sqlite3
import unittest
from uuid import uuid4

from backend.app import PROJECT, BUILDING, initialize, transaction
from backend import test_workflow as helpers


class Tools(unittest.IsolatedAsyncioTestCase):
    asyncSetUp = helpers.Workflow.asyncSetUp
    payload = helpers.Workflow.payload
    decision = helpers.Workflow.decision

    async def post(self, path, body, actor='headoffice'):
        return await self.api.post('/v1/tools/' + path, json=body, headers=self.headers[actor])

    async def view(self, actor='headoffice', project=PROJECT, building=BUILDING):
        return await self.api.get('/v1/tools', params=dict(project=project, building=building),
                                  headers=self.headers[actor])

    def located(self, **extra):
        return dict(client_id=str(uuid4()), project=PROJECT, building=BUILDING, **extra)

    def master(self, **extra):
        values = self.located(code='SCAFFOLD-1', name='Scaffolding', ownership='Rented',
                              vendor='Hire vendor', rate_basis='Daily', rate_paise=50000, condition='Good')
        return dict(values, **extra)

    def issue(self, identifier, **extra):
        return dict(self.located(tool_id=identifier, holder='technician', issued_on='2020-01-01',
                                 condition='Good'), **extra)

    def returned(self, issue_id, **extra):
        return dict(self.located(issue_id=issue_id, returned_on='2020-01-10', condition='Good', note=''), **extra)

    def charge(self, issue_id, **extra):
        return dict(self.located(issue_id=issue_id, period_start='2020-01-01', period_end='2020-01-03',
                                 amount_paise=150000, basis_note='Agreed vendor voucher amount'), **extra)

    async def ok(self, path, body, actor='headoffice'):
        response = await self.post(path, body, actor)
        self.assertEqual(response.status_code, 200, response.text)
        return response.json()

    async def rental_issue(self):
        master = await self.ok('catalog', self.master())
        issue = await self.ok('issues', self.issue(master['id']), 'supervisor')
        return master, issue

    def claim_payload(self, charge, **extra):
        return dict(dict(self.payload(1, charge['amount_paise']), category='Tool rental',
                         period_start=charge['period_start'], period_end=charge['period_end'],
                         tool_reference=charge['tool_code'], vendor=charge['vendor'], hire_charge_id=charge['id']), **extra)

    async def claim(self, payload, actor='supervisor'):
        return await self.api.post('/v1/claims', json=payload, headers=self.headers[actor])

    async def test_catalog_terms_custody_timeline_and_immutable_replays(self):
        body = self.master()
        master = await self.ok('catalog', body)
        self.assertTrue(master['created_at'].endswith('Z'))
        self.assertEqual(await self.ok('catalog', body), master)
        self.assertEqual((await self.post('catalog', dict(body, name='Changed'))).status_code, 409)
        self.assertEqual((await self.post('catalog', self.master(code=' scaffold-1 '))).status_code, 409)
        issue_body = self.issue(master['id'])
        issue = await self.ok('issues', issue_body, 'supervisor')
        self.assertEqual((await self.post('issues', self.issue(master['id']), 'siteengineer')).status_code, 409)
        returned_body = self.returned(issue['id'])
        returned = await self.ok('returns', returned_body, 'siteengineer')
        self.assertEqual((await self.post('returns', self.returned(issue['id']), 'siteengineer')).status_code, 409)
        self.assertEqual((await self.post('issues', self.issue(master['id'], issued_on='2020-01-09'))).status_code, 422)
        next_issue = await self.ok('issues', self.issue(master['id'], issued_on='2020-01-10'))
        initialize()
        # Replays are immutable original acknowledgments after the tool has changed holder/state.
        self.assertEqual(await self.ok('issues', issue_body, 'supervisor'), issue)
        self.assertEqual(await self.ok('returns', returned_body, 'siteengineer'), returned)
        self.assertEqual((await self.post('returns', dict(returned_body, condition='Damaged'), 'siteengineer')).status_code, 409)
        with transaction() as db:
            self.assertEqual(db.execute('SELECT issue_id FROM tool_active_issues').fetchone()[0], next_issue['id'])
            self.assertEqual(db.execute('SELECT COUNT(*) FROM tool_issues').fetchone()[0], 2)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM postings').fetchone()[0], 0)

    async def test_active_holder_is_unique_across_buildings_and_replay_survives_holder_revocation(self):
        master = await self.ok('catalog', self.master())
        body = self.issue(master['id'])
        issue = await self.ok('issues', body)
        with transaction() as db:
            db.execute('INSERT INTO buildings VALUES(?,?)', (PROJECT, 'Annex'))
            db.execute('DELETE FROM assignments WHERE account=? AND project=?', ('technician', PROJECT))
        self.assertEqual(await self.ok('issues', body), issue)
        conflict = await self.post('issues', self.issue(master['id'], building='Annex', holder='supervisor'))
        self.assertEqual(conflict.status_code, 409)
        await self.ok('returns', self.returned(issue['id']))
        next_issue = await self.ok('issues', self.issue(master['id'], building='Annex', holder='supervisor',
                                                        issued_on='2020-01-10'))
        self.assertEqual((await self.view(building='Annex')).json()['issues'], [next_issue])
        self.assertEqual([r['id'] for r in (await self.view()).json()['issues']], [issue['id']])
        # The separate active table also rejects duplicate holders even outside the API guard.
        with self.assertRaises(sqlite3.IntegrityError):
            with transaction() as db:
                db.execute('INSERT INTO tool_active_issues VALUES(?,?)', (master['id'], issue['id']))

    async def test_owned_damage_note_and_no_rental_or_automatic_cost(self):
        master = await self.ok('catalog', self.master(ownership='Owned', rate_basis='None', rate_paise=0, vendor=''))
        issue = await self.ok('issues', self.issue(master['id']))
        self.assertEqual((await self.post('returns', self.returned(issue['id'], condition='Broken', note='Cracked'))).status_code, 422)
        self.assertEqual((await self.post('charges', self.charge(issue['id']), 'supervisor')).status_code, 422)
        self.assertEqual((await self.post('returns', self.returned(issue['id'], condition='Damaged'))).status_code, 422)
        returned = await self.ok('returns', self.returned(issue['id'], condition='Damaged', note='Cracked handle'))
        self.assertEqual(returned['note'], 'Cracked handle')
        view = (await self.view()).json()
        self.assertEqual(view['returns'][0], returned)
        with transaction() as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM postings').fetchone()[0], 0)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM tool_charges').fetchone()[0], 0)

    async def test_period_overlap_open_hire_return_bound_and_separate_periods(self):
        master, issue = await self.rental_issue()
        body = self.charge(issue['id'])
        charge = await self.ok('charges', body, 'supervisor')
        self.assertIsNone(charge['claim_id'])
        self.assertEqual((charge['vendor'], charge['rate_paise'], charge['tool_code']),
                         ('Hire vendor', 50000, master['code']))
        self.assertEqual(await self.ok('charges', body, 'supervisor'), charge)
        self.assertEqual((await self.post('charges', dict(body, amount_paise=42), 'supervisor')).status_code, 409)
        for changes in (dict(period_start='2019-12-31'), dict(period_end='2020-01-02'),
                        dict(period_start='2020-01-03', period_end='2020-01-04')):
            self.assertIn((await self.post('charges', self.charge(issue['id'], **changes), 'supervisor')).status_code,
                          (409, 422))
        self.assertEqual((await self.post('returns', self.returned(issue['id'], returned_on='2020-01-02'))).status_code, 422)
        await self.ok('returns', self.returned(issue['id']))
        self.assertEqual((await self.post('charges', self.charge(issue['id'], period_start='2020-01-11',
                                                               period_end='2020-01-12'), 'supervisor')).status_code, 422)
        second = await self.ok('charges', self.charge(issue['id'], period_start='2020-01-04',
                                                      period_end='2020-01-10', amount_paise=1), 'supervisor')
        self.assertEqual(second['amount_paise'], 1)  # Explicit agreement, no invented daily proration.
        with transaction() as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM postings').fetchone()[0], 0)

    async def test_one_linked_claim_rental_pm_review_and_one_paid_posting(self):
        _, issue = await self.rental_issue()
        charge_body = self.charge(issue['id'], amount_paise=500)
        charge = await self.ok('charges', charge_body, 'supervisor')
        payload = self.claim_payload(charge)
        response = await self.claim(payload)
        self.assertEqual(response.status_code, 200, response.text)
        claim = response.json()
        self.assertEqual(claim['route'], ['siteengineer', 'pm'])
        self.assertEqual(claim['hire_charge_id'], charge['id'])
        self.assertEqual((await self.claim(payload)).json(), claim)
        self.assertEqual((await self.claim(dict(payload, client_id=str(uuid4())))).status_code, 409)
        self.assertEqual((await self.claim(dict(payload, client_id=str(uuid4())), 'technician')).status_code, 422)
        for actor, action in (('siteengineer', 'Approve'), ('pm', 'Approve'), ('headoffice', 'Mark payable')):
            response = await self.decision(claim, actor, action)
            self.assertEqual(response.status_code, 200, response.text)
            claim = response.json()
        for _ in range(2):
            response = await self.decision(claim, 'headoffice', 'Pay', payment_date='2020-01-05', reference='RENT-1')
            self.assertEqual(response.status_code, 200, response.text)
        listing = (await self.view()).json()
        self.assertEqual(listing['charges'][0]['claim_id'], claim['id'])
        # Draft command retries keep their initial acknowledgment even after linking.
        self.assertEqual(await self.ok('charges', charge_body, 'supervisor'), charge)
        with transaction() as db:
            self.assertEqual(tuple(db.execute('SELECT COUNT(*),SUM(amount) FROM postings').fetchone()), (1, 500))
            self.assertEqual(db.execute('SELECT head FROM postings').fetchone()[0], 'Site overhead')

    async def test_linked_claim_correction_preserves_charge_facts_and_terminal_reservation(self):
        _, issue = await self.rental_issue()
        charge = await self.ok('charges', self.charge(issue['id']), 'supervisor')
        payload = self.claim_payload(charge)
        claim = (await self.claim(payload)).json()
        response = await self.decision(claim, 'siteengineer', 'Return', reason='Replace unreadable receipt')
        self.assertEqual(response.status_code, 200, response.text)
        returned = response.json()
        corrected = dict(payload, client_id=str(uuid4()), description='Updated receipt description')
        path = f"/v1/claims/{claim['id']}/resubmit"
        for changes in (dict(hire_charge_id=None), dict(rate_paise=1), dict(period_end='2020-01-04'),
                        dict(vendor='Changed'), dict(tool_reference='Other'), dict(category='Travel')):
            response = await self.api.post(path, json=dict(version=returned['version'], claim=dict(corrected, **changes)),
                                           headers=self.headers['supervisor'])
            self.assertEqual(response.status_code, 422, response.text)
        body = dict(version=returned['version'], claim=corrected)
        response = await self.api.post(path, json=body, headers=self.headers['supervisor'])
        self.assertEqual(response.status_code, 200, response.text)
        revised = response.json()
        self.assertEqual((await self.api.post(path, json=body, headers=self.headers['supervisor'])).json(), revised)
        self.assertEqual(len(revised['submissions']), 2)
        cancelled = await self.decision(revised, 'supervisor', 'Cancel')
        self.assertEqual(cancelled.status_code, 200, cancelled.text)
        self.assertEqual((await self.claim(dict(payload, client_id=str(uuid4())))).status_code, 409)
        self.assertEqual((await self.post('charges', self.charge(issue['id']), 'supervisor')).status_code, 409)

    async def test_roles_scope_live_revocation_and_holder_history(self):
        master, issue = await self.rental_issue()
        for actor in ('technician', 'supervisor', 'siteengineer', 'pm'):
            self.assertEqual((await self.post('catalog', self.master(code='OTHER'), actor)).status_code, 403)
        for resource, body in (('issues', self.issue(master['id'])), ('returns', self.returned(issue['id']))):
            self.assertEqual((await self.post(resource, body, 'technician')).status_code, 403)
        for actor in ('siteengineer', 'pm', 'headoffice'):
            self.assertEqual((await self.post('charges', self.charge(issue['id']), actor)).status_code, 403)
        tech_charge_body = self.charge(issue['id'])
        await self.ok('charges', tech_charge_body, 'technician')
        second_master = await self.ok('catalog', self.master(code='SECOND'))
        await self.ok('issues', self.issue(second_master['id'], holder='supervisor'))
        tech = (await self.view('technician')).json()
        self.assertEqual(len(tech['tools']), 2)
        self.assertEqual([r['id'] for r in tech['issues']], [issue['id']])
        self.assertEqual(tech['employees'], [dict(account='technician', role='technician')])
        other_issue = (await self.view()).json()['issues'][0]
        self.assertEqual((await self.post('charges', self.charge(other_issue['id']), 'technician')).status_code, 403)
        with transaction() as db:
            db.execute("INSERT INTO buildings VALUES('Other','Annex')")
            db.execute("INSERT INTO accounts VALUES('contractor','contractor',NULL)")
            db.execute('INSERT INTO assignments VALUES(?,?)', ('contractor', PROJECT))
            db.execute('INSERT INTO sessions VALUES(?,?,?)',
                       (hashlib.sha256(b'contractor-token').hexdigest(), 'contractor', 9999999999))
            db.execute('DELETE FROM assignments WHERE account=? AND project=?', ('supervisor', PROJECT))
        self.headers['contractor'] = {'Authorization': 'Bearer contractor-token'}
        for actor in ('contractor', 'supervisor'):
            self.assertIn((await self.view(actor)).status_code, (403, 422))
            self.assertIn((await self.post('issues', self.issue(master['id']), actor)).status_code, (403, 422))
        self.assertEqual((await self.view('technician', project='Other', building='Annex')).status_code, 422)
        self.assertEqual((await self.post('issues', self.issue(master['id'], project='Other', building='Annex'))).status_code, 422)
        # Removing target holder assignment does not invalidate an old issue replay for an authorized recorder.
        with transaction() as db:
            db.execute('DELETE FROM assignments WHERE account=? AND project=?', ('technician', PROJECT))
        self.assertEqual((await self.view('technician')).status_code, 422)
        self.assertEqual((await self.post('charges', tech_charge_body, 'technician')).status_code, 422)
        self.assertEqual((await self.post('issues', self.issue(second_master['id'], holder='technician'))).status_code, 422)
        await self.ok('returns', self.returned(issue['id']))

    async def test_strict_values_invalid_dates_and_atomic_rollback(self):
        for changes in (dict(code=' '), dict(ownership='Owned'), dict(rate_basis='None'), dict(vendor=' '),
                        dict(rate_paise=True), dict(rate_paise='50000'), dict(rate_paise=0)):
            self.assertEqual((await self.post('catalog', self.master(**changes))).status_code, 422)
        master, issue = await self.rental_issue()
        unused = await self.ok('catalog', self.master(code='UNUSED'))
        for changes in (dict(tool_id=True), dict(tool_id=2**63), dict(holder='missing'),
                        dict(issued_on='invalid'), dict(condition=' '), dict(issued_on='9999-01-01')):
            self.assertEqual((await self.post('issues', self.issue(unused['id'], **changes))).status_code, 422)
        for changes in (dict(amount_paise=True), dict(amount_paise=0), dict(amount_paise=1.5),
                        dict(amount_paise=100000001), dict(basis_note=' '), dict(period_end='2019-12-31')):
            self.assertEqual((await self.post('charges', self.charge(issue['id'], **changes), 'supervisor')).status_code, 422)
        with transaction() as db:
            db.execute("CREATE TRIGGER fail_tool_issue BEFORE INSERT ON tool_active_issues "
                       "BEGIN SELECT RAISE(ABORT,'test forced active holder failure'); END")
        other = await self.ok('catalog', self.master(code='OTHER'))
        with self.assertRaises(sqlite3.IntegrityError):
            await self.post('issues', self.issue(other['id']))
        with transaction() as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM tool_issues').fetchone()[0], 1)
            db.execute('DROP TRIGGER fail_tool_issue')
        charge = await self.ok('charges', self.charge(issue['id']), 'supervisor')
        for changes in (dict(rate_paise=1), dict(hire_charge_id=2**63), dict(hire_charge_id=True), dict(vendor='Other')):
            self.assertEqual((await self.claim(self.claim_payload(charge, **changes))).status_code, 422)
        with transaction() as db:
            db.execute("CREATE TRIGGER fail_hire_link BEFORE UPDATE ON tool_charges "
                       "BEGIN SELECT RAISE(ABORT,'test forced link failure'); END")
        with self.assertRaises(sqlite3.IntegrityError):
            await self.claim(self.claim_payload(charge))
        with transaction() as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM claims').fetchone()[0], 0)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM events').fetchone()[0], 0)
            self.assertIsNone(db.execute('SELECT claim_id FROM tool_charges').fetchone()[0])

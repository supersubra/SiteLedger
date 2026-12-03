"""Material boundaries against the real API and independent acceptance fixture."""
import hashlib
import json
import os
import sqlite3
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from uuid import uuid4

import httpx

from backend.app import app, initialize, PROJECT, BUILDING, transaction


class Materials(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        env = patch.dict(os.environ, SITELEDGER_DB=str(Path(directory.name) / 'ledger.sqlite'),
                         SITELEDGER_DEMO_PASSWORD='test')
        env.start()
        self.addCleanup(env.stop)
        initialize()
        self.api = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url='http://test')
        self.addAsyncCleanup(self.api.aclose)
        self.headers = {}
        for role in ('technician', 'supervisor', 'siteengineer', 'pm', 'headoffice'):
            login = await self.api.post('/v1/login', json={'account': role, 'password': 'test'})
            self.headers[role] = {'Authorization': 'Bearer ' + login.json()['token']}
        with transaction() as db:
            db.execute('INSERT INTO project_settings VALUES(?,NULL,2)', (PROJECT,))
            parent = db.execute("INSERT INTO work_packages(project,level,name,name_key) VALUES(?,1,'Electrical','electrical')",
                                (PROJECT,)).lastrowid
            self.leaf = db.execute("INSERT INTO work_packages(project,parent_id,level,name,name_key) VALUES(?,?,2,'Cable','cable')",
                                   (PROJECT, parent)).lastrowid
            self.parent = parent
            db.execute("INSERT INTO buildings VALUES(?,'Block B')", (PROJECT,))
            db.execute("INSERT INTO buildings VALUES('Other','Annex')")
            db.execute("INSERT INTO project_settings VALUES('Other',NULL,3)")
            first = db.execute("INSERT INTO work_packages(project,level,name,name_key) VALUES('Other',1,'Other','other')").lastrowid
            second = db.execute("INSERT INTO work_packages(project,parent_id,level,name,name_key) VALUES('Other',?,2,'Sub','sub')", (first,)).lastrowid
            self.other_leaf = db.execute("INSERT INTO work_packages(project,parent_id,level,name,name_key) VALUES('Other',?,3,'Leaf','leaf')", (second,)).lastrowid
            db.execute("INSERT INTO accounts VALUES('contractor','contractor',NULL)")
            db.execute('INSERT INTO assignments VALUES(?,?)', ('contractor', PROJECT))
            db.execute('INSERT INTO sessions VALUES(?,?,?)',
                       (hashlib.sha256(b'contractor-token').hexdigest(), 'contractor', 9999999999))
        self.headers['contractor'] = {'Authorization': 'Bearer contractor-token'}

    def located(self, **changes):
        return dict(dict(client_id=str(uuid4()), project=PROJECT, building=BUILDING), **changes)

    def estimate(self, **changes):
        return dict(self.located(), package_id=self.leaf, item='CABLE-DEMO', unit='m', supply='Company',
                    quantity_milli=100000, amount_paise=800000, **changes)

    async def post(self, resource, body, actor='headoffice'):
        return await self.api.post('/v1/materials/' + resource, json=body, headers=self.headers[actor])

    async def view(self, actor='headoffice', project=PROJECT, building=BUILDING):
        return await self.api.get('/v1/materials', params=dict(project=project, building=building), headers=self.headers[actor])

    async def seed(self, **changes):
        body = self.estimate()
        body.update(changes)
        estimate = await self.post('estimates', body)
        self.assertEqual(estimate.status_code, 200, estimate.text)
        route = await self.post('routes', self.located(roles=['siteengineer', 'pm']))
        self.assertEqual(route.status_code, 200, route.text)
        return estimate.json()

    async def request(self, estimate, actor='technician', **changes):
        body = dict(estimate_id=estimate['id'], quantity_milli=110000, purpose='Block A wiring')
        body.update(changes)
        response = await self.post('requests', self.located(**body), actor)
        self.assertEqual(response.status_code, 200, response.text)
        return response.json()

    async def approve(self, request):
        for role in ('siteengineer', 'pm'):
            response = await self.post(f"requests/{request['id']}/decisions",
                                       dict(client_id=str(uuid4()), decision='Approve'), role)
            self.assertEqual(response.status_code, 200, response.text)
        return response.json()

    async def dispatch(self, request, source='DEMO-DC1-1', quantity=60000, amount=480000, **changes):
        response = await self.post('dispatches', self.located(request_id=request['id'], source_key=source,
                                                             quantity_milli=quantity, amount_paise=amount,
                                                             dispatch_date='2026-12-02', **changes))
        self.assertEqual(response.status_code, 200, response.text)
        return response.json()

    async def test_acceptance_fixture_partial_dispatch_receipt_issue_and_reimport(self):
        fixture = json.loads((Path(__file__).parents[1] / 'acceptance/commercial-cases.json').read_text())['materials']
        estimate = await self.seed()
        request = await self.request(estimate)
        self.assertTrue(request['number'].startswith('MAT-'))
        self.assertEqual(request['created_by'], 'technician')
        self.assertTrue(request['created_at'].endswith('Z'))
        await self.approve(request)
        first = fixture['tally_challans'][0]
        d1 = await self.dispatch(request, first['source_line_key'], first['quantity'] * 1000, 480000,
                                 purchase_reference='PO-shortage-1')
        summary = (await self.view()).json()['summary'][0]
        self.assertEqual((summary['dispatched_milli'], summary['remaining_estimate_milli'], summary['actual_paise']),
                         (60000, 40000, 480000))
        second = fixture['tally_challans'][1]
        d2 = await self.dispatch(request, second['source_line_key'], second['quantity'] * 1000, 425000)
        replay = await self.dispatch(request, second['source_line_key'], second['quantity'] * 1000, 425000)
        self.assertEqual(replay, d2)
        received = self.located(dispatch_id=d1['id'], quantity_milli=60000, receipt_date='2026-12-03', evidence='Signed site receipt R1')
        response = await self.post('receipts', received, 'supervisor')
        self.assertEqual(response.status_code, 200, response.text)
        self.assertEqual((await self.post('receipts', received, 'supervisor')).json(), response.json())
        issued = self.located(dispatch_id=d1['id'], quantity_milli=40000, issue_date='2026-12-03', work_area='Floor 1', purpose='Installed cable')
        response = await self.post('issues', issued, 'siteengineer')
        self.assertEqual(response.status_code, 200, response.text)
        self.assertEqual((await self.post('issues', issued, 'siteengineer')).json(), response.json())
        summary = (await self.view()).json()['summary'][0]
        self.assertEqual(summary, dict(estimate_id=estimate['id'], dispatched_milli=110000, received_milli=60000,
                                      issued_milli=40000, awaiting_receipt_milli=50000, remaining_estimate_milli=0,
                                      over_estimate_milli=10000, actual_paise=905000, variance_paise=105000))
        with transaction() as db:
            self.assertEqual(tuple(db.execute('SELECT COUNT(*),SUM(amount_paise) FROM material_postings').fetchone()), (2, 905000))
            self.assertEqual(db.execute('SELECT COUNT(*) FROM postings').fetchone()[0], 0)
        self.assertEqual((await self.api.get('/v1/comparison', headers=self.headers['headoffice'])).json()['actual_paise'], 0)
        panel = await self.seed(item='PANEL-DEMO', supply='Client', quantity_milli=2000, amount_paise=0)
        response = await self.post('requests', self.located(estimate_id=panel['id'], quantity_milli=1000, purpose='Panel'), 'technician')
        self.assertEqual(response.status_code, 422)
        self.assertIn('Client-supplied', response.text)

    async def test_route_snapshots_sequence_rejection_self_approval_and_stable_retry(self):
        estimate_body = self.estimate()
        estimate_response = await self.post('estimates', estimate_body)
        estimate = estimate_response.json()
        self.assertEqual((await self.post('estimates', estimate_body)).json(), estimate)
        before_config = await self.post('requests', self.located(estimate_id=estimate['id'], quantity_milli=1000, purpose='Need cable'), 'technician')
        self.assertEqual(before_config.status_code, 422)
        route_body = self.located(roles=['siteengineer', 'pm'])
        route = await self.post('routes', route_body)
        self.assertEqual((await self.post('routes', route_body)).json(), route.json())
        # Building B shares the project's process, while the request retains its original snapshot.
        self.assertEqual((await self.view(building='Block B')).json()['route'], ['siteengineer', 'pm'])
        body = self.located(estimate_id=estimate['id'], quantity_milli=110000, purpose='Need cable')
        created = await self.post('requests', body, 'technician')
        request = created.json()
        path = f"requests/{request['id']}/decisions"
        decision = dict(client_id=str(uuid4()), decision='Approve', reason='Checked')
        self.assertEqual((await self.post(path, decision, 'pm')).status_code, 403)
        accepted = await self.post(path, decision, 'siteengineer')
        self.assertEqual(accepted.status_code, 200, accepted.text)
        await self.post('routes', self.located(roles=['supervisor']))
        self.assertEqual((await self.post(path, decision, 'siteengineer')).json(), accepted.json())
        self.assertEqual((await self.post('requests', body, 'technician')).json(), created.json())
        current = (await self.view()).json()['requests'][0]
        self.assertEqual((current['route'], current['current_role']), (['siteengineer', 'pm'], 'pm'))
        self.assertEqual((await self.post(path, dict(client_id=str(uuid4()), decision='Reject'), 'pm')).status_code, 422)
        rejected = await self.post(path, dict(client_id=str(uuid4()), decision='Reject', reason='Wrong quantity'), 'pm')
        self.assertEqual(rejected.json()['status'], 'Rejected')
        self.assertEqual((await self.post(path, dict(client_id=str(uuid4()), decision='Approve'), 'pm')).status_code, 409)
        self_request = await self.request(estimate, actor='supervisor')
        self.assertEqual((await self.post(f"requests/{self_request['id']}/decisions", dict(client_id=str(uuid4()), decision='Approve'), 'supervisor')).status_code, 403)
        self.assertEqual((await self.post('requests', dict(body, purpose='Changed'), 'technician')).status_code, 409)
        self.assertEqual((await self.post('requests', body, 'supervisor')).status_code, 409)

    async def test_dispatch_receipt_issue_balances_dates_and_source_conflicts(self):
        estimate = await self.seed()
        request = await self.request(estimate)
        body = self.located(request_id=request['id'], source_key='LINE1', quantity_milli=60000,
                            amount_paise=480000, dispatch_date='2026-12-02')
        self.assertEqual((await self.post('dispatches', body)).status_code, 409)
        await self.approve(request)
        first = await self.post('dispatches', body)
        self.assertEqual(first.status_code, 200, first.text)
        self.assertEqual((await self.post('dispatches', body)).json(), first.json())
        self.assertEqual((await self.post('dispatches', dict(body, client_id=str(uuid4()), amount_paise=1))).status_code, 409)
        self.assertEqual((await self.post('dispatches', dict(body, client_id=str(uuid4()), source_key='LINE2'))).status_code, 422)
        receipt = self.located(dispatch_id=first.json()['id'], quantity_milli=30000, receipt_date='2026-12-03', evidence='Signed receipt')
        self.assertEqual((await self.post('receipts', dict(receipt, receipt_date='2026-12-01'), 'supervisor')).status_code, 422)
        self.assertEqual((await self.post('receipts', receipt, 'supervisor')).status_code, 200)
        self.assertEqual((await self.post('receipts', dict(receipt, client_id=str(uuid4()), quantity_milli=31000), 'supervisor')).status_code, 422)
        issue = self.located(dispatch_id=first.json()['id'], quantity_milli=30000, issue_date='2026-12-03', work_area='', purpose='Install')
        self.assertEqual((await self.post('issues', dict(issue, issue_date='2026-12-02'), 'supervisor')).status_code, 422)
        self.assertEqual((await self.post('issues', issue, 'supervisor')).status_code, 200)
        self.assertEqual((await self.post('issues', dict(issue, client_id=str(uuid4()), quantity_milli=1), 'supervisor')).status_code, 422)
        for resource, data in (('dispatches', body), ('receipts', receipt), ('issues', issue)):
            self.assertEqual((await self.post(resource, dict(data, client_id=str(uuid4()), building='Block B'))).status_code, 422)
        initialize()
        self.assertEqual((await self.post('dispatches', body)).json(), first.json())

    async def test_backdated_issues_validate_all_dated_balances(self):
        estimate = await self.seed()
        request = await self.request(estimate, quantity_milli=120000)
        await self.approve(request)
        dispatch = await self.dispatch(request, quantity=120000, amount=960000)
        for day in ('2026-12-02', '2026-12-04'):
            response = await self.post('receipts', self.located(dispatch_id=dispatch['id'], quantity_milli=60000,
                                                               receipt_date=day, evidence='Signed ' + day), 'supervisor')
            self.assertEqual(response.status_code, 200, response.text)
        later = self.located(dispatch_id=dispatch['id'], quantity_milli=60000, issue_date='2026-12-04', purpose='Later install')
        self.assertEqual((await self.post('issues', later, 'supervisor')).status_code, 200)
        early = self.located(dispatch_id=dispatch['id'], quantity_milli=60000, issue_date='2026-12-02', purpose='Earlier install')
        response = await self.post('issues', early, 'supervisor')
        self.assertEqual(response.status_code, 200, response.text)
        self.assertEqual((await self.post('issues', dict(early, client_id=str(uuid4()), quantity_milli=1), 'supervisor')).status_code, 422)
        # An earlier issue must also leave enough stock for a previously recorded later issue.
        second = await self.request(estimate, quantity_milli=120000)
        await self.approve(second)
        d2 = await self.dispatch(second, source='DATED-2', quantity=120000, amount=960000)
        await self.post('receipts', self.located(dispatch_id=d2['id'], quantity_milli=60000,
                                                receipt_date='2026-12-02', evidence='Partial receipt'), 'supervisor')
        late2 = dict(later, client_id=str(uuid4()), dispatch_id=d2['id'])
        self.assertEqual((await self.post('issues', late2, 'supervisor')).status_code, 200)
        early2 = dict(early, client_id=str(uuid4()), dispatch_id=d2['id'], quantity_milli=1000)
        self.assertEqual((await self.post('issues', early2, 'supervisor')).status_code, 422)

    async def test_same_material_can_have_distinct_leaf_estimates_and_zero_cost(self):
        first = await self.seed(amount_paise=0)
        with transaction() as db:
            second_leaf = db.execute(
                "INSERT INTO work_packages(project,parent_id,level,name,name_key) VALUES(?,?,2,'Earthing','earthing')",
                (PROJECT, self.parent)).lastrowid
        body = self.estimate()
        body.update(package_id=second_leaf, amount_paise=0)
        second = await self.post('estimates', body)
        self.assertEqual(second.status_code, 200, second.text)
        self.assertNotEqual(first['id'], second.json()['id'])
        body['client_id'] = str(uuid4())
        self.assertEqual((await self.post('estimates', body)).status_code, 409)
        request = await self.request(second.json(), quantity_milli=1000)
        await self.approve(request)
        dispatch = await self.dispatch(request, source='FREE-STOCK', quantity=1000, amount=0)
        with transaction() as db:
            posting = db.execute('SELECT * FROM material_postings WHERE dispatch_id=?', (dispatch['id'],)).fetchone()
            self.assertEqual((posting['package_id'], posting['amount_paise']), (second_leaf, 0))

    async def test_roles_scope_live_revocation_and_personal_visibility(self):
        estimate = await self.seed()
        request = await self.request(estimate)
        await self.approve(request)
        dispatch = await self.dispatch(request)
        await self.request(estimate, actor='supervisor')
        technician = (await self.view('technician')).json()
        self.assertEqual(len(technician['requests']), 1)
        self.assertEqual(technician['requests'][0]['id'], request['id'])
        self.assertEqual(len(technician['dispatches']), 1)
        self.assertEqual(technician['summary'], [])
        self.assertEqual(len((await self.view('supervisor')).json()['requests']), 2)
        self.assertEqual((await self.view('contractor')).status_code, 403)
        for role in ('technician', 'supervisor', 'siteengineer', 'pm', 'contractor'):
            self.assertEqual((await self.post('estimates', self.estimate(), role)).status_code, 403)
            self.assertEqual((await self.post('routes', self.located(roles=['pm']), role)).status_code, 403)
            self.assertEqual((await self.post('dispatches', self.located(request_id=request['id'], source_key='NEW', quantity_milli=1, amount_paise=1, dispatch_date='2026-12-02'), role)).status_code, 403)
        for resource, data in (('receipts', self.located(dispatch_id=dispatch['id'], quantity_milli=1, receipt_date='2026-12-02', evidence='R')),
                               ('issues', self.located(dispatch_id=dispatch['id'], quantity_milli=1, issue_date='2026-12-02', purpose='Install'))):
            for role in ('technician', 'contractor'):
                self.assertEqual((await self.post(resource, data, role)).status_code, 403)
        self.assertEqual((await self.view('pm', project='Other', building='Annex')).status_code, 422)
        with transaction() as db:
            db.execute('DELETE FROM assignments WHERE account=? AND project=?', ('technician', PROJECT))
            db.execute('DELETE FROM assignments WHERE account=? AND project=?', ('pm', PROJECT))
        self.assertEqual((await self.view('technician')).status_code, 422)
        self.assertEqual((await self.post('requests', self.located(estimate_id=estimate['id'], quantity_milli=1, purpose='Need cable'), 'technician')).status_code, 422)
        self.assertEqual((await self.post(f"requests/{request['id']}/decisions", dict(client_id=str(uuid4()), decision='Approve'), 'pm')).status_code, 422)

    async def test_strict_inputs_leaf_checks_and_posting_failure_atomicity(self):
        for field in ('quantity_milli', 'amount_paise', 'package_id'):
            for value in (True, '1', 1.5, -1, 2**63):
                body = self.estimate()
                body[field] = value
                self.assertEqual((await self.post('estimates', body)).status_code, 422)
        for changes in (dict(package_id=self.parent), dict(package_id=self.other_leaf), dict(item='   '),
                        dict(item='bad\x00item'), dict(supply='Client', amount_paise=1), dict(quantity_milli=0)):
            body = self.estimate()
            body.update(changes)
            self.assertEqual((await self.post('estimates', body)).status_code, 422)
        for roles in ([], ['pm', 'pm'], ['technician'], ['stores']):
            self.assertEqual((await self.post('routes', self.located(roles=roles))).status_code, 422)
        estimate = await self.seed()
        request = await self.request(estimate)
        await self.approve(request)
        body = self.located(request_id=request['id'], source_key='ATOMIC', quantity_milli=60000,
                            amount_paise=480000, dispatch_date='2026-12-02')
        with transaction() as db:
            db.execute("CREATE TRIGGER fail_material_posting BEFORE INSERT ON material_postings BEGIN SELECT RAISE(ABORT,'forced failure'); END")
        with self.assertRaises(sqlite3.IntegrityError):
            await self.post('dispatches', body)
        with transaction() as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM material_dispatches').fetchone()[0], 0)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM material_postings').fetchone()[0], 0)
            self.assertIsNone(db.execute('SELECT 1 FROM material_commands WHERE client_id=?', (body['client_id'],)).fetchone())
            db.execute('DROP TRIGGER fail_material_posting')
        self.assertEqual((await self.post('dispatches', body)).status_code, 200)
        invalid = await self.api.post('/v1/materials/requests/0/decisions', json=dict(client_id=str(uuid4()), decision='Approve'), headers=self.headers['pm'])
        self.assertEqual(invalid.status_code, 422)

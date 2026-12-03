"""Commercial snapshots, exact increments, online approvals and live permissions."""
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from uuid import uuid4

import httpx

from backend.app import PROJECT, app, initialize, transaction


class CommercialBaseline(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        env = patch.dict(os.environ, SITELEDGER_DB=str(Path(folder.name) / 'commercial.sqlite'),
                         SITELEDGER_DEMO_PASSWORD='test')
        env.start()
        self.addCleanup(env.stop)
        initialize()
        self.api = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url='http://demo')
        self.addAsyncCleanup(self.api.aclose)
        self.headers = {}
        for actor in ('headoffice', 'pm', 'technician', 'supervisor', 'siteengineer'):
            result = await self.api.post('/v1/login', json={'account': actor, 'password': 'test'})
            self.headers[actor] = {'Authorization': 'Bearer ' + result.json()['token']}
        await self.post('office/project-settings', {'project': PROJECT, 'breakdown_depth': 2})
        root = await self.post('office/work-packages', {'project': PROJECT, 'name': 'Electrical'})
        self.root = root.json()['id']
        leaf = await self.post('office/work-packages', {'project': PROJECT, 'name': 'Cabling', 'parent_id': self.root})
        self.leaf = leaf.json()['id']

    async def post(self, path, body, actor='headoffice'):
        return await self.api.post('/v1/' + path, json=body, headers=self.headers[actor])

    async def get(self, project=PROJECT, actor='headoffice'):
        return await self.api.get('/v1/commercial', params={'project': project}, headers=self.headers[actor])

    def line(self, **changes):
        return dict({'package_id': self.leaf, 'description': 'Cable installation', 'cost_head': 'Material',
                     'unit': 'm', 'quantity_milli': 100_000, 'rate_paise': 8000,
                     'gst_basis_points': 1800, 'source_variation_id': None}, **changes)

    def quote(self, **changes):
        return dict({'client_id': str(uuid4()), 'project': PROJECT, 'description': 'Original estimate',
                     'base_revision_id': None, 'incorporated_variation_ids': [], 'lines': [self.line()]}, **changes)

    async def approve_quote(self, payload=None):
        response = await self.post('commercial/quotations', payload or self.quote())
        self.assertEqual(response.status_code, 200, response.text)
        number = response.json()['id']
        for action in ('Submit', 'Approve'):
            response = await self.post(f'commercial/quotations/{number}/decision', {'action': action})
            self.assertEqual(response.status_code, 200, response.text)
        return response.json()

    async def variation(self, **changes):
        payload = dict({'client_id': str(uuid4()), 'project': PROJECT, 'description': 'Extra cable required',
                        'lines': [self.line(quantity_milli=20_000, rate_paise=9000)]}, **changes)
        response = await self.post('commercial/variations', payload, 'pm')
        self.assertEqual(response.status_code, 200, response.text)
        return response.json(), payload

    def quote_lines(self, record):
        return [{key: value for key, value in line.items() if key != 'amount_paise'} for line in record['lines']]

    async def test_quotation_snapshots_revisions_and_stale_decisions(self):
        payload = self.quote()
        original = await self.approve_quote(payload)
        self.assertEqual((original['revision'], original['status'], original['lines'][0]['amount_paise']),
                         (1, 'Approved', 800000))
        self.assertEqual((await self.post('commercial/quotations', payload)).json(), original)
        revision_body = self.quote(base_revision_id=original['id'], lines=[self.line(rate_paise=8500)])
        stale_body = self.quote(base_revision_id=original['id'], lines=[self.line(rate_paise=8700)])
        stale = (await self.post('commercial/quotations', stale_body)).json()
        await self.post(f"commercial/quotations/{stale['id']}/decision", {'action': 'Submit'})
        revised = await self.approve_quote(revision_body)
        self.assertEqual(revised['revision'], 3)
        self.assertEqual((await self.post(f"commercial/quotations/{stale['id']}/decision", {'action': 'Approve'})).status_code, 409)
        initialize()
        state = (await self.get()).json()
        self.assertEqual([row['status'] for row in state['quotations']], ['Superseded', 'Submitted', 'Approved'])
        self.assertEqual(state['quotations'][0]['lines'], original['lines'])
        self.assertEqual(state['entitlements'][0]['rate_paise'], 8500)
        # Lost acknowledgment after the original approval remains a harmless read, even after supersession.
        retried = await self.post(f"commercial/quotations/{original['id']}/decision", {'action': 'Approve'})
        self.assertEqual(retried.json()['status'], 'Superseded')
        with transaction() as db:
            self.assertEqual(db.execute("SELECT COUNT(*) FROM commercial_events WHERE quotation_id=? AND action='Approve'",
                                        (original['id'],)).fetchone()[0], 1)
        changed = dict(payload, description='Different content')
        self.assertEqual((await self.post('commercial/quotations', changed)).status_code, 409)

    async def test_variation_route_exact_incorporation_and_remaining_entitlement(self):
        original = await self.approve_quote()
        change, payload = await self.variation()
        self.assertEqual(change['status'], 'PendingHO')
        self.assertEqual(change['events'][0]['action'], 'PM approve')
        self.assertEqual(len((await self.get()).json()['entitlements']), 1)
        self.assertEqual((await self.post('commercial/variations', payload, 'pm')).json(), change)
        self.assertEqual((await self.post(f"commercial/variations/{change['id']}/decision", {'action': 'Approve'}, 'pm')).status_code, 403)
        response = await self.post(f"commercial/variations/{change['id']}/decision", {'action': 'Approve'})
        self.assertEqual(response.status_code, 200, response.text)
        state = (await self.get()).json()
        self.assertEqual(sum(line['amount_paise'] for line in state['entitlements']), 980000)
        source = dict(payload['lines'][0], source_variation_id=change['id'])
        revision = self.quote(base_revision_id=original['id'], incorporated_variation_ids=[change['id']],
                              lines=[self.line(), source])
        for modified in (
            dict(revision, lines=[self.line(quantity_milli=120000)]),
            dict(revision, lines=[self.line(), dict(source, rate_paise=8500)]),
            dict(revision, lines=[self.line(), dict(source, quantity_milli=40000)]),
            dict(revision, incorporated_variation_ids=[]),
            dict(revision, incorporated_variation_ids=[change['id'], change['id']]),
        ):
            result = await self.post('commercial/quotations', modified)
            self.assertEqual(result.status_code, 422, result.text)
        revised = await self.approve_quote(revision)
        state = (await self.get()).json()
        self.assertEqual(len(state['entitlements']), 2)
        self.assertEqual(sum(line['amount_paise'] for line in state['entitlements']), 980000)
        omitted = self.quote(base_revision_id=revised['id'], lines=[self.line()])
        self.assertEqual((await self.post('commercial/quotations', omitted)).status_code, 422)
        second, unused = await self.variation(lines=[self.line(quantity_milli=5000, rate_paise=10000)])
        await self.post(f"commercial/variations/{second['id']}/decision", {'action': 'Approve'})
        self.assertEqual(sum(line['amount_paise'] for line in (await self.get()).json()['entitlements']), 1030000)
        initialize()
        self.assertEqual(sum(line['amount_paise'] for line in (await self.get()).json()['entitlements']), 1030000)

    async def test_rejection_missing_original_and_illegal_transitions(self):
        payload = {'client_id': str(uuid4()), 'project': PROJECT, 'description': 'Extra', 'lines': [self.line()]}
        self.assertEqual((await self.post('commercial/variations', payload, 'pm')).status_code, 409)
        draft = (await self.post('commercial/quotations', self.quote())).json()
        self.assertEqual((await self.post(f"commercial/quotations/{draft['id']}/decision", {'action': 'Approve'})).status_code, 409)
        await self.approve_quote()
        change, unused = await self.variation()
        route = f"commercial/variations/{change['id']}/decision"
        self.assertEqual((await self.post(route, {'action': 'Reject'})).status_code, 422)
        rejected = await self.post(route, {'action': 'Reject', 'reason': 'Scope not authorized'})
        self.assertEqual(rejected.json()['status'], 'Rejected')
        self.assertEqual((await self.post(route, {'action': 'Reject', 'reason': 'Scope not authorized'})).json(), rejected.json())
        self.assertEqual((await self.post(route, {'action': 'Reject', 'reason': 'Changed'})).status_code, 409)
        self.assertEqual((await self.post(route, {'action': 'Approve'})).status_code, 409)
        self.assertEqual(len((await self.get()).json()['entitlements']), 1)

    async def test_roles_live_scope_and_cross_project_leaf_protection(self):
        quote = await self.approve_quote()
        for actor in ('technician', 'supervisor', 'siteengineer'):
            self.assertEqual((await self.get(actor=actor)).status_code, 403)
            self.assertEqual((await self.post('commercial/quotations', self.quote(), actor)).status_code, 403)
        self.assertEqual((await self.post('commercial/quotations', self.quote(), 'pm')).status_code, 403)
        self.assertEqual((await self.post('commercial/variations', {
            'client_id': str(uuid4()), 'project': PROJECT, 'description': 'Extra', 'lines': [self.line()]})).status_code, 403)
        self.assertEqual((await self.get(actor='pm')).status_code, 200)
        await self.post('office/assignments', {'account': 'pm', 'project': PROJECT, 'assigned': False})
        self.assertEqual((await self.get(actor='pm')).status_code, 403)
        initialize()
        self.assertEqual((await self.get(actor='pm')).status_code, 403)
        await self.post('office/projects', {'project': 'Other', 'buildings': ['Main']})
        foreign = self.quote(project='Other')
        self.assertEqual((await self.post('commercial/quotations', foreign)).status_code, 422)
        # A stale assignment never turns a contractor account into a commercial employee.
        with transaction() as db:
            db.execute("INSERT INTO accounts VALUES('package-only','contractor',NULL)")
            db.execute("INSERT INTO assignments VALUES('package-only',?)", (PROJECT,))
            db.execute("INSERT INTO sessions VALUES('fixture','package-only',9999999999)")
        import hashlib
        with transaction() as db:
            db.execute('UPDATE sessions SET token=? WHERE token=\'fixture\'', (hashlib.sha256(b'fixture').hexdigest(),))
        self.headers['package-only'] = {'Authorization': 'Bearer fixture'}
        self.assertEqual((await self.get(actor='package-only')).status_code, 403)
        self.assertEqual((await self.post(f"commercial/quotations/{quote['id']}/decision", {'action': 'Approve'}, 'package-only')).status_code, 403)

    async def test_strict_values_depth_fractional_paise_and_unknown_fields(self):
        for key in ('package_id', 'quantity_milli', 'rate_paise', 'gst_basis_points', 'source_variation_id'):
            for value in (True, '1', 1.5, 2 ** 63, -1):
                payload = self.quote(lines=[self.line(**{key: value})])
                result = await self.post('commercial/quotations', payload)
                self.assertEqual(result.status_code, 422, (key, value, result.text))
        for changes in ({'quantity_milli': 1, 'rate_paise': 1}, {'package_id': self.root},
                        {'description': 'bad\ntext'}, {'unit': ' '}, {'gst_basis_points': 10001}):
            self.assertEqual((await self.post('commercial/quotations', self.quote(lines=[self.line(**changes)]))).status_code, 422)
        for payload in (dict(self.quote(), unexpected='ignored?'), self.quote(lines=[self.line(), self.line()]),
                        self.quote(base_revision_id=2 ** 63)):
            self.assertEqual((await self.post('commercial/quotations', payload)).status_code, 422)
        for number in ('0', '-1', str(2 ** 63), 'invalid'):
            self.assertEqual((await self.post(f'commercial/quotations/{number}/decision', {'action': 'Submit'})).status_code, 422)
        self.assertEqual((await self.get()).json()['quotations'], [])

    async def test_three_level_new_leaf_and_cross_project_variation(self):
        await self.post('office/projects', {'project': 'Three levels', 'buildings': ['Main']})
        parent = None
        nodes = []
        for name in ('Electrical', 'Lighting', 'Downlight'):
            response = await self.post('office/work-packages',
                                       {'project': 'Three levels', 'name': name, 'parent_id': parent})
            self.assertEqual(response.status_code, 200, response.text)
            parent = response.json()['id']
            nodes.append(parent)
        for parent in nodes[:2]:
            result = await self.post('commercial/quotations', self.quote(
                project='Three levels', lines=[self.line(package_id=parent)]))
            self.assertEqual(result.status_code, 422, result.text)
        other_quote = await self.approve_quote(self.quote(
            project='Three levels', lines=[self.line(package_id=nodes[-1])]))
        original = await self.approve_quote()
        added = await self.post('office/work-packages',
                                {'project': PROJECT, 'name': 'New trunking', 'parent_id': self.root})
        new_leaf = added.json()['id']
        change, payload = await self.variation(lines=[self.line(package_id=new_leaf, quantity_milli=10000)])
        await self.post(f"commercial/variations/{change['id']}/decision", {'action': 'Approve'})
        foreign = self.quote(project='Three levels', base_revision_id=other_quote['id'],
                             incorporated_variation_ids=[change['id']],
                             lines=[self.line(package_id=nodes[-1]),
                                    dict(payload['lines'][0], source_variation_id=change['id'])])
        self.assertEqual((await self.post('commercial/quotations', foreign)).status_code, 422)
        revision = self.quote(base_revision_id=original['id'], incorporated_variation_ids=[change['id']],
                              lines=[self.line(), dict(payload['lines'][0], source_variation_id=change['id'])])
        revised = await self.approve_quote(revision)
        self.assertEqual([line['package_id'] for line in revised['lines']], [self.leaf, new_leaf])
        self.assertEqual(len((await self.get()).json()['entitlements']), 2)

    async def test_first_approval_rejects_competing_original_without_changing_history(self):
        first = (await self.post('commercial/quotations', self.quote())).json()
        second = (await self.post('commercial/quotations', self.quote())).json()
        for quote in (first, second):
            response = await self.post(f"commercial/quotations/{quote['id']}/decision", {'action': 'Submit'})
            self.assertEqual(response.status_code, 200, response.text)
        response = await self.post(f"commercial/quotations/{second['id']}/decision", {'action': 'Approve'})
        self.assertEqual(response.status_code, 200, response.text)
        rejected = await self.post(f"commercial/quotations/{first['id']}/decision", {'action': 'Approve'})
        self.assertEqual(rejected.status_code, 409)
        rows = (await self.get()).json()['quotations']
        self.assertEqual([quote['status'] for quote in rows], ['Submitted', 'Approved'])
        self.assertEqual(rows[0]['lines'], first['lines'])

    async def test_original_scope_reduction_preserves_history_and_cannot_restore_without_variation(self):
        original = await self.approve_quote()
        reduced = await self.approve_quote(self.quote(base_revision_id=original['id'],
                                                      lines=[self.line(quantity_milli=90000)]))
        rows = (await self.get()).json()['quotations']
        self.assertEqual([row['lines'][0]['quantity_milli'] for row in rows], [100000, 90000])
        self.assertEqual(rows[0]['lines'], original['lines'])
        self.assertEqual((await self.get()).json()['entitlements'][0]['quantity_milli'], 90000)
        increase = await self.post('commercial/quotations', self.quote(base_revision_id=reduced['id'],
                                                                     lines=[self.line(quantity_milli=95000)]))
        self.assertEqual(increase.status_code, 422, increase.text)
        self.assertIn('approved variation', increase.json()['detail'])

"""Subcontract rate snapshots, cumulative certification, scoped reads and settlement."""
import sqlite3
import unittest
from uuid import uuid4

from backend.app import PROJECT, BUILDING, initialize, transaction
from backend import test_foundation as helpers


class Subcontracts(unittest.IsolatedAsyncioTestCase):
    login = helpers.ProjectFoundation.login
    get = helpers.ProjectFoundation.get
    office = helpers.ProjectFoundation.office
    node = helpers.ProjectFoundation.node
    contractor = helpers.ProjectFoundation.contractor
    grant = helpers.ProjectFoundation.grant

    async def asyncSetUp(self):
        await helpers.ProjectFoundation.asyncSetUp(self)
        self.company = await self.contractor('cable.one', 'Cable Company')
        self.other_company = await self.contractor('other.one', 'Other Company')
        response = await self.office('project-settings', dict(project=PROJECT, breakdown_depth=2))
        self.assertEqual(response.status_code, 200, response.text)
        self.parent = await self.node('Electrical')
        self.leaf = await self.node('Cabling', self.parent['id'])
        self.sibling = await self.node('Earthing', self.parent['id'])
        await self.grant('cable.one', self.leaf['id'])
        await self.grant('other.one', self.leaf['id'])

    def located(self, **extra):
        return dict(client_id=str(uuid4()), project=PROJECT, building=BUILDING, **extra)

    def agreement_body(self, **extra):
        return dict(self.located(contractor_id=self.company['id'], package_id=self.leaf['id'],
                                 quantity_milli=100000, rate_paise=2500, unit='m',
                                 reference='AG-1', basis_note='Agreed labor only; no tax or retention adjustments'), **extra)

    def measure_body(self, identifier, **extra):
        return dict(self.located(agreement_id=identifier, cumulative_quantity_milli=40000,
                                 measured_on='2020-01-02', work_reference='MB-1', note='Installed cable'), **extra)

    def decision_body(self, measurement_id, **extra):
        return dict(self.located(measurement_id=measurement_id, action='Certify', reason=''), **extra)

    def invoice_body(self, certification_id, **extra):
        return dict(self.located(certification_id=certification_id, invoice_reference='INV-1',
                                 invoiced_on='2020-01-03', amount_paise=100000), **extra)

    def settle_body(self, invoice_id, **extra):
        return dict(self.located(invoice_id=invoice_id, paid_on='2020-01-04', reference='BANK-1', amount_paise=100000), **extra)

    async def post(self, path, body, actor='headoffice'):
        return await self.api.post('/v1/subcontracts/' + path, json=body, headers=self.headers[actor])

    async def ok(self, path, body, actor='headoffice'):
        response = await self.post(path, body, actor)
        self.assertEqual(response.status_code, 200, response.text)
        return response.json()

    async def view(self, actor='headoffice', **scope):
        return await self.get('subcontracts', actor, **dict(dict(project=PROJECT, building=BUILDING), **scope))

    async def package_view(self, actor='cable.one', package_id=None):
        return await self.get(f"contractor/packages/{self.leaf['id'] if package_id is None else package_id}/subcontracts", actor)

    async def certified(self, **agreement_changes):
        agreement = await self.ok('agreements', self.agreement_body(**agreement_changes))
        measurement = await self.ok('measurements', self.measure_body(agreement['id']), 'supervisor')
        decision = await self.ok('decisions', self.decision_body(measurement['id']), 'pm')
        return agreement, measurement, decision['certification']

    async def test_full_flow_rate_snapshot_incurs_at_certification_and_payment_never_posts_again(self):
        agreement_body = self.agreement_body()
        agreement = await self.ok('agreements', agreement_body)
        self.assertTrue(agreement['created_at'].endswith('Z'))
        self.assertEqual(await self.ok('agreements', agreement_body), agreement)
        measurement_body = self.measure_body(agreement['id'])
        measurement = await self.ok('measurements', measurement_body, 'supervisor')
        self.assertEqual(measurement['status'], 'Pending')
        with transaction() as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM subcontract_postings').fetchone()[0], 0)
        decision_body = self.decision_body(measurement['id'])
        decision = await self.ok('decisions', decision_body, 'pm')
        certification = decision['certification']
        self.assertEqual((certification['agreement_id'], certification['quantity_milli'], certification['rate_paise'],
                          certification['amount_paise'], certification['unit']), (agreement['id'], 40000, 2500, 100000, 'm'))
        self.assertEqual(await self.ok('decisions', decision_body, 'pm'), decision)
        invoice_body = self.invoice_body(certification['id'])
        invoice = await self.ok('invoices', invoice_body)
        settlement_body = self.settle_body(invoice['id'])
        settlement = await self.ok('settlements', settlement_body)
        initialize()
        self.assertEqual(await self.ok('settlements', settlement_body), settlement)
        self.assertEqual(await self.ok('invoices', invoice_body), invoice)
        self.assertEqual(await self.ok('measurements', measurement_body, 'supervisor'), measurement)
        view = (await self.view()).json()
        self.assertEqual(view['agreements'], [agreement])
        self.assertEqual(view['certifications'], [certification])
        self.assertEqual(view['measurements'][0]['status'], 'Certified')
        self.assertEqual(view['settlements'], [settlement])
        contractor = (await self.package_view()).json()
        self.assertEqual(contractor['certifications'], [certification])
        self.assertEqual(contractor['invoices'], [invoice])
        self.assertNotIn('contractors', contractor)
        self.assertNotIn('packages', contractor)
        with transaction() as db:
            self.assertEqual(tuple(db.execute('SELECT COUNT(*),SUM(amount_paise) FROM subcontract_postings').fetchone()), (1, 100000))
            self.assertEqual(tuple(db.execute('SELECT head,work_date FROM subcontract_postings').fetchone()), ('Subcontract labor', '2020-01-02'))
            self.assertEqual(db.execute('SELECT COUNT(*) FROM postings').fetchone()[0], 0)

    async def test_cumulative_delta_cap_pending_and_rejected_replacement(self):
        agreement = await self.ok('agreements', self.agreement_body())
        first_body = self.measure_body(agreement['id'])
        first = await self.ok('measurements', first_body, 'supervisor')
        self.assertEqual((await self.post('measurements', self.measure_body(agreement['id']), 'siteengineer')).status_code, 409)
        rejected = await self.ok('decisions', self.decision_body(first['id'], action='Reject', reason='Wrong measured length'), 'pm')
        self.assertNotIn('certification', rejected)
        replacement = await self.ok('measurements', self.measure_body(agreement['id'], cumulative_quantity_milli=30000), 'siteengineer')
        cert = (await self.ok('decisions', self.decision_body(replacement['id']), 'pm'))['certification']
        self.assertEqual(cert['amount_paise'], 75000)
        for changes in (dict(cumulative_quantity_milli=30000), dict(cumulative_quantity_milli=29000),
                        dict(cumulative_quantity_milli=100001), dict(measured_on='2020-01-01')):
            self.assertEqual((await self.post('measurements', self.measure_body(agreement['id'], **changes), 'supervisor')).status_code, 422)
        second = await self.ok('measurements', self.measure_body(agreement['id'], cumulative_quantity_milli=100000,
                                                                measured_on='2020-01-03', work_reference='MB-2'), 'supervisor')
        second_cert = (await self.ok('decisions', self.decision_body(second['id']), 'pm'))['certification']
        self.assertEqual((second_cert['quantity_milli'], second_cert['amount_paise']), (70000, 175000))
        self.assertEqual((await self.post('decisions', self.decision_body(first['id']), 'pm')).status_code, 409)
        self.assertEqual((await self.post('decisions', self.decision_body(second['id']), 'pm')).status_code, 409)
        with transaction() as db:
            self.assertEqual(tuple(db.execute('SELECT COUNT(*),SUM(amount_paise) FROM subcontract_postings').fetchone()), (2, 250000))
        self.assertEqual(await self.ok('measurements', first_body, 'supervisor'), first)
        self.assertEqual([r['status'] for r in (await self.view()).json()['measurements']], ['Rejected', 'Certified', 'Certified'])

    async def test_invoice_match_unique_company_reference_and_full_single_settlement(self):
        _, _, certification = await self.certified()
        for changes in (dict(amount_paise=99999), dict(invoiced_on='2020-01-01')):
            self.assertEqual((await self.post('invoices', self.invoice_body(certification['id'], **changes))).status_code, 422)
        invoice = await self.ok('invoices', self.invoice_body(certification['id']))
        self.assertEqual((await self.post('invoices', self.invoice_body(certification['id'], invoice_reference='DIFFERENT'))).status_code, 409)
        # Company invoice keys are reserved across buildings and exact packages.
        _, _, another = await self.certified(package_id=self.sibling['id'])
        self.assertEqual((await self.post('invoices', self.invoice_body(another['id'], invoice_reference=' inv-1 '))).status_code, 409)
        other_invoice = await self.ok('invoices', self.invoice_body(another['id'], invoice_reference='INV-2'))
        for changes in (dict(amount_paise=50000), dict(paid_on='2020-01-02')):
            self.assertEqual((await self.post('settlements', self.settle_body(invoice['id'], **changes))).status_code, 422)
        await self.ok('settlements', self.settle_body(invoice['id']))
        self.assertEqual((await self.post('settlements', self.settle_body(invoice['id']))).status_code, 409)
        await self.ok('settlements', self.settle_body(other_invoice['id']))
        with transaction() as db:
            self.assertEqual(tuple(db.execute('SELECT COUNT(*),SUM(amount_paise) FROM subcontract_postings').fetchone()), (2, 200000))

    async def test_exact_company_package_scope_revocation_and_cross_location_targets(self):
        agreement, _, certification = await self.certified()
        await self.certified(package_id=self.sibling['id'])
        await self.certified(contractor_id=self.other_company['id'])
        own = (await self.package_view()).json()
        self.assertEqual([r['id'] for r in own['agreements']], [agreement['id']])
        self.assertEqual([r['id'] for r in own['certifications']], [certification['id']])
        other = (await self.package_view('other.one')).json()
        self.assertEqual(len(other['agreements']), 1)
        self.assertEqual(other['agreements'][0]['contractor_id'], self.other_company['id'])
        self.assertEqual((await self.package_view(package_id=self.sibling['id'])).status_code, 404)
        await self.grant('cable.one', self.parent['id'])
        await self.grant('cable.one', self.leaf['id'], False)
        self.assertEqual((await self.package_view()).status_code, 404)
        self.assertEqual((await self.package_view(package_id=self.parent['id'])).json()['agreements'], [])
        with transaction() as db:
            db.execute('INSERT INTO assignments VALUES(?,?)', ('cable.one', PROJECT))
            db.execute('INSERT INTO buildings VALUES(?,?)', (PROJECT, 'Annex'))
        self.assertEqual((await self.view('cable.one')).status_code, 403)
        cross = self.measure_body(agreement['id'], building='Annex', cumulative_quantity_milli=50000)
        self.assertEqual((await self.post('measurements', cross, 'supervisor')).status_code, 422)
        self.assertEqual((await self.post('invoices', self.invoice_body(certification['id'], building='Annex'))).status_code, 422)
        for identifier in ('0', str(2**63), '-1'):
            response = await self.get(f'contractor/packages/{identifier}/subcontracts', 'cable.one')
            self.assertEqual(response.status_code, 422)

    async def test_role_guards_live_recorder_revocation_and_conflicting_replays(self):
        body = self.agreement_body()
        agreement = await self.ok('agreements', body)
        self.assertEqual((await self.post('agreements', dict(body, rate_paise=3000))).status_code, 409)
        self.assertEqual((await self.post('agreements', self.agreement_body())).status_code, 409)
        for actor in ('technician', 'supervisor', 'siteengineer', 'pm', 'cable.one'):
            self.assertEqual((await self.post('agreements', self.agreement_body(), actor)).status_code, 403)
        for actor in ('technician', 'cable.one'):
            self.assertEqual((await self.view(actor)).status_code, 403)
            self.assertEqual((await self.post('measurements', self.measure_body(agreement['id']), actor)).status_code, 403)
        measurement_body = self.measure_body(agreement['id'])
        measurement = await self.ok('measurements', measurement_body, 'pm')
        self.assertEqual((await self.post('decisions', self.decision_body(measurement['id']), 'pm')).status_code, 403)
        for actor in ('supervisor', 'siteengineer', 'headoffice', 'technician', 'cable.one'):
            self.assertEqual((await self.post('decisions', self.decision_body(measurement['id']), actor)).status_code, 403)
        with transaction() as db:
            db.execute('DELETE FROM assignments WHERE account=? AND project=?', ('pm', PROJECT))
        self.assertEqual((await self.post('measurements', measurement_body, 'pm')).status_code, 422)
        self.assertEqual((await self.view('pm')).status_code, 422)
        for actor in ('supervisor', 'siteengineer', 'pm', 'technician', 'cable.one'):
            self.assertEqual((await self.post('invoices', self.invoice_body(1), actor)).status_code, 403)
            self.assertEqual((await self.post('settlements', self.settle_body(1), actor)).status_code, 403)
        # The command journal also isolates an unchanged UUID from another operation or actor.
        self.assertEqual((await self.post('measurements', dict(measurement_body, client_id=body['client_id']), 'supervisor')).status_code, 409)
        self.assertEqual((await self.post('measurements', dict(measurement_body, note='Changed'), 'pm')).status_code, 422)

    async def test_strict_values_leaf_selection_dates_and_fractional_paise(self):
        for changes in (dict(contractor_id=True), dict(package_id=2**63), dict(package_id=self.parent['id']),
                        dict(quantity_milli='100000'), dict(quantity_milli=0), dict(rate_paise=True),
                        dict(rate_paise=1.5), dict(rate_paise=100000001), dict(unit=' '), dict(reference='bad\ntext'),
                        dict(basis_note=' '), dict(unknown='field')):
            self.assertEqual((await self.post('agreements', self.agreement_body(**changes))).status_code, 422)
        agreement = await self.ok('agreements', self.agreement_body(rate_paise=1))
        for changes in (dict(cumulative_quantity_milli=1), dict(cumulative_quantity_milli=True),
                        dict(measured_on='9999-01-01'), dict(measured_on='2020-02-30'),
                        dict(agreement_id='1'), dict(work_reference=' '), dict(note='bad\ttext')):
            self.assertEqual((await self.post('measurements', self.measure_body(agreement['id'], **changes), 'supervisor')).status_code, 422)
        measurement = await self.ok('measurements', self.measure_body(agreement['id']), 'supervisor')
        self.assertEqual((await self.post('decisions', self.decision_body(measurement['id'], action='Reject'), 'pm')).status_code, 422)
        self.assertEqual((await self.post('decisions', self.decision_body(measurement['id'], action='Reject', reason=' '), 'pm')).status_code, 422)
        for path, body in (('invoices', self.invoice_body(1, amount_paise=2**63)),
                           ('settlements', self.settle_body(1, amount_paise=True))):
            self.assertEqual((await self.post(path, body)).status_code, 422)

    async def test_atomic_certification_and_command_rollback_on_posting_failure(self):
        agreement = await self.ok('agreements', self.agreement_body())
        measurement = await self.ok('measurements', self.measure_body(agreement['id']), 'supervisor')
        body = self.decision_body(measurement['id'])
        with transaction() as db:
            db.execute("CREATE TRIGGER fail_subcontract_cost BEFORE INSERT ON subcontract_postings "
                       "BEGIN SELECT RAISE(ABORT,'forced posting failure'); END")
        with self.assertRaises(sqlite3.IntegrityError):
            await self.post('decisions', body, 'pm')
        with transaction() as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM subcontract_decisions').fetchone()[0], 0)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM subcontract_certifications').fetchone()[0], 0)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM subcontract_postings').fetchone()[0], 0)
            self.assertIsNone(db.execute('SELECT 1 FROM subcontract_commands WHERE client_id=?', (body['client_id'],)).fetchone())
            db.execute('DROP TRIGGER fail_subcontract_cost')
        certification = (await self.ok('decisions', body, 'pm'))['certification']
        invoice_body = self.invoice_body(certification['id'])
        with transaction() as db:
            db.execute("CREATE TRIGGER fail_subcontract_command BEFORE INSERT ON subcontract_commands "
                       "WHEN NEW.operation='invoice' BEGIN SELECT RAISE(ABORT,'forced command failure'); END")
        with self.assertRaises(sqlite3.IntegrityError):
            await self.post('invoices', invoice_body)
        with transaction() as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM subcontract_invoices').fetchone()[0], 0)
            db.execute('DROP TRIGGER fail_subcontract_command')
        await self.ok('invoices', invoice_body)

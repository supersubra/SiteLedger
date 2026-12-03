from uuid import uuid4
import unittest

import csv
import io

from backend.app import BUILDING, PROJECT, transaction
from backend.cost_report import csv_cell
from backend import test_commercial as commercial, test_materials as materials
from backend import test_workflow as expenses


class CostReport(unittest.IsolatedAsyncioTestCase):
    asyncSetUp = materials.Materials.asyncSetUp
    located = materials.Materials.located
    estimate = materials.Materials.estimate
    seed = materials.Materials.seed
    request = materials.Materials.request
    approve = materials.Materials.approve
    dispatch = materials.Materials.dispatch
    post = materials.Materials.post
    line = commercial.CommercialBaseline.line
    quote = commercial.CommercialBaseline.quote

    async def create(self, path, body, actor='headoffice'):
        response = await self.api.post('/v1/' + path, json=body, headers=self.headers[actor])
        self.assertEqual(response.status_code, 200, response.text)
        return response.json()

    async def report(self, actor='pm', **filters):
        return await self.api.get('/v1/cost-report', headers=self.headers[actor],
                                  params=dict(dict(project=PROJECT, building=BUILDING), **filters))

    async def test_combines_existing_sources_with_inclusive_filters_and_no_double_count(self):
        estimate = await self.seed()
        request = await self.request(estimate)
        await self.approve(request)
        dispatch = await self.dispatch(request)
        self.assertEqual(await self.dispatch(request), dispatch)
        await self.create('operations/rates', dict(client_id=str(uuid4()), account='technician',
                                                   effective_from='2020-01-01', day_rate_paise=80000))
        await self.create('operations/attendance', self.located(package_id=self.leaf, account='technician',
                          work_date='2020-01-02', minutes=360), 'supervisor')
        company = await self.create('office/contractors', dict(name='Cable team'))
        agreement = await self.create('subcontracts/agreements', self.located(
            contractor_id=company['id'], package_id=self.leaf, quantity_milli=100000, rate_paise=2500,
            unit='m', reference='AG-1', basis_note='Agreed labor only'))
        measurement = await self.create('subcontracts/measurements', self.located(
            agreement_id=agreement['id'], cumulative_quantity_milli=40000,
            measured_on='2020-01-02', work_reference='MB-1'), 'supervisor')
        decision = await self.create('subcontracts/decisions',
                                     self.located(measurement_id=measurement['id'], action='Certify'), 'pm')
        invoice = await self.create('subcontracts/invoices', self.located(certification_id=decision['certification']['id'],
                                    invoice_reference='INV-1', invoiced_on='2020-01-03', amount_paise=100000))
        await self.create('subcontracts/settlements', self.located(invoice_id=invoice['id'], paid_on='2020-01-04',
                          reference='BANK-1', amount_paise=100000))
        claim = await self.create('claims', expenses.Workflow.payload(self, 3, 40000), 'technician')
        unpaid = (await self.report()).json()
        self.assertEqual(unpaid['posting_count'], 3)
        for actor, action in [('supervisor', 'Approve'), ('siteengineer', 'Approve'), ('headoffice', 'Mark payable')]:
            claim = await self.create(f"claims/{claim['id']}/decision", dict(version=claim['version'], action=action), actor)
        body = dict(version=claim['version'], action='Pay', payment_date='2020-01-05', reference='PAY-1')
        for _ in range(2):
            await self.create(f"claims/{claim['id']}/decision", body)

        report = (await self.report()).json()
        self.assertEqual((report['posting_count'], report['actual_paise']), (4, 760000))
        self.assertEqual({r['source'] for r in report['rows']}, {'dispatch', 'attendance', 'certification', 'expense'})
        self.assertEqual([head['actual_paise'] for head in report['heads']], [480000, 60000, 100000, 120000])
        day = (await self.report(from_date='2020-01-02', to_date='2020-01-02', package_id=self.leaf)).json()
        self.assertEqual((day['posting_count'], day['actual_paise']), (2, 160000))
        self.assertEqual({r['package_name'] for r in day['rows']}, {'Cable'})
        self.assertEqual((await self.report(source='expense', cost_head='Material')).json()['posting_count'], 0)
        self.assertEqual((await self.report(source='expense')).json()['rows'][0]['posted_on'], '2020-01-05')
        self.assertEqual((await self.report(building='Block B')).json()['posting_count'], 0)
        comparison = await self.api.get('/v1/comparison', headers=self.headers['pm'])
        self.assertEqual(comparison.json()['actual_paise'], 120000)

    async def test_quotation_is_project_wide_and_incorporated_variation_is_counted_once(self):
        self.assertTrue(all(value is None for value in (await self.report()).json()['quotation'].values()))
        await self.create('commercial/quotations', self.quote())  # An abandoned first draft.
        original = await self.create('commercial/quotations', self.quote())
        for action in ('Submit', 'Approve'):
            await self.create(f"commercial/quotations/{original['id']}/decision", dict(action=action))
        extra = self.line(quantity_milli=20000, rate_paise=9000)
        variation = await self.create('commercial/variations', dict(client_id=str(uuid4()), project=PROJECT,
                                      description='Additional work', lines=[extra]), 'pm')
        await self.create(f"commercial/variations/{variation['id']}/decision", dict(action='Approve'))
        filtered = dict(building='Block B', from_date='2020-01-01', cost_head='Direct labor')
        self.assertEqual((await self.report(**filtered)).json()['quotation'],
                         dict(original_paise=800000, approved_paise=800000, entitled_paise=980000))
        revision = await self.create('commercial/quotations', self.quote(
            base_revision_id=original['id'], incorporated_variation_ids=[variation['id']],
            lines=[self.line(), dict(extra, source_variation_id=variation['id'])]))
        for action in ('Submit', 'Approve'):
            await self.create(f"commercial/quotations/{revision['id']}/decision", dict(action=action))
        self.assertEqual((await self.report(**filtered)).json()['quotation'],
                         dict(original_paise=800000, approved_paise=980000, entitled_paise=980000))

    async def test_pages_keep_the_full_filtered_totals_and_unique_source_rows(self):
        estimate = await self.seed()
        request = await self.request(estimate)
        await self.approve(request)
        for index in range(51):
            await self.dispatch(request, source=f'DISPATCH-{index}', quantity=1000, amount=index)
        first = (await self.report(source='dispatch')).json()
        second = (await self.report(source='dispatch', page=2)).json()
        self.assertEqual((len(first['rows']), len(second['rows'])), (50, 1))
        rows = first['rows'] + second['rows']
        self.assertEqual([row['source_id'] for row in rows], list(range(51, 0, -1)))
        self.assertEqual((first['posting_count'], second['posting_count']), (51, 51))
        self.assertEqual((first['actual_paise'], second['actual_paise']), (1275, 1275))

    async def test_rechecks_scope_and_validates_filters(self):
        for actor in ('contractor', 'technician', 'supervisor', 'siteengineer'):
            self.assertEqual((await self.report(actor)).status_code, 403)
        for filters in (dict(project='Other', building='Annex'), dict(package_id=self.other_leaf),
                        dict(package_id=self.parent), dict(source='invoice'), dict(page=0),
                        dict(from_date='2020-02-02', to_date='2020-01-01')):
            self.assertEqual((await self.report(**filters)).status_code, 422)
        with transaction() as db:
            db.execute("DELETE FROM assignments WHERE account='pm' AND project=?", (PROJECT,))
        self.assertEqual((await self.report()).status_code, 422)
        self.assertEqual((await self.report('headoffice')).status_code, 200)

    async def export(self, actor='pm', **filters):
        return await self.api.get('/v1/cost-report.csv', headers=self.headers[actor],
                                  params=dict(dict(project=PROJECT, building=BUILDING), **filters))

    async def test_csv_export_returns_every_matching_posting_with_the_same_scope(self):
        estimate = await self.seed()
        request = await self.request(estimate)
        await self.approve(request)
        for index in range(51):
            await self.dispatch(request, source=f'DISPATCH-{index}', quantity=1000, amount=index)
        response = await self.export(source='dispatch')
        self.assertEqual(response.status_code, 200)
        self.assertTrue(response.headers['content-type'].startswith('text/csv'))
        self.assertIn('attachment; filename="cost-report-', response.headers['content-disposition'])
        rows = list(csv.DictReader(io.StringIO(response.text)))
        self.assertEqual(len(rows), 51)
        self.assertEqual(sum(int(row['amount_paise']) for row in rows), 1275)
        self.assertEqual({row['source'] for row in rows}, {'dispatch'})
        self.assertEqual(rows[0]['source_id'], '51')
        self.assertEqual((await self.export(source='expense')).text.count('\n'), 1)
        self.assertEqual((await self.export(cost_head='Subcontract labor')).text.count('\n'), 1)

    async def test_csv_export_uses_the_report_access_rules(self):
        for actor in ('contractor', 'technician', 'supervisor', 'siteengineer'):
            self.assertEqual((await self.export(actor)).status_code, 403)
        self.assertEqual((await self.export(from_date='2020-02-02', to_date='2020-01-01')).status_code, 422)
        self.assertEqual((await self.export(package_id=self.other_leaf)).status_code, 422)
        self.assertEqual((await self.export('headoffice')).status_code, 200)

    def test_csv_cells_neutralise_spreadsheet_formulas(self):
        self.assertEqual(csv_cell('=HYPERLINK("x")'), "'=HYPERLINK(\"x\")")
        self.assertEqual(csv_cell('+1'), "'+1")
        self.assertEqual(csv_cell('@sum'), "'@sum")
        self.assertEqual(csv_cell('Cable, 10 m'), 'Cable, 10 m')
        self.assertEqual(csv_cell(None), '')

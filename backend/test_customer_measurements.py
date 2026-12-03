"""Customer quantity ceilings, immutable source rates and independent PM review."""
import sqlite3
import unittest
from uuid import uuid4

from backend.app import BUILDING, PROJECT, initialize, password_digest, transaction
from backend import test_commercial as commercial


class CustomerMeasurements(unittest.IsolatedAsyncioTestCase):
    asyncSetUp = commercial.CommercialBaseline.asyncSetUp
    post = commercial.CommercialBaseline.post
    line = commercial.CommercialBaseline.line
    quote = commercial.CommercialBaseline.quote
    approve_quote = commercial.CommercialBaseline.approve_quote
    variation = commercial.CommercialBaseline.variation

    def measurement(self, quote_id, **changes):
        return dict(dict(client_id=str(uuid4()), project=PROJECT, building=BUILDING,
                         package_id=self.leaf, cost_head='Material', unit='m', source_variation_id=None,
                         source_quotation_id=quote_id, cumulative_quantity_milli=40000,
                         measured_on='2020-01-02', work_reference='CUSTOMER-MB-1', note='Jointly measured'), **changes)

    def decision(self, identifier, **changes):
        return dict(dict(client_id=str(uuid4()), project=PROJECT, building=BUILDING,
                         measurement_id=identifier, action='Certify', reason=''), **changes)

    async def ok(self, path, body, actor='headoffice'):
        response = await self.post('customer-measurements/' + path, body, actor)
        self.assertEqual(response.status_code, 200, response.text)
        return response.json()

    async def view(self, actor='headoffice', **changes):
        return await self.api.get('/v1/customer-measurements', params=dict(
            dict(project=PROJECT, building=BUILDING), **changes), headers=self.headers[actor])

    async def certify(self, quote_id, **changes):
        measured = await self.ok('measurements', self.measurement(quote_id, **changes))
        certified = await self.ok('decisions', self.decision(measured['id'], building=changes.get('building', BUILDING)), 'pm')
        return measured, certified['certification']

    async def test_cumulative_certification_snapshots_retries_and_no_actual_or_billing_cost(self):
        quote = await self.approve_quote()
        report_before = await self.api.get('/v1/cost-report', params={'project': PROJECT, 'building': BUILDING}, headers=self.headers['pm'])
        self.assertEqual(report_before.status_code, 200, report_before.text)
        body = self.measurement(quote['id'])
        measurement = await self.ok('measurements', body)
        self.assertEqual(measurement['status'], 'Pending')
        self.assertEqual((measurement['quantity_milli'], measurement['rate_paise'], measurement['amount_paise']), (40000, 8000, 320000))
        self.assertEqual((measurement['source_quotation_id'], measurement['source_variation_id'], measurement['entitlement_quantity_milli']),
                         (quote['id'], None, 100000))
        self.assertTrue(measurement['created_at'].endswith('Z'))
        decision_body = self.decision(measurement['id'])
        decision = await self.ok('decisions', decision_body, 'pm')
        self.assertEqual(decision['certification']['amount_paise'], 320000)
        initialize()
        self.assertEqual(await self.ok('measurements', body), measurement)
        self.assertEqual(await self.ok('decisions', decision_body, 'pm'), decision)
        _, second = await self.certify(quote['id'], cumulative_quantity_milli=60000, measured_on='2020-01-03')
        self.assertEqual((second['quantity_milli'], second['cumulative_quantity_milli'], second['amount_paise']), (20000, 60000, 160000))
        view = (await self.view()).json()
        self.assertEqual([row['status'] for row in view['measurements']], ['Certified', 'Certified'])
        self.assertEqual(view['entitlements'][0]['certified_quantity_milli'], 60000)
        self.assertEqual(view['entitlements'][0]['location_certified_quantity_milli'], 60000)
        report_after = await self.api.get('/v1/cost-report', params={'project': PROJECT, 'building': BUILDING}, headers=self.headers['pm'])
        self.assertEqual(report_after.json(), report_before.json())
        with transaction() as db:
            for table in ('postings', 'subcontract_postings', 'attendance_postings', 'material_postings'):
                self.assertEqual(db.execute(f'SELECT COUNT(*) FROM {table}').fetchone()[0], 0)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM customer_certifications').fetchone()[0], 2)

    async def test_pending_rejection_replacement_duplicate_and_date_guards(self):
        quote = await self.approve_quote()
        pending = await self.ok('measurements', self.measurement(quote['id']))
        duplicate = await self.post('customer-measurements/measurements', self.measurement(quote['id']))
        self.assertEqual(duplicate.status_code, 409)
        for reason in ('', ' '):
            response = await self.post('customer-measurements/decisions', self.decision(pending['id'], action='Reject', reason=reason), 'pm')
            self.assertEqual(response.status_code, 422)
        await self.ok('decisions', self.decision(pending['id'], action='Reject', reason='Wrong run'), 'pm')
        _, first = await self.certify(quote['id'], cumulative_quantity_milli=30000)
        for changes in (dict(cumulative_quantity_milli=30000), dict(cumulative_quantity_milli=29000),
                        dict(cumulative_quantity_milli=100001), dict(measured_on='2020-01-01')):
            response = await self.post('customer-measurements/measurements', self.measurement(quote['id'], **changes))
            self.assertEqual(response.status_code, 422, response.text)
        repeat = await self.post('customer-measurements/decisions', self.decision(first['measurement_id']), 'pm')
        self.assertEqual(repeat.status_code, 409)
        self.assertEqual([row['status'] for row in (await self.view()).json()['measurements']], ['Rejected', 'Certified'])

    async def test_project_ceiling_across_buildings_is_rechecked_on_certification(self):
        quote = await self.approve_quote()
        with transaction() as db:
            db.execute('INSERT INTO buildings VALUES(?,?)', (PROJECT, 'Annex'))
        main = await self.ok('measurements', self.measurement(quote['id'], cumulative_quantity_milli=60000))
        annex = await self.ok('measurements', self.measurement(quote['id'], building='Annex', cumulative_quantity_milli=50000))
        await self.ok('decisions', self.decision(main['id']), 'pm')
        response = await self.post('customer-measurements/decisions', self.decision(annex['id'], building='Annex'), 'pm')
        self.assertEqual(response.status_code, 409)
        await self.ok('decisions', self.decision(annex['id'], building='Annex', action='Reject', reason='Project balance only 40 m'), 'pm')
        _, certified = await self.certify(quote['id'], building='Annex', cumulative_quantity_milli=40000)
        self.assertEqual(certified['quantity_milli'], 40000)
        annex_view = (await self.view(building='Annex')).json()
        self.assertEqual(annex_view['entitlements'][0]['certified_quantity_milli'], 100000)
        self.assertEqual(annex_view['entitlements'][0]['location_certified_quantity_milli'], 40000)
        self.assertEqual(len(annex_view['certifications']), 1)
        self.assertEqual(len((await self.view()).json()['certifications']), 1)
        too_many = await self.post('customer-measurements/measurements', self.measurement(quote['id'], cumulative_quantity_milli=61000))
        self.assertEqual(too_many.status_code, 422)

    async def test_variation_tranches_incorporation_and_historical_source_rate(self):
        quote = await self.approve_quote()
        change, body = await self.variation()
        # Unapproved increments are unavailable for customer certification.
        response = await self.post('customer-measurements/measurements', self.measurement(quote['id'], source_variation_id=change['id'], cumulative_quantity_milli=10000))
        self.assertEqual(response.status_code, 422)
        self.assertEqual((await self.post(f"commercial/variations/{change['id']}/decision", {'action': 'Approve'})).status_code, 200)
        _, original = await self.certify(quote['id'])
        _, varied = await self.certify(quote['id'], source_variation_id=change['id'], cumulative_quantity_milli=10000)
        self.assertEqual((original['rate_paise'], varied['rate_paise'], varied['amount_paise']), (8000, 9000, 90000))
        source = dict(body['lines'][0], source_variation_id=change['id'])
        revised = await self.approve_quote(self.quote(base_revision_id=quote['id'], incorporated_variation_ids=[change['id']],
                                                     lines=[self.line(rate_paise=8500), source]))
        view = (await self.view()).json()
        self.assertEqual(len(view['entitlements']), 2)
        self.assertEqual([row['certified_quantity_milli'] for row in view['entitlements']], [40000, 10000])
        _, extra = await self.certify(revised['id'], source_variation_id=change['id'], cumulative_quantity_milli=20000)
        self.assertEqual((extra['quantity_milli'], extra['rate_paise']), (10000, 9000))
        _, current = await self.certify(revised['id'], cumulative_quantity_milli=50000)
        self.assertEqual((current['quantity_milli'], current['rate_paise']), (10000, 8500))
        history = (await self.view()).json()['certifications']
        self.assertEqual(history[0]['source_quotation_id'], quote['id'])
        self.assertEqual(history[0]['rate_paise'], 8000)

    async def test_stale_measurement_requires_rejection_and_revision_cannot_reduce_certified_floor(self):
        quote = await self.approve_quote()
        stale = await self.ok('measurements', self.measurement(quote['id']))
        revision = await self.approve_quote(self.quote(base_revision_id=quote['id'], lines=[self.line(rate_paise=8500)]))
        response = await self.post('customer-measurements/decisions', self.decision(stale['id']), 'pm')
        self.assertEqual(response.status_code, 409)
        await self.ok('decisions', self.decision(stale['id'], action='Reject', reason='Updated quotation'), 'pm')
        await self.certify(revision['id'])
        reduced = self.quote(base_revision_id=revision['id'], lines=[self.line(quantity_milli=30000)])
        response = await self.post('commercial/quotations', reduced)
        self.assertEqual(response.status_code, 409)
        # A valid submitted revision can become invalid while waiting for approval.
        draft = await self.post('commercial/quotations', self.quote(base_revision_id=revision['id'], lines=[self.line(quantity_milli=50000)]))
        self.assertEqual(draft.status_code, 200, draft.text)
        number = draft.json()['id']
        self.assertEqual((await self.post(f'commercial/quotations/{number}/decision', {'action': 'Submit'})).status_code, 200)
        await self.certify(revision['id'], cumulative_quantity_milli=60000)
        approval = await self.post(f'commercial/quotations/{number}/decision', {'action': 'Approve'})
        self.assertEqual(approval.status_code, 409)
        view = await self.api.get('/v1/commercial', params={'project': PROJECT}, headers=self.headers['headoffice'])
        self.assertEqual(next(row for row in view.json()['quotations'] if row['id'] == revision['id'])['status'], 'Approved')

    async def test_role_self_decision_live_revocation_and_conflicting_replay_guards(self):
        quote = await self.approve_quote()
        body = self.measurement(quote['id'])
        measured = await self.ok('measurements', body)
        for actor in ('technician', 'supervisor', 'siteengineer'):
            self.assertEqual((await self.view(actor)).status_code, 403 if actor == 'technician' else 200)
            self.assertEqual((await self.post('customer-measurements/measurements', body, actor)).status_code, 403)
        self.assertEqual((await self.post('customer-measurements/decisions', self.decision(measured['id']))).status_code, 403)
        self.assertEqual((await self.post('customer-measurements/measurements', dict(body, note='Changed'))).status_code, 409)
        self.assertEqual((await self.post('customer-measurements/measurements', body, 'pm')).status_code, 409)
        self.assertEqual((await self.post('customer-measurements/decisions', self.decision(measured['id'], client_id=body['client_id']), 'pm')).status_code, 409)
        decision_body = self.decision(measured['id'])
        await self.ok('decisions', decision_body, 'pm')
        own = await self.ok('measurements', self.measurement(quote['id'], cumulative_quantity_milli=50000), 'pm')
        self.assertEqual((await self.post('customer-measurements/decisions', self.decision(own['id']), 'pm')).status_code, 403)
        self.assertEqual((await self.post('customer-measurements/decisions', self.decision(own['id'], action='Reject', reason='Wrong'), 'pm')).status_code, 403)
        salt = 'af' * 16
        credential = salt + ':' + password_digest('personal', salt)
        with transaction() as db:
            db.execute('INSERT INTO accounts VALUES(?,?,?)', ('pm.other', 'pm', credential))
            db.execute('INSERT INTO assignments VALUES(?,?)', ('pm.other', PROJECT))
        login = await self.api.post('/v1/login', json={'account': 'pm.other', 'password': 'personal'})
        self.assertEqual(login.status_code, 200, login.text)
        self.headers['pm.other'] = {'Authorization': 'Bearer ' + login.json()['token']}
        independent = await self.ok('decisions', self.decision(own['id']), 'pm.other')
        self.assertEqual(independent['certification']['quantity_milli'], 10000)
        self.assertEqual(independent['certification']['created_by'], 'pm.other')
        with transaction() as db:
            db.execute('DELETE FROM assignments WHERE account=? AND project=?', ('pm', PROJECT))
        self.assertEqual((await self.view('pm')).status_code, 422)
        self.assertEqual((await self.post('customer-measurements/decisions', decision_body, 'pm')).status_code, 422)
        self.assertEqual((await self.post('customer-measurements/measurements', self.measurement(quote['id']), 'pm')).status_code, 422)
        # A role changed to contractor cannot reuse a live staff token or stale project assignment.
        with transaction() as db:
            db.execute("UPDATE accounts SET role='contractor' WHERE id='pm'")
            db.execute('INSERT INTO assignments VALUES(?,?)', ('pm', PROJECT))
        self.assertEqual((await self.view('pm')).status_code, 403)
        self.assertEqual((await self.post('customer-measurements/decisions', decision_body, 'pm')).status_code, 403)
        self.assertEqual((await self.post('customer-measurements/measurements', body, 'pm')).status_code, 403)
        self.assertEqual((await self.api.get('/v1/customer-measurements', params={'project': PROJECT, 'building': BUILDING})).status_code, 401)

    async def test_strict_values_zero_rates_fractional_paise_and_exact_leaf(self):
        self.assertEqual((await self.view()).json()['entitlements'], [])
        quote = await self.approve_quote(self.quote(lines=[self.line(rate_paise=1)]))
        for changes in (dict(package_id=True), dict(package_id=self.root), dict(package_id=2**63),
                        dict(source_quotation_id=True), dict(source_variation_id='1'), dict(cumulative_quantity_milli='40000'),
                        dict(cumulative_quantity_milli=True), dict(cumulative_quantity_milli=0), dict(cumulative_quantity_milli=1),
                        dict(measured_on='9999-01-01'), dict(measured_on='2020-02-30'), dict(unit=' '),
                        dict(work_reference='bad\ntext'), dict(work_reference=' '), dict(note='bad\ttext'), dict(rate_paise=8000)):
            response = await self.post('customer-measurements/measurements', self.measurement(quote['id'], **changes))
            self.assertEqual(response.status_code, 422, (changes, response.text))
        self.assertEqual((await self.post('customer-measurements/measurements', self.measurement(quote['id'], source_quotation_id=999))).status_code, 409)
        zero = await self.approve_quote(self.quote(base_revision_id=quote['id'], lines=[self.line(rate_paise=0)]))
        _, cert = await self.certify(zero['id'], cumulative_quantity_milli=1)
        self.assertEqual((cert['quantity_milli'], cert['amount_paise'], cert['rate_paise']), (1, 0, 0))

    async def test_cross_location_and_atomic_certification_command_rollback(self):
        quote = await self.approve_quote()
        measured = await self.ok('measurements', self.measurement(quote['id']))
        with transaction() as db:
            db.execute('INSERT INTO buildings VALUES(?,?)', (PROJECT, 'Annex'))
        cross = await self.post('customer-measurements/decisions', self.decision(measured['id'], building='Annex'), 'pm')
        self.assertEqual(cross.status_code, 422)
        body = self.decision(measured['id'])
        with transaction() as db:
            db.execute("CREATE TRIGGER fail_customer_cert BEFORE INSERT ON customer_certifications "
                       "BEGIN SELECT RAISE(ABORT,'forced certification failure'); END")
        with self.assertRaises(sqlite3.IntegrityError):
            await self.post('customer-measurements/decisions', body, 'pm')
        with transaction() as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM customer_measurement_decisions').fetchone()[0], 0)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM customer_certifications').fetchone()[0], 0)
            self.assertIsNone(db.execute('SELECT 1 FROM customer_measurement_commands WHERE client_id=?', (body['client_id'],)).fetchone())
            db.execute('DROP TRIGGER fail_customer_cert')
            db.execute("CREATE TRIGGER fail_customer_command BEFORE INSERT ON customer_measurement_commands "
                       "WHEN NEW.operation='decision' BEGIN SELECT RAISE(ABORT,'forced journal failure'); END")
        with self.assertRaises(sqlite3.IntegrityError):
            await self.post('customer-measurements/decisions', body, 'pm')
        with transaction() as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM customer_measurement_decisions').fetchone()[0], 0)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM customer_certifications').fetchone()[0], 0)
            db.execute('DROP TRIGGER fail_customer_command')
        await self.ok('decisions', body, 'pm')

    def field_check(self, identifier, **changes):
        return dict(dict(client_id=str(uuid4()), project=PROJECT, building=BUILDING,
                         field_measurement_id=identifier, action='Submit', reason='Checked on site'), **changes)

    def assert_quantity_only(self, value):
        if isinstance(value, dict):
            for key, item in value.items():
                self.assertNotIn(key, ('rate_paise', 'amount_paise', 'gst_basis_points', 'body', 'response'))
                self.assert_quantity_only(item)
        elif isinstance(value, list):
            for item in value:
                self.assert_quantity_only(item)

    async def test_field_capture_engineer_submission_pm_certificate_and_redacted_history(self):
        quote = await self.approve_quote()
        body = self.measurement(quote['id'])
        field = await self.ok('field-measurements', body, 'supervisor')
        self.assertEqual((field['status'], field['description'], field['quantity_milli']),
                         ('Awaiting engineer', 'Cable installation', 40000))
        self.assert_quantity_only(field)
        self.assertEqual(await self.ok('field-measurements', body, 'supervisor'), field)
        check_body = self.field_check(field['id'])
        check = await self.ok('field-checks', check_body, 'siteengineer')
        self.assert_quantity_only(check)
        self.assertEqual(await self.ok('field-checks', check_body, 'siteengineer'), check)
        commercial_view = (await self.view()).json()
        measurement = commercial_view['measurements'][0]
        self.assertEqual((measurement['created_by'], measurement['field_created_by'], measurement['field_measurement_id']),
                         ('siteengineer', 'supervisor', field['id']))
        self.assertEqual((measurement['rate_paise'], measurement['amount_paise']), (8000, 320000))
        decision = await self.ok('decisions', self.decision(measurement['id']), 'pm')
        self.assertEqual(decision['certification']['amount_paise'], 320000)
        initialize()
        for actor in ('supervisor', 'siteengineer'):
            view = (await self.view(actor)).json()
            self.assert_quantity_only(view)
            self.assertEqual(view['field_measurements'][0]['status'], 'Submitted')
            self.assertEqual(view['measurements'][0]['status'], 'Certified')
            self.assertEqual(view['certifications'][0]['quantity_milli'], 40000)
        with transaction() as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM customer_measurements').fetchone()[0], 1)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM customer_field_checks').fetchone()[0], 1)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM postings').fetchone()[0], 0)

    async def test_field_duplicate_guards_and_rejection_release(self):
        quote = await self.approve_quote()
        body = self.measurement(quote['id'])
        field = await self.ok('field-measurements', body, 'supervisor')
        for path, actor in (('field-measurements', 'supervisor'), ('measurements', 'headoffice')):
            self.assertEqual((await self.post('customer-measurements/' + path,
                                            self.measurement(quote['id']), actor)).status_code, 409)
        for reason in ('', ' '):
            response = await self.post('customer-measurements/field-checks',
                                       self.field_check(field['id'], action='Reject', reason=reason), 'siteengineer')
            self.assertEqual(response.status_code, 422)
        rejection = await self.ok('field-checks', self.field_check(field['id'], action='Reject', reason='Wrong run'), 'siteengineer')
        self.assertIsNone(rejection['measurement_id'])
        self.assertEqual((await self.view('supervisor')).json()['field_measurements'][0]['status'], 'Rejected')
        self.assertEqual((await self.post('customer-measurements/field-checks', self.field_check(field['id']), 'siteengineer')).status_code, 409)
        measured = await self.ok('measurements', self.measurement(quote['id']))
        self.assertEqual((await self.post('customer-measurements/field-measurements', self.measurement(quote['id']), 'supervisor')).status_code, 409)
        await self.ok('decisions', self.decision(measured['id'], action='Reject', reason='Replace field record'), 'pm')
        await self.ok('field-measurements', self.measurement(quote['id']), 'supervisor')

    async def test_field_live_permissions_replays_cross_location_and_strict_commands(self):
        quote = await self.approve_quote()
        body = self.measurement(quote['id'])
        for actor in ('headoffice', 'pm', 'technician', 'siteengineer'):
            self.assertEqual((await self.post('customer-measurements/field-measurements', body, actor)).status_code, 403)
        self.assertEqual((await self.post('customer-measurements/field-measurements', dict(body, rate_paise=1), 'supervisor')).status_code, 422)
        field = await self.ok('field-measurements', body, 'supervisor')
        self.assertEqual((await self.post('customer-measurements/field-measurements', dict(body, note='Changed'), 'supervisor')).status_code, 409)
        check_body = self.field_check(field['id'])
        for actor in ('headoffice', 'pm', 'technician', 'supervisor'):
            self.assertEqual((await self.post('customer-measurements/field-checks', check_body, actor)).status_code, 403)
        with transaction() as db:
            db.execute('INSERT INTO buildings VALUES(?,?)', (PROJECT, 'Annex'))
        self.assertEqual((await self.post('customer-measurements/field-checks', dict(check_body, building='Annex'), 'siteengineer')).status_code, 422)
        await self.ok('field-checks', check_body, 'siteengineer')
        with transaction() as db:
            db.execute('DELETE FROM assignments WHERE account IN (?,?)', ('supervisor', 'siteengineer'))
        for actor in ('supervisor', 'siteengineer'):
            self.assertEqual((await self.view(actor)).status_code, 422)
        self.assertEqual((await self.post('customer-measurements/field-measurements', body, 'supervisor')).status_code, 422)
        self.assertEqual((await self.post('customer-measurements/field-checks', check_body, 'siteengineer')).status_code, 422)
        with transaction() as db:
            db.execute("UPDATE accounts SET role='contractor' WHERE id IN ('supervisor','siteengineer')")
            db.executemany('INSERT INTO assignments VALUES(?,?)', [('supervisor', PROJECT), ('siteengineer', PROJECT)])
        for actor in ('supervisor', 'siteengineer'):
            self.assertEqual((await self.view(actor)).status_code, 403)
        self.assertEqual((await self.post('customer-measurements/field-measurements', body, 'supervisor')).status_code, 403)
        self.assertEqual((await self.post('customer-measurements/field-checks', check_body, 'siteengineer')).status_code, 403)

    async def test_field_stale_quote_requires_reject_and_new_capture(self):
        quote = await self.approve_quote()
        field = await self.ok('field-measurements', self.measurement(quote['id']), 'supervisor')
        revision = await self.approve_quote(self.quote(base_revision_id=quote['id'], lines=[self.line(rate_paise=8500)]))
        self.assertEqual((await self.post('customer-measurements/field-checks', self.field_check(field['id']), 'siteengineer')).status_code, 409)
        await self.ok('field-checks', self.field_check(field['id'], action='Reject', reason='Quotation changed'), 'siteengineer')
        field = await self.ok('field-measurements', self.measurement(revision['id']), 'supervisor')
        checked = await self.ok('field-checks', self.field_check(field['id']), 'siteengineer')
        measurement = (await self.view()).json()['measurements'][0]
        self.assertEqual(measurement['amount_paise'], 340000)
        await self.approve_quote(self.quote(base_revision_id=revision['id'], lines=[self.line(rate_paise=9000)]))
        self.assertEqual((await self.post('customer-measurements/decisions', self.decision(checked['measurement_id']), 'pm')).status_code, 409)

    async def test_field_global_ceiling_rechecked_at_engineer_and_pm_stages(self):
        quote = await self.approve_quote()
        with transaction() as db:
            db.execute('INSERT INTO buildings VALUES(?,?)', (PROJECT, 'Annex'))
        field = await self.ok('field-measurements', self.measurement(quote['id'], cumulative_quantity_milli=60000), 'supervisor')
        await self.certify(quote['id'], building='Annex', cumulative_quantity_milli=50000)
        self.assertEqual((await self.post('customer-measurements/field-checks', self.field_check(field['id']), 'siteengineer')).status_code, 422)
        await self.ok('field-checks', self.field_check(field['id'], action='Reject', reason='Balance reduced'), 'siteengineer')
        field = await self.ok('field-measurements', self.measurement(quote['id'], cumulative_quantity_milli=50000), 'supervisor')
        checked = await self.ok('field-checks', self.field_check(field['id']), 'siteengineer')
        await self.certify(quote['id'], building='Annex', cumulative_quantity_milli=60000)
        self.assertEqual((await self.post('customer-measurements/decisions', self.decision(checked['measurement_id']), 'pm')).status_code, 409)

    async def test_field_role_changes_cannot_self_check_or_self_certify(self):
        quote = await self.approve_quote()
        field = await self.ok('field-measurements', self.measurement(quote['id']), 'supervisor')
        with transaction() as db:
            db.execute("UPDATE accounts SET role='siteengineer' WHERE id='supervisor'")
        self.assertEqual((await self.post('customer-measurements/field-checks', self.field_check(field['id']), 'supervisor')).status_code, 403)
        checked = await self.ok('field-checks', self.field_check(field['id']), 'siteengineer')
        with transaction() as db:
            db.execute("UPDATE accounts SET role='pm' WHERE id IN ('supervisor','siteengineer')")
        for actor in ('supervisor', 'siteengineer'):
            self.assertEqual((await self.post('customer-measurements/decisions', self.decision(checked['measurement_id']), actor)).status_code, 403)
        await self.ok('decisions', self.decision(checked['measurement_id']), 'pm')

    async def test_field_atomic_submit_rollback_and_fractional_value_capture(self):
        quote = await self.approve_quote()
        field = await self.ok('field-measurements', self.measurement(quote['id']), 'supervisor')
        body = self.field_check(field['id'])
        for trigger in (
            "CREATE TRIGGER fail_field BEFORE INSERT ON customer_field_checks BEGIN SELECT RAISE(ABORT,'forced field check failure'); END",
            "CREATE TRIGGER fail_field BEFORE INSERT ON customer_measurement_commands WHEN NEW.operation='field-check' BEGIN SELECT RAISE(ABORT,'forced command failure'); END",
        ):
            with transaction() as db:
                db.execute(trigger)
            with self.assertRaises(sqlite3.IntegrityError):
                await self.post('customer-measurements/field-checks', body, 'siteengineer')
            with transaction() as db:
                self.assertEqual(db.execute('SELECT COUNT(*) FROM customer_measurements').fetchone()[0], 0)
                self.assertEqual(db.execute('SELECT COUNT(*) FROM customer_field_checks').fetchone()[0], 0)
                self.assertIsNone(db.execute('SELECT 1 FROM customer_measurement_commands WHERE client_id=?', (body['client_id'],)).fetchone())
                db.execute('DROP TRIGGER fail_field')
        checked = await self.ok('field-checks', body, 'siteengineer')
        await self.ok('decisions', self.decision(checked['measurement_id'], action='Reject', reason='Replace'), 'pm')
        revised = await self.approve_quote(self.quote(base_revision_id=quote['id'], lines=[self.line(rate_paise=1)]))
        field = await self.ok('field-measurements', self.measurement(revised['id'], cumulative_quantity_milli=1), 'supervisor')
        self.assertEqual((await self.post('customer-measurements/field-checks', self.field_check(field['id']), 'siteengineer')).status_code, 422)
        self.assert_quantity_only((await self.view('supervisor')).json())

    async def test_field_variation_identity_survives_incorporation_and_downgrade_hides_replay(self):
        quote = await self.approve_quote()
        change, variation_body = await self.variation()
        await self.post(f"commercial/variations/{change['id']}/decision", {'action': 'Approve'})
        source = dict(variation_body['lines'][0], source_variation_id=change['id'])
        revised = await self.approve_quote(self.quote(base_revision_id=quote['id'], incorporated_variation_ids=[change['id']],
                                                     lines=[self.line(), source]))
        field = await self.ok('field-measurements', self.measurement(revised['id'], source_variation_id=change['id'],
                                                                   cumulative_quantity_milli=10000), 'supervisor')
        checked = await self.ok('field-checks', self.field_check(field['id']), 'siteengineer')
        certificate = await self.ok('decisions', self.decision(checked['measurement_id']), 'pm')
        self.assertEqual((certificate['certification']['source_variation_id'], certificate['certification']['rate_paise'],
                          certificate['certification']['quantity_milli']), (change['id'], 9000, 10000))
        body = self.measurement(revised['id'])
        await self.ok('measurements', body)
        with transaction() as db:
            db.execute("UPDATE accounts SET role='supervisor' WHERE id='headoffice'")
        view = await self.view('headoffice')
        self.assertEqual(view.status_code, 200)
        self.assert_quantity_only(view.json())
        self.assertEqual((await self.post('customer-measurements/measurements', body)).status_code, 403)

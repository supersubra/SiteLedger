"""Field cost capture against the real API, including retry and authorization boundaries."""
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from uuid import uuid4

import httpx

from backend.app import app, initialize, PROJECT, BUILDING, transaction


class Operations(unittest.IsolatedAsyncioTestCase):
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
            response = await self.api.post('/v1/login', json={'account': role, 'password': 'test'})
            self.assertEqual(response.status_code, 200, response.text)
            self.headers[role] = {'Authorization': 'Bearer ' + response.json()['token']}
        with transaction() as db:
            # Two-level fixture leaves and unrelated project exercise exact project scope.
            db.execute('INSERT INTO project_settings VALUES(?,NULL,2)', (PROJECT,))
            self.parent = db.execute('INSERT INTO work_packages(project,level,name,name_key) '
                                     "VALUES(?,1,'Electrical','electrical')", (PROJECT,)).lastrowid
            self.leaf = db.execute('INSERT INTO work_packages(project,parent_id,level,name,name_key) '
                                   "VALUES(?,?,2,'Earthing','earthing')", (PROJECT, self.parent)).lastrowid
            self.second_leaf = db.execute('INSERT INTO work_packages(project,parent_id,level,name,name_key) '
                                          "VALUES(?,?,2,'Lighting','lighting')", (PROJECT, self.parent)).lastrowid
            db.execute("INSERT INTO buildings VALUES('Other','Annex')")
            db.execute("INSERT INTO project_settings VALUES('Other',NULL,2)")
            other_parent = db.execute("INSERT INTO work_packages(project,level,name,name_key) "
                                      "VALUES('Other',1,'Other','other')").lastrowid
            self.other_leaf = db.execute('INSERT INTO work_packages(project,parent_id,level,name,name_key) '
                                         "VALUES('Other',?,2,'Other leaf','other leaf')", (other_parent,)).lastrowid
            db.execute("INSERT INTO accounts VALUES('contractor','contractor',NULL)")
        # Inject a session with a known token; contractor never receives employee scope.
        import hashlib
        with transaction() as db:
            db.execute('INSERT INTO sessions VALUES(?,?,?)',
                       (hashlib.sha256(b'contractor-token').hexdigest(), 'contractor', 9999999999))
            db.execute('INSERT INTO assignments VALUES(?,?)', ('contractor', PROJECT))
        self.headers['contractor'] = {'Authorization': 'Bearer contractor-token'}

    async def post(self, resource, body, actor='headoffice'):
        return await self.api.post('/v1/operations/' + resource, json=body, headers=self.headers[actor])

    async def view(self, actor='headoffice', project=PROJECT, building=BUILDING):
        return await self.api.get('/v1/operations', params=dict(project=project, building=building),
                                  headers=self.headers[actor])

    def rate(self, **changes):
        return dict(dict(client_id=str(uuid4()), account='technician', effective_from='2026-12-01',
                         day_rate_paise=80000), **changes)

    def entry(self, **changes):
        return dict(dict(client_id=str(uuid4()), project=PROJECT, building=BUILDING, package_id=self.leaf,
                         work_area='Room 101', work_date='2026-12-02', account='technician', minutes=360), **changes)

    def note(self, **changes):
        body = self.entry()
        del body['account'], body['minutes']
        return dict(dict(body, text='Earthing work completed'), **changes)

    async def test_exact_valuation_retry_and_rate_snapshots(self):
        rate_body = self.rate()
        rate = await self.post('rates', rate_body)
        self.assertEqual(rate.status_code, 200, rate.text)
        self.assertEqual((await self.post('rates', rate_body)).json(), rate.json())
        self.assertEqual((await self.post('rates', dict(rate_body, day_rate_paise=90000))).status_code, 409)
        self.assertEqual((await self.post('rates', self.rate())).status_code, 409)
        body = self.entry()
        attendance = await self.post('attendance', body, 'supervisor')
        self.assertEqual(attendance.status_code, 200, attendance.text)
        row = attendance.json()
        self.assertEqual((row['minutes'], row['day_rate_paise'], row['amount_paise']), (360, 80000, 60000))
        self.assertEqual(row['rate_id'], rate.json()['id'])
        self.assertEqual(row['created_by'], 'supervisor')
        self.assertTrue(row['created_at'].endswith('Z'))
        # Backdated additions select a new rate only for new entries; retries keep their original values.
        new_rate = await self.post('rates', self.rate(effective_from='2026-12-02', day_rate_paise=96000))
        self.assertEqual(new_rate.status_code, 200, new_rate.text)
        self.assertEqual((await self.post('attendance', body, 'supervisor')).json(), row)
        changed = await self.post('attendance', dict(body, minutes=480), 'supervisor')
        self.assertEqual(changed.status_code, 409)
        duplicate = await self.post('attendance', dict(body, client_id=str(uuid4())), 'siteengineer')
        self.assertEqual(duplicate.status_code, 409)
        other_owner = await self.post('attendance', body, 'siteengineer')
        self.assertEqual(other_owner.status_code, 409)
        second = await self.post('attendance', self.entry(package_id=self.second_leaf), 'siteengineer')
        self.assertEqual(second.status_code, 200, second.text)
        self.assertEqual(second.json()['amount_paise'], 72000)
        initialize()
        self.assertEqual((await self.post('attendance', body, 'supervisor')).json(), row)
        with transaction() as db:
            self.assertEqual(tuple(db.execute('SELECT COUNT(*),SUM(amount_paise) FROM attendance_postings').fetchone()),
                             (2, 132000))
            self.assertEqual(db.execute('SELECT COUNT(*) FROM postings').fetchone()[0], 0)
        # The old comparison remains explicitly paid site overhead.
        comparison = await self.api.get('/v1/comparison', headers=self.headers['headoffice'])
        self.assertEqual(comparison.json()['actual_paise'], 0)

    async def test_rates_dates_strict_values_and_no_partial_costs(self):
        no_rate = await self.post('attendance', self.entry(), 'supervisor')
        self.assertEqual(no_rate.status_code, 422)
        await self.post('rates', self.rate(effective_from='2026-12-03'))
        self.assertEqual((await self.post('attendance', self.entry(), 'supervisor')).status_code, 422)
        await self.post('rates', self.rate(day_rate_paise=1))
        fractional = await self.post('attendance', self.entry(), 'supervisor')
        self.assertEqual(fractional.status_code, 422)
        self.assertIn('rounding policy', fractional.text)
        valid = await self.post('attendance', self.entry(minutes=480), 'supervisor')
        self.assertEqual(valid.status_code, 200, valid.text)
        self.assertEqual(valid.json()['amount_paise'], 1)
        for value in (True, '360', 1.5, 0, -1, 1441, 2 ** 63):
            self.assertEqual((await self.post('attendance', self.entry(minutes=value), 'supervisor')).status_code, 422)
        for value in (True, '1', 1.5, 0, -1, 2 ** 63):
            self.assertEqual((await self.post('attendance', self.entry(package_id=value), 'supervisor')).status_code, 422)
        for value in (True, '80000', 1.5, 0, -1, 100000001):
            self.assertEqual((await self.post('rates', self.rate(day_rate_paise=value))).status_code, 422)
        for value in ('headoffice', 'contractor', 'missing', ' '):
            self.assertEqual((await self.post('rates', self.rate(account=value))).status_code, 422)
        self.assertEqual((await self.post('attendance', self.entry(amount_paise=1), 'supervisor')).status_code, 422)
        self.assertEqual((await self.post('rates', self.rate(effective_from='bad'))).status_code, 422)
        with transaction() as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM attendance').fetchone()[0], 1)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM attendance_postings').fetchone()[0], 1)

    async def test_day_total_across_projects_and_assignment_boundaries(self):
        await self.post('rates', self.rate())
        response = await self.post('attendance', self.entry(minutes=960), 'supervisor')
        self.assertEqual(response.status_code, 200, response.text)
        with transaction() as db:
            db.execute("INSERT INTO assignments VALUES('technician','Other')")
        response = await self.post('attendance', self.entry(project='Other', building='Annex',
                                                          package_id=self.other_leaf, minutes=480))
        self.assertEqual(response.status_code, 200, response.text)
        response = await self.post('attendance', self.entry(package_id=self.second_leaf, minutes=3), 'pm')
        self.assertEqual(response.status_code, 422)
        self.assertIn('24 hours', response.text)
        for changes in (dict(package_id=self.parent), dict(package_id=self.other_leaf), dict(building='Missing'),
                        dict(account='contractor'), dict(account='missing'), dict(work_area='bad\x00value')):
            response = await self.post('attendance', self.entry(**changes), 'supervisor')
            self.assertEqual(response.status_code, 422, response.text)
        with transaction() as db:
            db.execute('DELETE FROM assignments WHERE account=? AND project=?', ('technician', PROJECT))
        self.assertEqual((await self.post('attendance', self.entry(work_date='2026-12-03'), 'supervisor')).status_code, 422)
        self.assertEqual((await self.view('technician')).status_code, 422)
        with transaction() as db:
            db.execute('DELETE FROM assignments WHERE account=? AND project=?', ('supervisor', PROJECT))
        self.assertEqual((await self.view('supervisor')).status_code, 422)
        self.assertEqual((await self.post('attendance', self.entry(), 'supervisor')).status_code, 422)

    async def test_notes_idempotency_ownership_scope_and_roles(self):
        body = self.note()
        note = await self.post('notes', body, 'technician')
        self.assertEqual(note.status_code, 200, note.text)
        self.assertEqual((await self.post('notes', body, 'technician')).json(), note.json())
        self.assertEqual((await self.post('notes', dict(body, text='Changed'), 'technician')).status_code, 409)
        self.assertEqual((await self.post('notes', body, 'supervisor')).status_code, 409)
        self.assertEqual((await self.post('notes', self.note(text='   '), 'technician')).status_code, 422)
        self.assertEqual((await self.post('notes', self.note(package_id=self.parent), 'technician')).status_code, 422)
        self.assertEqual((await self.post('notes', self.note(package_id=self.other_leaf), 'technician')).status_code, 422)
        other = await self.post('notes', self.note(), 'supervisor')
        self.assertEqual(other.status_code, 200, other.text)
        tech_view = (await self.view('technician')).json()
        self.assertEqual([r['id'] for r in tech_view['notes']], [note.json()['id']])
        self.assertEqual(tech_view['employees'], [dict(account='technician', role='technician')])
        self.assertEqual(tech_view['rates'], [])
        supervisor_view = (await self.view('supervisor')).json()
        self.assertEqual(len(supervisor_view['notes']), 2)
        self.assertEqual(supervisor_view['rates'], [])
        self.assertEqual({r['id'] for r in supervisor_view['packages']}, {self.leaf, self.second_leaf})
        self.assertNotIn('contractor', [r['account'] for r in supervisor_view['employees']])
        for actor in ('technician', 'supervisor', 'siteengineer', 'pm', 'contractor'):
            self.assertEqual((await self.post('rates', self.rate(), actor)).status_code, 403)
        self.assertEqual((await self.post('attendance', self.entry(), 'technician')).status_code, 403)
        for resource, payload in (('rates', self.rate()), ('attendance', self.entry()), ('notes', self.note())):
            self.assertEqual((await self.post(resource, payload, 'contractor')).status_code, 403)
            response = await self.api.post('/v1/operations/' + resource, json=payload)
            self.assertEqual(response.status_code, 401)
        self.assertEqual((await self.view('contractor')).status_code, 403)
        self.assertEqual((await self.view('supervisor', project='Other', building='Annex')).status_code, 422)

    async def test_personal_attendance_visibility_and_rate_catalog_scope(self):
        await self.post('rates', self.rate())
        await self.post('rates', self.rate(account='supervisor'))
        first = await self.post('attendance', self.entry(), 'supervisor')
        second = await self.post('attendance', self.entry(account='supervisor'), 'siteengineer')
        self.assertEqual((first.status_code, second.status_code), (200, 200))
        tech_view = (await self.view('technician')).json()
        self.assertEqual([r['account'] for r in tech_view['attendance']], ['technician'])
        self.assertEqual(len((await self.view('pm')).json()['attendance']), 2)
        office_view = (await self.view()).json()
        self.assertEqual({r['account'] for r in office_view['rates']}, {'technician', 'supervisor'})
        with transaction() as db:
            db.execute('DELETE FROM assignments WHERE account=? AND project=?', ('technician', PROJECT))
        self.assertEqual([r['account'] for r in (await self.view()).json()['rates']], ['supervisor'])
        self.assertEqual(len((await self.view()).json()['attendance']), 2)

    async def test_posting_failure_rolls_back_and_lost_ack_survives_employee_revocation(self):
        import sqlite3
        await self.post('rates', self.rate())
        body = self.entry()
        # An unavailable posting sink must never leave an unvalued attendance source behind.
        with transaction() as db:
            db.execute("CREATE TRIGGER fail_attendance_posting BEFORE INSERT ON attendance_postings "
                       "BEGIN SELECT RAISE(ABORT,'simulated posting failure'); END")
        with self.assertRaises(sqlite3.IntegrityError):
            await self.post('attendance', body, 'supervisor')
        with transaction() as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM attendance').fetchone()[0], 0)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM attendance_postings').fetchone()[0], 0)
            db.execute('DROP TRIGGER fail_attendance_posting')
        accepted = await self.post('attendance', body, 'supervisor')
        self.assertEqual(accepted.status_code, 200, accepted.text)
        with transaction() as db:
            db.execute('DELETE FROM assignments WHERE account=? AND project=?', ('technician', PROJECT))
        # The authorized recorder can recover a lost acknowledgment after the employee moves sites.
        replay = await self.post('attendance', body, 'supervisor')
        self.assertEqual(replay.json(), accepted.json())
        self.assertEqual((await self.post('attendance', self.entry(package_id=self.second_leaf), 'supervisor')).status_code, 422)
        with transaction() as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM attendance_postings').fetchone()[0], 1)
            db.execute('DELETE FROM assignments WHERE account=? AND project=?', ('supervisor', PROJECT))
        self.assertEqual((await self.post('attendance', body, 'supervisor')).status_code, 422)

"""Immutable field records and exact direct-labor valuation; no payroll settlement."""
import json
from datetime import date
from typing import Annotated
from uuid import UUID

from fastapi import Depends, HTTPException
from pydantic import BaseModel, ConfigDict, Field, field_validator

EMPLOYEES = ('technician', 'supervisor', 'siteengineer', 'pm')
READERS = (*EMPLOYEES, 'headoffice')
WRITERS = ('supervisor', 'siteengineer', 'pm', 'headoffice')
ID = Annotated[int, Field(strict=True, ge=1, le=9223372036854775807)]
SCHEMA = """
CREATE TABLE IF NOT EXISTS employee_rates(
 id INTEGER PRIMARY KEY, client_id TEXT NOT NULL UNIQUE, body TEXT NOT NULL,
 account TEXT NOT NULL REFERENCES accounts, effective_from TEXT NOT NULL,
 day_rate_paise INTEGER NOT NULL CHECK(day_rate_paise>0),
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
 UNIQUE(account,effective_from));
CREATE TABLE IF NOT EXISTS attendance(
 id INTEGER PRIMARY KEY, client_id TEXT NOT NULL UNIQUE, body TEXT NOT NULL,
 project TEXT NOT NULL, building TEXT NOT NULL, package_id INTEGER NOT NULL REFERENCES work_packages,
 work_area TEXT NOT NULL, work_date TEXT NOT NULL, account TEXT NOT NULL REFERENCES accounts,
 minutes INTEGER NOT NULL CHECK(minutes BETWEEN 1 AND 1440),
 rate_id INTEGER NOT NULL REFERENCES employee_rates, day_rate_paise INTEGER NOT NULL,
 amount_paise INTEGER NOT NULL, created_by TEXT NOT NULL REFERENCES accounts,
 created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
 UNIQUE(account,work_date,project,building,package_id,work_area));
CREATE TABLE IF NOT EXISTS attendance_postings(
 attendance_id INTEGER PRIMARY KEY REFERENCES attendance, project TEXT NOT NULL, building TEXT NOT NULL,
 package_id INTEGER NOT NULL REFERENCES work_packages, work_date TEXT NOT NULL,
 head TEXT NOT NULL CHECK(head='Direct labor'), amount_paise INTEGER NOT NULL CHECK(amount_paise>0));
CREATE TABLE IF NOT EXISTS daily_notes(
 id INTEGER PRIMARY KEY, client_id TEXT NOT NULL UNIQUE, body TEXT NOT NULL,
 project TEXT NOT NULL, building TEXT NOT NULL, package_id INTEGER NOT NULL REFERENCES work_packages,
 work_area TEXT NOT NULL, work_date TEXT NOT NULL, text TEXT NOT NULL,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
"""


class Record(BaseModel):
    model_config = ConfigDict(extra='forbid')
    client_id: UUID


class Rate(Record):
    account: str = Field(min_length=1, max_length=120)
    effective_from: date
    day_rate_paise: int = Field(strict=True, ge=1, le=100000000)

    @field_validator('account')
    @classmethod
    def account_text(cls, value):
        value = value.strip().lower()
        if not value:
            raise ValueError('Select an employee')
        return value


class LocatedRecord(Record):
    project: str = Field(min_length=1, max_length=120)
    building: str = Field(min_length=1, max_length=120)
    package_id: ID
    work_area: str = Field(default='', max_length=240)
    work_date: date

    @field_validator('work_area')
    @classmethod
    def area_text(cls, value):
        value = value.strip()
        if any(ord(c) < 32 or ord(c) == 127 for c in value):
            raise ValueError('Use work area text without control characters')
        return value


class Attendance(LocatedRecord):
    account: str = Field(min_length=1, max_length=120)
    minutes: int = Field(strict=True, ge=1, le=1440)

    _account_text = field_validator('account')(Rate.account_text.__func__)


class Note(LocatedRecord):
    text: str = Field(min_length=1, max_length=2000)

    @field_validator('text')
    @classmethod
    def nonempty(cls, value):
        value = value.strip()
        if not value:
            raise ValueError('Enter a daily note')
        return value


def output(row):
    result = dict(row)
    result.pop('body', None)
    # SQLite CURRENT_TIMESTAMP is UTC; make the API timezone explicit.
    result['created_at'] = result['created_at'].replace(' ', 'T') + 'Z'
    return result


def retry(db, table, data, actor):
    previous = db.execute(f'SELECT * FROM {table} WHERE client_id=?', (str(data.client_id),)).fetchone()
    if previous:
        if previous['created_by'] != actor['id'] or json.loads(previous['body']) != data.model_dump(mode='json'):
            raise HTTPException(409, 'Submission key already used for a different record')
        return output(previous)


def employee(db, account, project=None):
    row = db.execute('SELECT id,role FROM accounts WHERE id=?', (account,)).fetchone()
    if not row or row['role'] not in EMPLOYEES:
        raise HTTPException(422, 'Select an employee account')
    if project is not None and not db.execute(
            'SELECT 1 FROM assignments WHERE account=? AND project=?', (account, project)).fetchone():
        raise HTTPException(422, 'Employee is no longer assigned to this project')


def install(app, transaction, current_actor, require_location, get_project_settings):
    def allowed(actor, roles):
        if actor['role'] not in roles:
            raise HTTPException(403, 'This operation is unavailable for your role')

    def located(db, data, actor):
        require_location(db, actor, data.project, data.building)
        settings = get_project_settings(db, data.project)
        if not db.execute('SELECT 1 FROM work_packages WHERE id=? AND project=? AND level=?',
                          (data.package_id, data.project, settings['breakdown_depth'])).fetchone():
            raise HTTPException(422, 'Select a leaf work item in this project')

    @app.get('/v1/operations')
    def records(project: str, building: str, actor=Depends(current_actor)):
        allowed(actor, READERS)
        with transaction() as db:
            require_location(db, actor, project, building)
            own = actor['role'] == 'technician'
            employees = [dict(r) for r in db.execute(
                "SELECT a.id AS account,a.role FROM accounts a JOIN assignments x ON x.account=a.id "
                "WHERE x.project=? AND a.role IN ('technician','supervisor','siteengineer','pm') "
                "AND (?=0 OR a.id=?) ORDER BY a.id", (project, own, actor['id']))]
            settings = get_project_settings(db, project)
            packages = [dict(r) for r in db.execute(
                'SELECT id,name FROM work_packages WHERE project=? AND level=? ORDER BY id',
                (project, settings['breakdown_depth']))]
            rates = []
            if actor['role'] == 'headoffice':
                rates = [output(r) for r in db.execute(
                    'SELECT r.* FROM employee_rates r JOIN assignments x ON x.account=r.account '
                    'WHERE x.project=? ORDER BY r.account,r.effective_from DESC', (project,))]
            attendance = [output(r) for r in db.execute(
                'SELECT * FROM attendance WHERE project=? AND building=? AND (?=0 OR account=?) ORDER BY id DESC',
                (project, building, own, actor['id']))]
            notes = [output(r) for r in db.execute(
                'SELECT * FROM daily_notes WHERE project=? AND building=? AND (?=0 OR created_by=?) ORDER BY id DESC',
                (project, building, own, actor['id']))]
            return dict(employees=employees, packages=packages, rates=rates, attendance=attendance, notes=notes)

    @app.post('/v1/operations/rates')
    def set_rate(data: Rate, actor=Depends(current_actor)):
        allowed(actor, ('headoffice',))
        with transaction() as db:
            employee(db, data.account)
            previous = retry(db, 'employee_rates', data, actor)
            if previous:
                return previous
            if db.execute('SELECT 1 FROM employee_rates WHERE account=? AND effective_from=?',
                          (data.account, str(data.effective_from))).fetchone():
                raise HTTPException(409, 'An immutable rate already exists for this employee and effective date')
            cursor = db.execute(
                'INSERT INTO employee_rates(client_id,body,account,effective_from,day_rate_paise,created_by) '
                'VALUES(?,?,?,?,?,?)', (str(data.client_id), data.model_dump_json(), data.account,
                                       str(data.effective_from), data.day_rate_paise, actor['id']))
            return output(db.execute('SELECT * FROM employee_rates WHERE id=?', (cursor.lastrowid,)).fetchone())

    @app.post('/v1/operations/attendance')
    def record_attendance(data: Attendance, actor=Depends(current_actor)):
        allowed(actor, WRITERS)
        with transaction() as db:
            located(db, data, actor)
            previous = retry(db, 'attendance', data, actor)
            if previous:
                return previous
            employee(db, data.account, data.project)
            duplicate = db.execute('SELECT 1 FROM attendance WHERE account=? AND work_date=? AND project=? '
                                   'AND building=? AND package_id=? AND work_area=?',
                                   (data.account, str(data.work_date), data.project, data.building,
                                    data.package_id, data.work_area)).fetchone()
            if duplicate:
                raise HTTPException(409, 'Attendance already exists for this employee, date and work allocation')
            total = db.execute('SELECT COALESCE(SUM(minutes),0) FROM attendance WHERE account=? AND work_date=?',
                               (data.account, str(data.work_date))).fetchone()[0]
            if total + data.minutes > 1440:
                raise HTTPException(422, 'Combined attendance cannot exceed 24 hours for one employee and date')
            rate = db.execute('SELECT * FROM employee_rates WHERE account=? AND effective_from<=? '
                              'ORDER BY effective_from DESC LIMIT 1', (data.account, str(data.work_date))).fetchone()
            if not rate:
                raise HTTPException(422, 'Head Office must configure a rate effective on the work date')
            product = rate['day_rate_paise'] * data.minutes
            if product % 480:
                raise HTTPException(422, 'Attendance value must be exact whole paise; rounding policy is not configured')
            amount = product // 480
            cursor = db.execute(
                'INSERT INTO attendance(client_id,body,project,building,package_id,work_area,work_date,account,'
                'minutes,rate_id,day_rate_paise,amount_paise,created_by) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)',
                (str(data.client_id), data.model_dump_json(), data.project, data.building, data.package_id,
                 data.work_area, str(data.work_date), data.account, data.minutes, rate['id'], rate['day_rate_paise'],
                 amount, actor['id']))
            db.execute("INSERT INTO attendance_postings VALUES(?,?,?,?,?,'Direct labor',?)",
                       (cursor.lastrowid, data.project, data.building, data.package_id, str(data.work_date), amount))
            return output(db.execute('SELECT * FROM attendance WHERE id=?', (cursor.lastrowid,)).fetchone())

    @app.post('/v1/operations/notes')
    def record_note(data: Note, actor=Depends(current_actor)):
        allowed(actor, READERS)
        with transaction() as db:
            located(db, data, actor)
            previous = retry(db, 'daily_notes', data, actor)
            if previous:
                return previous
            cursor = db.execute(
                'INSERT INTO daily_notes(client_id,body,project,building,package_id,work_area,work_date,text,created_by) '
                'VALUES(?,?,?,?,?,?,?,?,?)', (str(data.client_id), data.model_dump_json(), data.project, data.building,
                                            data.package_id, data.work_area, str(data.work_date), data.text, actor['id']))
            return output(db.execute('SELECT * FROM daily_notes WHERE id=?', (cursor.lastrowid,)).fetchone())

"""Immutable tool custody and explicit hire charges; only paid claims post costs."""
import json
from datetime import date, datetime, timezone
from typing import Annotated, Literal
from uuid import UUID

from fastapi import Depends, HTTPException
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

READERS = ('technician', 'supervisor', 'siteengineer', 'pm', 'headoffice')
WRITERS = ('supervisor', 'siteengineer', 'pm', 'headoffice')
CLAIMANTS = ('technician', 'supervisor')
ID = Annotated[int, Field(strict=True, ge=1, le=9223372036854775807)]
SCHEMA = """
CREATE TABLE IF NOT EXISTS tool_commands(
 client_id TEXT PRIMARY KEY, operation TEXT NOT NULL, actor TEXT NOT NULL REFERENCES accounts,
 body TEXT NOT NULL, response TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS tools(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, code TEXT NOT NULL, code_key TEXT NOT NULL,
 name TEXT NOT NULL, ownership TEXT NOT NULL CHECK(ownership IN ('Owned','Rented')),
 vendor TEXT NOT NULL, rate_basis TEXT NOT NULL, rate_paise INTEGER NOT NULL CHECK(rate_paise>=0),
 condition TEXT NOT NULL, created_by TEXT NOT NULL REFERENCES accounts,
 created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP, UNIQUE(project,code_key));
CREATE TABLE IF NOT EXISTS tool_issues(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 tool_id INTEGER NOT NULL REFERENCES tools, holder TEXT NOT NULL REFERENCES accounts,
 issued_on TEXT NOT NULL, condition TEXT NOT NULL, created_by TEXT NOT NULL REFERENCES accounts,
 created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS tool_active_issues(
 tool_id INTEGER PRIMARY KEY REFERENCES tools, issue_id INTEGER NOT NULL UNIQUE REFERENCES tool_issues);
CREATE TABLE IF NOT EXISTS tool_returns(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 issue_id INTEGER NOT NULL UNIQUE REFERENCES tool_issues, returned_on TEXT NOT NULL,
 condition TEXT NOT NULL, note TEXT NOT NULL, created_by TEXT NOT NULL REFERENCES accounts,
 created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS tool_charges(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 issue_id INTEGER NOT NULL REFERENCES tool_issues, tool_id INTEGER NOT NULL REFERENCES tools,
 tool_code TEXT NOT NULL, vendor TEXT NOT NULL, rate_basis TEXT NOT NULL, rate_paise INTEGER NOT NULL,
 period_start TEXT NOT NULL, period_end TEXT NOT NULL, amount_paise INTEGER NOT NULL CHECK(amount_paise>0),
 basis_note TEXT NOT NULL, claim_id INTEGER UNIQUE REFERENCES claims,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
"""


class Command(BaseModel):
    model_config = ConfigDict(extra='forbid')
    client_id: UUID
    project: str = Field(min_length=1, max_length=120)
    building: str = Field(min_length=1, max_length=120)

    @field_validator('*', mode='after')
    @classmethod
    def clean(cls, value, info):
        if isinstance(value, str):
            value = value.strip()
            if any(ord(c) < 32 or ord(c) == 127 for c in value):
                raise ValueError('Use text without control characters')
            if not value and info.field_name not in ('vendor', 'note'):
                raise ValueError('Enter a nonempty value')
        return value


class Catalog(Command):
    code: str = Field(min_length=1, max_length=120)
    name: str = Field(min_length=1, max_length=240)
    ownership: Literal['Owned', 'Rented']
    vendor: str = Field(default='', max_length=240)
    rate_basis: Literal['Daily', 'Monthly', 'None']
    rate_paise: int = Field(strict=True, ge=0, le=100000000)
    condition: str = Field(min_length=1, max_length=240)

    @model_validator(mode='after')
    def terms(self):
        if self.ownership == 'Owned' and (self.rate_basis != 'None' or self.rate_paise != 0):
            raise ValueError('Owned tools have no rental rate')
        if self.ownership == 'Rented' and (not self.vendor or self.rate_basis == 'None' or self.rate_paise <= 0):
            raise ValueError('Rented tools require vendor, Daily/Monthly basis and positive reference rate')
        return self


class Issue(Command):
    tool_id: ID
    holder: str = Field(min_length=1, max_length=120)
    issued_on: date
    condition: str = Field(min_length=1, max_length=240)

    @field_validator('holder')
    @classmethod
    def account(cls, value):
        return value.lower()


class Return(Command):
    issue_id: ID
    returned_on: date
    condition: Literal['Good', 'Damaged', 'Lost']
    note: str = Field(default='', max_length=2000)


class Charge(Command):
    issue_id: ID
    period_start: date
    period_end: date
    amount_paise: int = Field(strict=True, ge=1, le=100000000)
    basis_note: str = Field(min_length=1, max_length=1000)

    @model_validator(mode='after')
    def dates(self):
        if self.period_end < self.period_start:
            raise ValueError('Hire period end must be on or after its start')
        return self


def output(row):
    result = dict(row)
    result.pop('code_key', None)
    result['created_at'] = result['created_at'].replace(' ', 'T') + 'Z'
    return result


def payload(data):
    return data.model_dump(mode='json', exclude={'client_id'})


def replay(db, operation, data, actor):
    row = db.execute('SELECT * FROM tool_commands WHERE client_id=?', (str(data.client_id),)).fetchone()
    if row:
        if (row['operation'], row['actor'], json.loads(row['body'])) != (operation, actor['id'], payload(data)):
            raise HTTPException(409, 'Submission key already used for a different tool record')
        return json.loads(row['response'])


def insert(db, table, values, actor):
    values = dict(values, created_by=actor['id'])
    cursor = db.execute(f"INSERT INTO {table}({','.join(values)}) VALUES({','.join('?' for _ in values)})",
                        tuple(values.values()))
    return output(db.execute(f'SELECT * FROM {table} WHERE id=?', (cursor.lastrowid,)).fetchone())


def finish(db, operation, data, actor, result):
    db.execute('INSERT INTO tool_commands VALUES(?,?,?,?,?)',
               (str(data.client_id), operation, actor['id'], json.dumps(payload(data)), json.dumps(result)))
    return result


def validate_hire_claim(db, data, actor, claim_id=None):
    """Validate immutable link facts before claim creation or correction, within its transaction."""
    existing = None if claim_id is None else db.execute(
        'SELECT * FROM tool_charges WHERE claim_id=?', (claim_id,)).fetchone()
    if existing and data.hire_charge_id != existing['id']:
        raise HTTPException(422, 'Keep the original hire charge link when correcting this claim')
    if data.hire_charge_id is None:
        return None
    row = db.execute('SELECT * FROM tool_charges WHERE id=?', (data.hire_charge_id,)).fetchone()
    if not row or row['created_by'] != actor['id']:
        raise HTTPException(422, 'Select your own hire charge draft')
    if row['claim_id'] is not None and row['claim_id'] != claim_id:
        raise HTTPException(409, 'This hire period already has a claim, including terminal claims')
    if claim_id is not None and row['claim_id'] != claim_id:
        raise HTTPException(422, 'An existing expense cannot acquire a different hire charge')
    expected = ('Tool rental', row['project'], row['building'], row['period_start'], row['period_end'],
                row['tool_code'], row['vendor'], row['amount_paise'])
    actual = (data.category, data.project, data.building, str(data.period_start), str(data.period_end),
              data.tool_reference, data.vendor, data.days * data.rate_paise)
    if actual != expected:
        raise HTTPException(422, 'Keep the hire draft category, location, period, tool, vendor and exact amount')
    return row


def install(app, transaction, current_actor, require_location):
    def allowed(actor, roles):
        if actor['role'] not in roles:
            raise HTTPException(403, 'This tool operation is unavailable for your role')

    def target(db, table, identifier, data):
        row = db.execute(f'SELECT * FROM {table} WHERE id=? AND project=? AND building=?',
                         (identifier, data.project, data.building)).fetchone()
        if not row:
            raise HTTPException(422, 'Select a tool issue at this project/building')
        return row

    def tool(db, identifier, project):
        row = db.execute('SELECT * FROM tools WHERE id=? AND project=?', (identifier, project)).fetchone()
        if not row:
            raise HTTPException(422, 'Select a tool in this project')
        return row

    @app.get('/v1/tools')
    def records(project: str, building: str, actor=Depends(current_actor)):
        allowed(actor, READERS)
        with transaction() as db:
            require_location(db, actor, project, building)
            own = actor['role'] == 'technician'
            tools = [output(r) for r in db.execute('SELECT * FROM tools WHERE project=? ORDER BY code', (project,))]
            employees = [dict(r) for r in db.execute(
                "SELECT a.id AS account,a.role FROM accounts a JOIN assignments x ON x.account=a.id "
                "WHERE x.project=? AND a.role IN ('technician','supervisor','siteengineer','pm') "
                "AND (?=0 OR a.id=?) ORDER BY a.id", (project, own, actor['id']))]
            issues = [output(r) for r in db.execute(
                'SELECT * FROM tool_issues WHERE project=? AND building=? AND (?=0 OR holder=?) ORDER BY id DESC',
                (project, building, own, actor['id']))]
            returns = [output(r) for r in db.execute(
                'SELECT r.* FROM tool_returns r JOIN tool_issues i ON i.id=r.issue_id '
                'WHERE r.project=? AND r.building=? AND (?=0 OR i.holder=?) ORDER BY r.id DESC',
                (project, building, own, actor['id']))]
            charges = [output(r) for r in db.execute(
                'SELECT c.* FROM tool_charges c JOIN tool_issues i ON i.id=c.issue_id '
                'WHERE c.project=? AND c.building=? AND (?=0 OR (i.holder=? AND c.created_by=?)) ORDER BY c.id DESC',
                (project, building, own, actor['id'], actor['id']))]
            return dict(tools=tools, employees=employees, issues=issues, returns=returns, charges=charges)

    @app.post('/v1/tools/catalog')
    def catalog(data: Catalog, actor=Depends(current_actor)):
        allowed(actor, ('headoffice',))
        with transaction() as db:
            require_location(db, actor, data.project, data.building)
            previous = replay(db, 'catalog', data, actor)
            if previous:
                return previous
            if db.execute('SELECT 1 FROM tools WHERE project=? AND code_key=?',
                          (data.project, data.code.casefold())).fetchone():
                raise HTTPException(409, 'This project already has a tool with that code')
            values = payload(data)
            values.pop('building')
            result = insert(db, 'tools', dict(values, code_key=data.code.casefold()), actor)
            return finish(db, 'catalog', data, actor, result)

    @app.post('/v1/tools/issues')
    def issue(data: Issue, actor=Depends(current_actor)):
        allowed(actor, WRITERS)
        with transaction() as db:
            require_location(db, actor, data.project, data.building)
            previous = replay(db, 'issue', data, actor)
            if previous:
                return previous
            tool(db, data.tool_id, data.project)
            employee = db.execute("SELECT 1 FROM accounts a JOIN assignments x ON x.account=a.id "
                                  "WHERE a.id=? AND x.project=? AND a.role IN "
                                  "('technician','supervisor','siteengineer','pm')", (data.holder, data.project)).fetchone()
            if not employee:
                raise HTTPException(422, 'Select a currently assigned employee holder')
            if db.execute('SELECT 1 FROM tool_active_issues WHERE tool_id=?', (data.tool_id,)).fetchone():
                raise HTTPException(409, 'This tool already has an active holder')
            if db.execute('SELECT 1 FROM tool_returns r JOIN tool_issues i ON i.id=r.issue_id '
                          'WHERE i.tool_id=? AND r.returned_on>?', (data.tool_id, str(data.issued_on))).fetchone():
                raise HTTPException(422, 'Issue date cannot precede the previous return')
            if data.issued_on > datetime.now(timezone.utc).date():
                raise HTTPException(422, 'Issue date cannot be in the future')
            result = insert(db, 'tool_issues', payload(data), actor)
            db.execute('INSERT INTO tool_active_issues VALUES(?,?)', (data.tool_id, result['id']))
            return finish(db, 'issue', data, actor, result)

    @app.post('/v1/tools/returns')
    def returned(data: Return, actor=Depends(current_actor)):
        allowed(actor, WRITERS)
        with transaction() as db:
            require_location(db, actor, data.project, data.building)
            previous = replay(db, 'return', data, actor)
            if previous:
                return previous
            source = target(db, 'tool_issues', data.issue_id, data)
            item = tool(db, source['tool_id'], data.project)
            if not db.execute('SELECT 1 FROM tool_active_issues WHERE issue_id=?', (data.issue_id,)).fetchone():
                raise HTTPException(409, 'This issue is already returned')
            if str(data.returned_on) < source['issued_on'] or data.returned_on > datetime.now(timezone.utc).date():
                raise HTTPException(422, 'Return date must be between the issue date and today')
            if db.execute('SELECT 1 FROM tool_charges WHERE issue_id=? AND period_end>?',
                          (data.issue_id, str(data.returned_on))).fetchone():
                raise HTTPException(422, 'Return cannot precede a recorded hire charge period')
            if item['ownership'] == 'Owned' and not data.note and data.condition != 'Good':
                raise HTTPException(422, 'Record a note for owned-tool damage or loss')
            result = insert(db, 'tool_returns', payload(data), actor)
            db.execute('DELETE FROM tool_active_issues WHERE issue_id=?', (data.issue_id,))
            return finish(db, 'return', data, actor, result)

    @app.post('/v1/tools/charges')
    def charge(data: Charge, actor=Depends(current_actor)):
        allowed(actor, CLAIMANTS)
        with transaction() as db:
            require_location(db, actor, data.project, data.building)
            previous = replay(db, 'charge', data, actor)
            if previous:
                return previous
            source = target(db, 'tool_issues', data.issue_id, data)
            if actor['role'] == 'technician' and source['holder'] != actor['id']:
                raise HTTPException(403, 'Technicians can draft hire charges only for their own tools')
            item = tool(db, source['tool_id'], data.project)
            if item['ownership'] != 'Rented':
                raise HTTPException(422, 'Owned tools cannot accrue rental charges')
            returned = db.execute('SELECT returned_on FROM tool_returns WHERE issue_id=?', (data.issue_id,)).fetchone()
            end = returned['returned_on'] if returned else str(datetime.now(timezone.utc).date())
            if str(data.period_start) < source['issued_on'] or str(data.period_end) > end:
                raise HTTPException(422, 'Charge period must fall within the elapsed issue/return dates')
            if db.execute('SELECT 1 FROM tool_charges WHERE tool_id=? AND period_start<=? AND period_end>=?',
                          (source['tool_id'], str(data.period_end), str(data.period_start))).fetchone():
                raise HTTPException(409, 'This tool already has a charge draft covering part of that period')
            result = insert(db, 'tool_charges', dict(payload(data), tool_id=item['id'], tool_code=item['code'],
                            vendor=item['vendor'], rate_basis=item['rate_basis'], rate_paise=item['rate_paise']), actor)
            return finish(db, 'charge', data, actor, result)

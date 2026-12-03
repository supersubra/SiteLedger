"""Immutable customer quantities and independent PM certification.

Values are pretax snapshots, never actual costs or issued bills. Quantity ceilings
are project-wide, while cumulative measurements belong to one building/tranche.
"""
import json
from datetime import date, datetime, timezone
from typing import Literal, Optional
from uuid import UUID

from fastapi import Depends, HTTPException
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from backend.commercial import ID, MAX_VALUE, entitlement_lines, line_key, line_snapshot

SCHEMA = """
CREATE TABLE IF NOT EXISTS customer_measurement_commands(
 client_id TEXT PRIMARY KEY, operation TEXT NOT NULL, actor TEXT NOT NULL REFERENCES accounts,
 body TEXT NOT NULL, response TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS customer_field_measurements(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 line_key TEXT NOT NULL, body TEXT NOT NULL,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE INDEX IF NOT EXISTS customer_field_scope ON customer_field_measurements(project,building,line_key);
CREATE TABLE IF NOT EXISTS customer_field_checks(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 field_measurement_id INTEGER NOT NULL UNIQUE REFERENCES customer_field_measurements,
 action TEXT NOT NULL CHECK(action IN ('Submit','Reject')), reason TEXT NOT NULL,
 measurement_id INTEGER UNIQUE REFERENCES customer_measurements,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS customer_measurements(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 line_key TEXT NOT NULL, body TEXT NOT NULL,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE INDEX IF NOT EXISTS customer_measurement_scope ON customer_measurements(project,building,line_key);
CREATE TABLE IF NOT EXISTS customer_measurement_decisions(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 measurement_id INTEGER NOT NULL UNIQUE REFERENCES customer_measurements,
 action TEXT NOT NULL CHECK(action IN ('Certify','Reject')), reason TEXT NOT NULL,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS customer_certifications(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 line_key TEXT NOT NULL, measurement_id INTEGER NOT NULL UNIQUE REFERENCES customer_measurements,
 decision_id INTEGER NOT NULL UNIQUE REFERENCES customer_measurement_decisions,
 quantity_milli INTEGER NOT NULL CHECK(quantity_milli>0), body TEXT NOT NULL,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE INDEX IF NOT EXISTS customer_certification_scope ON customer_certifications(project,line_key,building);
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
            if not value and info.field_name not in ('reason', 'note'):
                raise ValueError('Enter a nonempty value')
        if isinstance(value, date) and value > datetime.now(timezone.utc).date():
            raise ValueError('Measurement date cannot be in the future')
        return value


class Measurement(Command):
    package_id: ID
    cost_head: Literal['Material', 'Direct labor', 'Subcontract labor']
    unit: str = Field(min_length=1, max_length=30)
    source_variation_id: Optional[ID] = None
    source_quotation_id: ID
    cumulative_quantity_milli: int = Field(strict=True, gt=0, le=MAX_VALUE)
    measured_on: date
    work_reference: str = Field(min_length=1, max_length=240)
    note: str = Field(default='', max_length=2000)


class Decision(Command):
    measurement_id: ID
    action: Literal['Certify', 'Reject']
    reason: str = Field(default='', max_length=2000)

    @model_validator(mode='after')
    def reject_reason(self):
        if self.action == 'Reject' and not self.reason:
            raise ValueError('Give a reason for rejection')
        return self


class FieldCheck(Command):
    field_measurement_id: ID
    action: Literal['Submit', 'Reject']
    reason: str = Field(default='', max_length=2000)

    @model_validator(mode='after')
    def reject_reason(self):
        if self.action == 'Reject' and not self.reason:
            raise ValueError('Give a reason for rejection')
        return self


# Positive list: new commercial fields remain private by default, including nested
# journal acknowledgments. Only approved quantity and source/audit facts may pass.
FIELD_KEYS = frozenset('id project building package_id description name cost_head unit source_variation_id source_quotation_id quantity_milli cumulative_quantity_milli entitlement_quantity_milli certified_quantity_milli location_certified_quantity_milli measured_on work_reference note created_by created_at status measurement_id decision_id field_measurement_id field_created_by action reason entitlements packages measurements decisions certifications field_measurements field_checks'.split())


def quantity_view(value):
    if isinstance(value, dict):
        return {key: quantity_view(item) for key, item in value.items() if key in FIELD_KEYS}
    if isinstance(value, list):
        return [quantity_view(item) for item in value]
    return value


def token(line):
    return json.dumps(line_key(line), separators=(',', ':'))


def payload(data):
    return data.model_dump(mode='json', exclude={'client_id'})


def output(row):
    result = dict(row)
    body = json.loads(result.pop('body', '{}'))
    result.pop('line_key', None)
    result.update(body)
    result['created_at'] = result['created_at'].replace(' ', 'T') + 'Z'
    return result


def insert(db, table, values, actor):
    values = dict(values, created_by=actor['id'])
    cursor = db.execute(f"INSERT INTO {table}({','.join(values)}) VALUES({','.join('?' for _ in values)})",
                        tuple(values.values()))
    return output(db.execute(f'SELECT * FROM {table} WHERE id=?', (cursor.lastrowid,)).fetchone())


def active_entitlements(db, project):
    row = db.execute("SELECT id,body FROM quotations WHERE project=? AND status='Approved'", (project,)).fetchone()
    if not row:
        return None, []
    changes = [dict(json.loads(r['body']), id=r['id'], status='Approved') for r in db.execute(
        "SELECT id,body FROM variations WHERE project=? AND status='Approved' ORDER BY id", (project,))]
    return row['id'], [line_snapshot(line) for line in entitlement_lines(json.loads(row['body']), changes)]


def certified(db, project, building, key):
    total = db.execute('SELECT COALESCE(SUM(quantity_milli),0) FROM customer_certifications '
                       'WHERE project=? AND line_key=?', (project, key)).fetchone()[0]
    rows = [output(r) for r in db.execute('SELECT * FROM customer_certifications '
                                        'WHERE project=? AND building=? AND line_key=? ORDER BY id',
                                        (project, building, key))]
    last = max(rows, key=lambda row: row['cumulative_quantity_milli']) if rows else None
    return total, last


def install(app, transaction, current_actor, require_location, get_project_settings):
    def scope(db, actor, project, building, roles=('headoffice', 'pm')):
        if actor['role'] not in roles:
            raise HTTPException(403, 'Customer commercial records require Head Office or an assigned PM')
        require_location(db, actor, project, building)

    def replay(db, operation, data, actor):
        row = db.execute('SELECT * FROM customer_measurement_commands WHERE client_id=?', (str(data.client_id),)).fetchone()
        if row:
            if (row['operation'], row['actor'], json.loads(row['body'])) != (operation, actor['id'], payload(data)):
                raise HTTPException(409, 'Submission key already used for another customer record')
            return json.loads(row['response'])

    def finish(db, operation, data, actor, result):
        db.execute('INSERT INTO customer_measurement_commands VALUES(?,?,?,?,?)',
                   (str(data.client_id), operation, actor['id'], json.dumps(payload(data)), json.dumps(result)))
        return result

    def terms(db, data):
        quote_id, lines = active_entitlements(db, data.project)
        if quote_id != data.source_quotation_id:
            raise HTTPException(409, 'Approved quotation changed; refresh and record against current entitlement')
        line = next((line for line in lines if line_key(line) == line_key(payload(data))), None)
        if not line:
            raise HTTPException(422, 'Select an exact approved customer entitlement line')
        depth = get_project_settings(db, data.project)['breakdown_depth']
        if not db.execute('SELECT 1 FROM work_packages WHERE id=? AND project=? AND level=?',
                          (data.package_id, data.project, depth)).fetchone():
            raise HTTPException(422, 'Select an exact leaf work item in this project')
        return line

    def validate_quantity(db, data, line, exclude_field_id=None):
        key = token(line)
        total, last = certified(db, data.project, data.building, key)
        delta = data.cumulative_quantity_milli - (last['cumulative_quantity_milli'] if last else 0)
        if delta <= 0 or total + delta > line['quantity_milli']:
            raise HTTPException(422, 'Cumulative quantity must increase certified work and stay within project entitlement across buildings')
        if last and str(data.measured_on) < last['measured_on']:
            raise HTTPException(422, 'Measurement date cannot precede the previous certified measurement')
        if db.execute('SELECT 1 FROM customer_measurements m LEFT JOIN customer_measurement_decisions d '
                      'ON d.measurement_id=m.id WHERE m.project=? AND m.building=? AND m.line_key=? AND d.id IS NULL',
                      (data.project, data.building, key)).fetchone():
            raise HTTPException(409, 'This building and customer line already have a pending measurement')
        if db.execute('SELECT 1 FROM customer_field_measurements m LEFT JOIN customer_field_checks c '
                      'ON c.field_measurement_id=m.id WHERE m.project=? AND m.building=? AND m.line_key=? '
                      'AND c.id IS NULL AND (? IS NULL OR m.id!=?)',
                      (data.project, data.building, key, exclude_field_id, exclude_field_id)).fetchone():
            raise HTTPException(409, 'This building and customer line already have a field measurement awaiting Engineer check')
        return delta

    def create_measurement(db, data, actor, field=None):
        line = terms(db, data)
        delta = validate_quantity(db, data, line, field['id'] if field else None)
        if delta * line['rate_paise'] % 1000:
            raise HTTPException(422, 'Measured value has fractional paise; rounding policy is not configured')
        snapshot = dict(line, **{k: v for k, v in payload(data).items() if k not in line})
        snapshot.update(quantity_milli=delta, amount_paise=delta * line['rate_paise'] // 1000,
                        entitlement_quantity_milli=line['quantity_milli'])
        if field:
            snapshot.update(field_measurement_id=field['id'], field_created_by=field['created_by'])
        result = insert(db, 'customer_measurements', dict(project=data.project, building=data.building,
                        line_key=token(line), body=json.dumps(snapshot)), actor)
        result['status'] = 'Pending'
        return result

    @app.post('/v1/customer-measurements/field-measurements')
    def capture(data: Measurement, actor=Depends(current_actor)):
        with transaction() as db:
            scope(db, actor, data.project, data.building, ('supervisor',))
            previous = replay(db, 'field-measurement', data, actor)
            if previous:
                return quantity_view(previous)
            line = terms(db, data)
            delta = validate_quantity(db, data, line)
            snapshot = dict(payload(data), description=line['description'], quantity_milli=delta,
                            entitlement_quantity_milli=line['quantity_milli'])
            result = insert(db, 'customer_field_measurements', dict(project=data.project, building=data.building,
                            line_key=token(line), body=json.dumps(snapshot)), actor)
            result['status'] = 'Awaiting engineer'
            return quantity_view(finish(db, 'field-measurement', data, actor, result))

    @app.post('/v1/customer-measurements/field-checks')
    def check_field(data: FieldCheck, actor=Depends(current_actor)):
        with transaction() as db:
            scope(db, actor, data.project, data.building, ('siteengineer',))
            previous = replay(db, 'field-check', data, actor)
            if previous:
                return quantity_view(previous)
            row = db.execute('SELECT * FROM customer_field_measurements WHERE id=? AND project=? AND building=?',
                             (data.field_measurement_id, data.project, data.building)).fetchone()
            if not row:
                raise HTTPException(422, 'Select a field measurement at this project/building')
            field = output(row)
            if field['created_by'] == actor['id']:
                raise HTTPException(403, 'An Engineer cannot check their own field measurement')
            if db.execute('SELECT 1 FROM customer_field_checks WHERE field_measurement_id=?', (data.field_measurement_id,)).fetchone():
                raise HTTPException(409, 'This field measurement already has a final Engineer check')
            measurement_id = None
            if data.action == 'Submit':
                source = json.loads(row['body'])
                # Reconstruct only the original quantity command, never accept changed
                # quantities or source identity during checking.
                command = Measurement(client_id=data.client_id, **{key: source[key] for key in Measurement.model_fields
                                                                  if key != 'client_id' and key in source})
                measurement_id = create_measurement(db, command, actor, field)['id']
            result = insert(db, 'customer_field_checks', dict(payload(data), measurement_id=measurement_id), actor)
            return quantity_view(finish(db, 'field-check', data, actor, result))

    @app.get('/v1/customer-measurements')
    def records(project: str, building: str, actor=Depends(current_actor)):
        with transaction() as db:
            scope(db, actor, project, building, ('headoffice', 'pm', 'supervisor', 'siteengineer'))
            quote_id, lines = active_entitlements(db, project)
            entitlements = []
            for line in lines:
                total, last = certified(db, project, building, token(line))
                entitlements.append(dict(line, source_quotation_id=quote_id,
                                         certified_quantity_milli=total,
                                         location_certified_quantity_milli=last['cumulative_quantity_milli'] if last else 0))
            result = dict(entitlements=entitlements)
            for name, table in (('measurements', 'customer_measurements'),
                                ('decisions', 'customer_measurement_decisions'),
                                ('certifications', 'customer_certifications'),
                                ('field_measurements', 'customer_field_measurements'),
                                ('field_checks', 'customer_field_checks')):
                result[name] = [output(r) for r in db.execute(
                    f'SELECT * FROM {table} WHERE project=? AND building=? ORDER BY id', (project, building))]
            decisions = {row['measurement_id']: row for row in result['decisions']}
            for measurement in result['measurements']:
                decision = decisions.get(measurement['id'])
                measurement['status'] = 'Pending' if decision is None else ('Certified' if decision['action'] == 'Certify' else 'Rejected')
            checks = {row['field_measurement_id']: row for row in result['field_checks']}
            for field in result['field_measurements']:
                check = checks.get(field['id'])
                field['status'] = 'Awaiting engineer' if check is None else ('Submitted' if check['action'] == 'Submit' else 'Rejected')
            result['packages'] = [dict(r) for r in db.execute(
                'SELECT id,name FROM work_packages WHERE project=? AND level=? ORDER BY id',
                (project, get_project_settings(db, project)['breakdown_depth']))]
            return quantity_view(result) if actor['role'] in ('supervisor', 'siteengineer') else result

    @app.post('/v1/customer-measurements/measurements')
    def measure(data: Measurement, actor=Depends(current_actor)):
        with transaction() as db:
            scope(db, actor, data.project, data.building)
            previous = replay(db, 'measurement', data, actor)
            if previous:
                return previous
            result = create_measurement(db, data, actor)
            return finish(db, 'measurement', data, actor, result)

    @app.post('/v1/customer-measurements/decisions')
    def decide(data: Decision, actor=Depends(current_actor)):
        with transaction() as db:
            scope(db, actor, data.project, data.building, ('pm',))
            previous = replay(db, 'decision', data, actor)
            if previous:
                return previous
            row = db.execute('SELECT * FROM customer_measurements WHERE id=? AND project=? AND building=?',
                             (data.measurement_id, data.project, data.building)).fetchone()
            if not row:
                raise HTTPException(422, 'Select a customer measurement at this project/building')
            measurement = output(row)
            if actor['id'] in (measurement['created_by'], measurement.get('field_created_by')):
                raise HTTPException(403, 'A PM cannot decide their own customer measurement')
            if db.execute('SELECT 1 FROM customer_measurement_decisions WHERE measurement_id=?', (data.measurement_id,)).fetchone():
                raise HTTPException(409, 'This customer measurement already has a final decision')
            if data.action == 'Certify':
                quote_id, lines = active_entitlements(db, data.project)
                line = next((line for line in lines if token(line) == row['line_key']), None)
                stale = quote_id != measurement['source_quotation_id'] or line is None
                if not stale:
                    stale = line['quantity_milli'] != measurement['entitlement_quantity_milli'] or any(
                        measurement.get(k) != v for k, v in line.items() if k not in ('quantity_milli', 'amount_paise'))
                if stale:
                    raise HTTPException(409, 'Approved entitlement changed; reject this measurement and record a current replacement')
                total, last = certified(db, data.project, data.building, row['line_key'])
                delta = measurement['cumulative_quantity_milli'] - (last['cumulative_quantity_milli'] if last else 0)
                if delta != measurement['quantity_milli'] or delta <= 0 or total + delta > line['quantity_milli']:
                    raise HTTPException(409, 'Measurement exceeds the remaining project entitlement')
            decision = insert(db, 'customer_measurement_decisions', payload(data), actor)
            if data.action == 'Certify':
                snapshot = json.loads(row['body'])
                certification = insert(db, 'customer_certifications', dict(
                    project=data.project, building=data.building, line_key=row['line_key'],
                    measurement_id=data.measurement_id, decision_id=decision['id'],
                    quantity_milli=measurement['quantity_milli'], body=json.dumps(snapshot)), actor)
                decision['certification'] = certification
            return finish(db, 'decision', data, actor, decision)

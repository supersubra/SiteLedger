"""Append-only commercial snapshots and online project-scoped approvals.

Amounts are exact integer paise. GST is stored as supplied metadata, not applied.
"""
import hashlib
import json
from typing import Annotated, Literal, Optional
from uuid import UUID

from fastapi import Depends, HTTPException, Path
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

ID = Annotated[int, Field(strict=True, gt=0, le=9223372036854775807)]
MAX_VALUE = 9_000_000_000_000_000
SCHEMA = """
CREATE TABLE IF NOT EXISTS quotations(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, revision INTEGER NOT NULL,
 client_id TEXT NOT NULL UNIQUE, digest TEXT NOT NULL, body TEXT NOT NULL,
 status TEXT NOT NULL CHECK(status IN ('Draft','Submitted','Approved','Superseded')),
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
 UNIQUE(project,revision));
CREATE UNIQUE INDEX IF NOT EXISTS one_approved_quotation ON quotations(project) WHERE status='Approved';
CREATE TABLE IF NOT EXISTS variations(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, client_id TEXT NOT NULL UNIQUE,
 digest TEXT NOT NULL, body TEXT NOT NULL,
 status TEXT NOT NULL CHECK(status IN ('PendingHO','Approved','Rejected')),
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS commercial_events(
 id INTEGER PRIMARY KEY, quotation_id INTEGER REFERENCES quotations, variation_id INTEGER REFERENCES variations,
 actor TEXT NOT NULL REFERENCES accounts, action TEXT NOT NULL, reason TEXT NOT NULL DEFAULT '',
 at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
 CHECK((quotation_id IS NULL) != (variation_id IS NULL)));
"""


def clean_text(value):
    value = value.strip()
    if not value or any(ord(c) < 32 or ord(c) == 127 for c in value):
        raise ValueError('Enter nonempty text without control characters')
    return value


class StrictModel(BaseModel):
    model_config = ConfigDict(extra='forbid')


class CommercialLine(StrictModel):
    package_id: ID
    description: str = Field(min_length=1, max_length=500)
    cost_head: Literal['Material', 'Direct labor', 'Subcontract labor']
    unit: str = Field(min_length=1, max_length=30)
    quantity_milli: int = Field(strict=True, gt=0, le=MAX_VALUE)
    rate_paise: int = Field(strict=True, ge=0, le=MAX_VALUE)
    gst_basis_points: int = Field(strict=True, ge=0, le=10000)
    source_variation_id: Optional[ID] = None

    @field_validator('description', 'unit')
    @classmethod
    def text(cls, value):
        return clean_text(value)

    @model_validator(mode='after')
    def exact_amount(self):
        product = self.quantity_milli * self.rate_paise
        if product % 1000:
            raise ValueError('Line value must be exact whole paise; rounding policy is not configured')
        if product // 1000 > MAX_VALUE:
            raise ValueError('Line amount is too large')
        return self


class CommercialDocument(StrictModel):
    client_id: UUID
    project: str = Field(min_length=1, max_length=120)
    description: str = Field(min_length=1, max_length=500)
    lines: list[CommercialLine] = Field(min_length=1, max_length=500)

    @field_validator('project', 'description')
    @classmethod
    def text(cls, value):
        return clean_text(value)

    @model_validator(mode='after')
    def distinct_lines(self):
        keys = [line_key(line.model_dump()) for line in self.lines]
        if len(keys) != len(set(keys)):
            raise ValueError('Use one line per leaf, head, unit and rate source')
        if sum(line.quantity_milli * line.rate_paise // 1000 for line in self.lines) > MAX_VALUE:
            raise ValueError('Document value is too large')
        return self


class Quotation(CommercialDocument):
    base_revision_id: Optional[ID] = None
    incorporated_variation_ids: list[ID] = Field(default_factory=list, max_length=500)

    @field_validator('incorporated_variation_ids')
    @classmethod
    def unique_ids(cls, value):
        if len(value) != len(set(value)):
            raise ValueError('A variation may be incorporated only once')
        return value


class Variation(CommercialDocument):
    @model_validator(mode='after')
    def no_source(self):
        if any(line.source_variation_id is not None for line in self.lines):
            raise ValueError('Variation lines cannot reference another variation')
        return self


class QuoteDecision(StrictModel):
    action: Literal['Submit', 'Approve']


class VariationDecision(StrictModel):
    action: Literal['Approve', 'Reject']
    reason: str = Field(default='', max_length=500)

    @model_validator(mode='after')
    def reject_reason(self):
        self.reason = self.reason.strip()
        if self.reason:
            clean_text(self.reason)
        if self.action == 'Reject' and not self.reason:
            raise ValueError('Explain why this variation is rejected')
        return self


def line_key(line):
    return tuple(line.get(k) for k in ('package_id', 'cost_head', 'unit', 'source_variation_id'))


def line_snapshot(line):
    return dict(line, amount_paise=line['quantity_milli'] * line['rate_paise'] // 1000)


def document(db, table, row):
    result = json.loads(row['body'])
    result.update({k: row[k] for k in ('id', 'status', 'created_by', 'created_at')})
    if table == 'quotations':
        result['revision'] = row['revision']
    result['lines'] = [line_snapshot(line) for line in result['lines']]
    column = 'quotation_id' if table == 'quotations' else 'variation_id'
    result['events'] = [dict(event) for event in db.execute(
        f'SELECT actor,action,reason,at FROM commercial_events WHERE {column}=? ORDER BY id', (row['id'],))]
    return result


def entitlement_lines(active, changes):
    included = set(active['incorporated_variation_ids']) if active else set()
    lines = list(active['lines']) if active else []
    for change in changes:
        if change['status'] == 'Approved' and change['id'] not in included:
            lines.extend(dict(line, source_variation_id=change['id']) for line in change['lines'])
    return lines


def project_values(db, project):
    def snapshot(row):
        if row is None:
            return None
        body = json.loads(row['body'])
        return dict(body, id=row['id'], status=row['status'],
                    lines=[line_snapshot(line) for line in body['lines']])

    original = snapshot(db.execute(
        "SELECT id,status,body FROM quotations WHERE project=? "
        "AND status IN ('Approved','Superseded') ORDER BY revision LIMIT 1", (project,)).fetchone())
    active = snapshot(db.execute(
        "SELECT id,status,body FROM quotations WHERE project=? AND status='Approved'", (project,)).fetchone())
    changes = (snapshot(row) for row in db.execute(
        "SELECT id,status,body FROM variations WHERE project=? AND status='Approved'", (project,)))
    return dict(original_paise=sum(line['amount_paise'] for line in original['lines']) if original else None,
                approved_paise=sum(line['amount_paise'] for line in active['lines']) if active else None,
                entitled_paise=sum(line['amount_paise'] for line in entitlement_lines(active, changes)) if active else None)


def install(app, transaction, current_actor, project_exists, get_project_settings):
    def scope(db, actor, project):
        if actor['role'] not in ('headoffice', 'pm'):
            raise HTTPException(403, 'Commercial records require Head Office or an assigned PM')
        if actor['role'] == 'pm' and not db.execute(
                'SELECT 1 FROM assignments WHERE account=? AND project=?', (actor['id'], project)).fetchone():
            raise HTTPException(403, 'This project is no longer assigned')
        project_exists(db, project)

    def role(actor, expected):
        if actor['role'] != expected:
            raise HTTPException(403, f'This action requires {expected}')

    def validate_leaves(db, data):
        depth = get_project_settings(db, data.project)['breakdown_depth']
        for line in data.lines:
            leaf = db.execute('SELECT project,level FROM work_packages WHERE id=?', (line.package_id,)).fetchone()
            if not leaf or leaf['project'] != data.project or leaf['level'] != depth:
                raise HTTPException(422, 'Every line must use a leaf at the configured depth in this project')

    def event(db, table, number, actor, action, reason=''):
        column = 'quotation_id' if table == 'quotations' else 'variation_id'
        db.execute(f'INSERT INTO commercial_events({column},actor,action,reason) VALUES(?,?,?,?)',
                   (number, actor['id'], action, reason))

    def retry(db, table, data, actor):
        body = data.model_dump(mode='json')
        serialized = json.dumps(body, sort_keys=True, separators=(',', ':'))
        digest = hashlib.sha256(serialized.encode()).hexdigest()
        previous = db.execute(f'SELECT * FROM {table} WHERE client_id=?', (str(data.client_id),)).fetchone()
        if previous:
            if previous['digest'] != digest or previous['created_by'] != actor['id']:
                raise HTTPException(409, 'This submission identifier already belongs to different content or an account')
            return document(db, table, previous), serialized, digest
        return None, serialized, digest

    def latest(db, project):
        return db.execute("SELECT * FROM quotations WHERE project=? AND status='Approved'", (project,)).fetchone()

    def validate_revision(db, body):
        approved = latest(db, body['project'])
        if body['base_revision_id'] != (approved['id'] if approved else None):
            raise HTTPException(409, 'The active quotation changed; prepare a revision from the current approval')
        requested = set(body['incorporated_variation_ids'])
        if not approved:
            if requested or any(line['source_variation_id'] is not None for line in body['lines']):
                raise HTTPException(422, 'The original quotation cannot incorporate variations')
            return
        previous = json.loads(approved['body'])
        if not set(previous['incorporated_variation_ids']).issubset(requested):
            raise HTTPException(422, 'Carry forward every previously incorporated variation')
        original_keys = {line_key(line): line for line in previous['lines'] if line['source_variation_id'] is None}
        new_originals = {line_key(line): line for line in body['lines'] if line['source_variation_id'] is None}
        if original_keys.keys() != new_originals.keys() or any(
                new_originals[key]['quantity_milli'] > old['quantity_milli'] for key, old in original_keys.items()):
            raise HTTPException(422, 'Extra quantities and new lines require an approved variation; retain original line identities and do not increase their quantities')
        expected = []
        for number in sorted(requested):
            variation = db.execute("SELECT * FROM variations WHERE id=? AND project=? AND status='Approved'",
                                   (number, body['project'])).fetchone()
            if not variation:
                raise HTTPException(422, 'Only approved variations from this project may be incorporated')
            expected.extend(dict(line, source_variation_id=number) for line in json.loads(variation['body'])['lines'])
        for row in db.execute('SELECT line_key,SUM(quantity_milli) AS certified FROM customer_certifications '
                              'WHERE project=? GROUP BY line_key', (body['project'],)):
            key = tuple(json.loads(row['line_key']))
            if key in new_originals and new_originals[key]['quantity_milli'] < row['certified']:
                raise HTTPException(409, 'Quotation cannot reduce a customer line below quantities already certified across buildings')
        actual = [line for line in body['lines'] if line['source_variation_id'] is not None]
        canonical = lambda lines: sorted(json.dumps(line, sort_keys=True) for line in lines)
        if canonical(actual) != canonical(expected):
            raise HTTPException(422, 'Include each approved variation increment exactly once with its original terms')

    @app.get('/v1/commercial')
    def commercial(project: str, actor=Depends(current_actor)):
        with transaction() as db:
            scope(db, actor, project)
            quotes = [document(db, 'quotations', row) for row in db.execute(
                'SELECT * FROM quotations WHERE project=? ORDER BY revision', (project,))]
            changes = [document(db, 'variations', row) for row in db.execute(
                'SELECT * FROM variations WHERE project=? ORDER BY id', (project,))]
            active = next((quote for quote in quotes if quote['status'] == 'Approved'), None)
            entitlements = entitlement_lines(active, changes)
            return {'project': project, 'quotations': quotes, 'variations': changes,
                    'packages': [dict(row) for row in db.execute(
                        'SELECT id,project,parent_id,level,name FROM work_packages WHERE project=? ORDER BY id', (project,))],
                    'breakdown_depth': get_project_settings(db, project)['breakdown_depth'], 'entitlements': entitlements}

    @app.post('/v1/commercial/quotations')
    def create_quotation(data: Quotation, actor=Depends(current_actor)):
        role(actor, 'headoffice')
        with transaction() as db:
            scope(db, actor, data.project)
            previous, serialized, digest = retry(db, 'quotations', data, actor)
            if previous:
                return previous
            validate_leaves(db, data)
            validate_revision(db, data.model_dump(mode='json'))
            revision = db.execute('SELECT COALESCE(MAX(revision),0)+1 FROM quotations WHERE project=?',
                                  (data.project,)).fetchone()[0]
            number = db.execute("INSERT INTO quotations(project,revision,client_id,digest,body,status,created_by) "
                                "VALUES(?,?,?,?,?,'Draft',?)", (data.project, revision, str(data.client_id), digest,
                                                              serialized, actor['id'])).lastrowid
            event(db, 'quotations', number, actor, 'Create')
            return document(db, 'quotations', db.execute('SELECT * FROM quotations WHERE id=?', (number,)).fetchone())

    @app.post('/v1/commercial/quotations/{number}/decision')
    def quote_decision(data: QuoteDecision, number: int = Path(ge=1, le=9223372036854775807), actor=Depends(current_actor)):
        role(actor, 'headoffice')
        with transaction() as db:
            row = db.execute('SELECT * FROM quotations WHERE id=?', (number,)).fetchone()
            if not row:
                raise HTTPException(404, 'Quotation not found')
            scope(db, actor, row['project'])
            if db.execute('SELECT 1 FROM commercial_events WHERE quotation_id=? AND action=?', (number, data.action)).fetchone():
                return document(db, 'quotations', row)
            expected, target = ('Draft', 'Submitted') if data.action == 'Submit' else ('Submitted', 'Approved')
            if row['status'] != expected:
                raise HTTPException(409, 'This quotation action is unavailable')
            validate_revision(db, json.loads(row['body']))
            if target == 'Approved':
                old = latest(db, row['project'])
                if old:
                    db.execute("UPDATE quotations SET status='Superseded' WHERE id=?", (old['id'],))
                    event(db, 'quotations', old['id'], actor, 'Supersede')
            db.execute('UPDATE quotations SET status=? WHERE id=?', (target, number))
            event(db, 'quotations', number, actor, data.action)
            return document(db, 'quotations', db.execute('SELECT * FROM quotations WHERE id=?', (number,)).fetchone())

    @app.post('/v1/commercial/variations')
    def create_variation(data: Variation, actor=Depends(current_actor)):
        role(actor, 'pm')
        with transaction() as db:
            scope(db, actor, data.project)
            previous, serialized, digest = retry(db, 'variations', data, actor)
            if previous:
                return previous
            validate_leaves(db, data)
            if not latest(db, data.project):
                raise HTTPException(409, 'Approve an original quotation before proposing extra work')
            number = db.execute("INSERT INTO variations(project,client_id,digest,body,status,created_by) "
                                "VALUES(?,?,?,?,'PendingHO',?)", (data.project, str(data.client_id), digest,
                                                               serialized, actor['id'])).lastrowid
            event(db, 'variations', number, actor, 'PM approve')
            return document(db, 'variations', db.execute('SELECT * FROM variations WHERE id=?', (number,)).fetchone())

    @app.post('/v1/commercial/variations/{number}/decision')
    def variation_decision(data: VariationDecision, number: int = Path(ge=1, le=9223372036854775807), actor=Depends(current_actor)):
        role(actor, 'headoffice')
        with transaction() as db:
            row = db.execute('SELECT * FROM variations WHERE id=?', (number,)).fetchone()
            if not row:
                raise HTTPException(404, 'Variation not found')
            scope(db, actor, row['project'])
            existing = db.execute('SELECT reason FROM commercial_events WHERE variation_id=? AND action=?',
                                  (number, data.action)).fetchone()
            if existing:
                if existing['reason'] != data.reason:
                    raise HTTPException(409, 'The recorded decision has a different reason')
                return document(db, 'variations', row)
            if row['status'] != 'PendingHO':
                raise HTTPException(409, 'This variation has already been decided')
            db.execute('UPDATE variations SET status=? WHERE id=?',
                       ('Approved' if data.action == 'Approve' else 'Rejected', number))
            event(db, 'variations', number, actor, data.action, data.reason)
            return document(db, 'variations', db.execute('SELECT * FROM variations WHERE id=?', (number,)).fetchone())

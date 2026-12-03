"""Online material control. Dispatch is the sole cost source; receipts/issues never repost it."""
import json
from datetime import date
from typing import Annotated, Literal
from uuid import UUID

from fastapi import Depends, HTTPException, Path as ApiPath
from pydantic import BaseModel, ConfigDict, Field, field_validator

READERS = ('technician', 'supervisor', 'siteengineer', 'pm', 'headoffice')
FIELD_WRITERS = ('supervisor', 'siteengineer', 'pm', 'headoffice')
ID = Annotated[int, Field(strict=True, ge=1, le=9223372036854775807)]
QUANTITY = Annotated[int, Field(strict=True, ge=1, le=1000000000000)]
MONEY = Annotated[int, Field(strict=True, ge=0, le=1000000000000)]
SCHEMA = """
CREATE TABLE IF NOT EXISTS material_commands(
 client_id TEXT PRIMARY KEY, operation TEXT NOT NULL, actor TEXT NOT NULL REFERENCES accounts,
 body TEXT NOT NULL, response TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS material_routes(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL, roles TEXT NOT NULL,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS material_estimates(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 package_id INTEGER NOT NULL REFERENCES work_packages, item TEXT NOT NULL, item_key TEXT NOT NULL,
 unit TEXT NOT NULL, supply TEXT NOT NULL CHECK(supply IN ('Company','Client')),
 quantity_milli INTEGER NOT NULL CHECK(quantity_milli>0), amount_paise INTEGER NOT NULL CHECK(amount_paise>=0),
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
 UNIQUE(project,building,package_id,item_key));
CREATE TABLE IF NOT EXISTS material_requests(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 estimate_id INTEGER NOT NULL REFERENCES material_estimates,
 quantity_milli INTEGER NOT NULL CHECK(quantity_milli>0), purpose TEXT NOT NULL, route TEXT NOT NULL,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS material_decisions(
 id INTEGER PRIMARY KEY, request_id INTEGER NOT NULL REFERENCES material_requests, ordinal INTEGER NOT NULL,
 decision TEXT NOT NULL CHECK(decision IN ('Approve','Reject')), reason TEXT NOT NULL,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
 UNIQUE(request_id,ordinal));
CREATE TABLE IF NOT EXISTS material_dispatches(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 request_id INTEGER NOT NULL REFERENCES material_requests, source_key TEXT NOT NULL UNIQUE,
 quantity_milli INTEGER NOT NULL CHECK(quantity_milli>0), amount_paise INTEGER NOT NULL CHECK(amount_paise>=0),
 dispatch_date TEXT NOT NULL, purchase_reference TEXT NOT NULL, body TEXT NOT NULL,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS material_postings(
 dispatch_id INTEGER PRIMARY KEY REFERENCES material_dispatches, project TEXT NOT NULL, building TEXT NOT NULL,
 package_id INTEGER NOT NULL REFERENCES work_packages, estimate_id INTEGER NOT NULL REFERENCES material_estimates,
 head TEXT NOT NULL CHECK(head='Material'), amount_paise INTEGER NOT NULL CHECK(amount_paise>=0));
CREATE TABLE IF NOT EXISTS material_receipts(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 dispatch_id INTEGER NOT NULL REFERENCES material_dispatches, quantity_milli INTEGER NOT NULL CHECK(quantity_milli>0),
 receipt_date TEXT NOT NULL, evidence TEXT NOT NULL,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS material_issues(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 dispatch_id INTEGER NOT NULL REFERENCES material_dispatches, quantity_milli INTEGER NOT NULL CHECK(quantity_milli>0),
 issue_date TEXT NOT NULL, work_area TEXT NOT NULL, purpose TEXT NOT NULL,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
"""


class Command(BaseModel):
    model_config = ConfigDict(extra='forbid')
    client_id: UUID

    @field_validator('*', mode='after')
    @classmethod
    def text(cls, value, info):
        if isinstance(value, str):
            value = value.strip()
            if any(ord(c) < 32 or ord(c) == 127 for c in value):
                raise ValueError('Use text without control characters')
            if not value and info.field_name not in ('reason', 'purchase_reference', 'work_area'):
                raise ValueError('Enter a nonempty value')
        return value


class Located(Command):
    project: str = Field(min_length=1, max_length=120)
    building: str = Field(min_length=1, max_length=120)


class Estimate(Located):
    package_id: ID
    item: str = Field(min_length=1, max_length=120)
    unit: str = Field(min_length=1, max_length=40)
    supply: Literal['Company', 'Client']
    quantity_milli: QUANTITY
    amount_paise: MONEY


class Route(Located):
    roles: list[Literal['supervisor', 'siteengineer', 'pm', 'headoffice']] = Field(min_length=1, max_length=4)

    @field_validator('roles')
    @classmethod
    def unique_roles(cls, value):
        if len(set(value)) != len(value):
            raise ValueError('Approval roles must be distinct')
        return value


class Request(Located):
    estimate_id: ID
    quantity_milli: QUANTITY
    purpose: str = Field(min_length=1, max_length=1000)


class Decision(Command):
    decision: Literal['Approve', 'Reject']
    reason: str = Field(default='', max_length=1000)


class Dispatch(Located):
    request_id: ID
    source_key: str = Field(min_length=1, max_length=240)
    quantity_milli: QUANTITY
    amount_paise: MONEY
    dispatch_date: date
    purchase_reference: str = Field(default='', max_length=240)


class Receipt(Located):
    dispatch_id: ID
    quantity_milli: QUANTITY
    receipt_date: date
    evidence: str = Field(min_length=1, max_length=1000)


class Issue(Located):
    dispatch_id: ID
    quantity_milli: QUANTITY
    issue_date: date
    work_area: str = Field(default='', max_length=240)
    purpose: str = Field(min_length=1, max_length=1000)


def output(row):
    result = dict(row)
    result.pop('body', None)
    result.pop('item_key', None)
    result['created_at'] = result['created_at'].replace(' ', 'T') + 'Z'
    return result


def request_output(db, row):
    result = output(row)
    route = json.loads(result['route'])
    decisions = [output(r) for r in db.execute(
        'SELECT * FROM material_decisions WHERE request_id=? ORDER BY ordinal', (row['id'],))]
    status = ('Rejected' if any(d['decision'] == 'Reject' for d in decisions)
              else 'Approved' if len(decisions) == len(route) else 'Pending')
    return dict(result, number=f"MAT-{row['id']:06d}", route=route, decisions=decisions, status=status,
                current_role=route[len(decisions)] if status == 'Pending' else None)


def insert(db, table, values, actor):
    values = dict(values, created_by=actor['id'])
    columns = ','.join(values)
    marks = ','.join('?' for _ in values)
    cursor = db.execute(f'INSERT INTO {table}({columns}) VALUES({marks})', tuple(values.values()))
    return db.execute(f'SELECT * FROM {table} WHERE id=?', (cursor.lastrowid,)).fetchone()


def payload(data):
    return data.model_dump(mode='json', exclude={'client_id'})


def replay(db, operation, data, actor):
    previous = db.execute('SELECT * FROM material_commands WHERE client_id=?', (str(data.client_id),)).fetchone()
    if previous:
        if (previous['operation'] != operation or previous['actor'] != actor['id']
                or json.loads(previous['body']) != payload(data)):
            raise HTTPException(409, 'Submission key already used for a different material transaction')
        return json.loads(previous['response'])


def finish(db, operation, data, actor, result):
    db.execute('INSERT INTO material_commands VALUES(?,?,?,?,?)',
               (str(data.client_id), operation, actor['id'], json.dumps(payload(data)), json.dumps(result)))
    return result


def install(app, transaction, current_actor, require_location, get_project_settings):
    def allowed(actor, roles):
        if actor['role'] not in roles:
            raise HTTPException(403, 'This material operation is unavailable for your role')

    def located(db, data, actor):
        require_location(db, actor, data.project, data.building)

    def target(db, table, identifier, data):
        row = db.execute(f'SELECT * FROM {table} WHERE id=? AND project=? AND building=?',
                         (identifier, data.project, data.building)).fetchone()
        if not row:
            raise HTTPException(422, 'Select a material source at this project/building')
        return row

    @app.get('/v1/materials')
    def materials(project: str, building: str, actor=Depends(current_actor)):
        allowed(actor, READERS)
        with transaction() as db:
            require_location(db, actor, project, building)
            settings = get_project_settings(db, project)
            packages = [dict(r) for r in db.execute(
                'SELECT id,name FROM work_packages WHERE project=? AND level=? ORDER BY id',
                (project, settings['breakdown_depth']))]
            estimates = [output(r) for r in db.execute(
                'SELECT * FROM material_estimates WHERE project=? AND building=? ORDER BY id', (project, building))]
            route_row = db.execute('SELECT roles FROM material_routes WHERE project=? ORDER BY id DESC LIMIT 1',
                                   (project,)).fetchone()
            route = json.loads(route_row['roles']) if route_row else []
            own = actor['role'] == 'technician'
            requests = [request_output(db, r) for r in db.execute(
                'SELECT * FROM material_requests WHERE project=? AND building=? AND (?=0 OR created_by=?) ORDER BY id DESC',
                (project, building, own, actor['id']))]
            request_ids = {r['id'] for r in requests}
            dispatches = [output(r) for r in db.execute(
                'SELECT * FROM material_dispatches WHERE project=? AND building=? ORDER BY id DESC', (project, building))
                if r['request_id'] in request_ids]
            dispatch_ids = {d['id'] for d in dispatches}
            children = {}
            for key in ('receipts', 'issues'):
                children[key] = [output(r) for r in db.execute(
                    f'SELECT * FROM material_{key} WHERE project=? AND building=? ORDER BY id DESC', (project, building))
                    if r['dispatch_id'] in dispatch_ids]
            summary = []
            if not own:
                for estimate in estimates:
                    ids = {r['id'] for r in requests if r['estimate_id'] == estimate['id']}
                    sources = [d for d in dispatches if d['request_id'] in ids]
                    source_ids = {d['id'] for d in sources}
                    dispatched = sum(d['quantity_milli'] for d in sources)
                    received = sum(r['quantity_milli'] for r in children['receipts'] if r['dispatch_id'] in source_ids)
                    issued = sum(r['quantity_milli'] for r in children['issues'] if r['dispatch_id'] in source_ids)
                    amount = sum(d['amount_paise'] for d in sources)
                    summary.append(dict(estimate_id=estimate['id'], dispatched_milli=dispatched, received_milli=received,
                                        issued_milli=issued, awaiting_receipt_milli=dispatched-received,
                                        remaining_estimate_milli=max(0, estimate['quantity_milli']-dispatched),
                                        over_estimate_milli=max(0, dispatched-estimate['quantity_milli']),
                                        actual_paise=amount, variance_paise=amount-estimate['amount_paise']))
            return dict(packages=packages, estimates=estimates, route=route, requests=requests,
                        dispatches=dispatches, summary=summary, **children)

    @app.post('/v1/materials/estimates')
    def create_estimate(data: Estimate, actor=Depends(current_actor)):
        allowed(actor, ('headoffice',))
        with transaction() as db:
            located(db, data, actor)
            previous = replay(db, 'estimates', data, actor)
            if previous is not None:
                return previous
            settings = get_project_settings(db, data.project)
            if not db.execute('SELECT 1 FROM work_packages WHERE id=? AND project=? AND level=?',
                              (data.package_id, data.project, settings['breakdown_depth'])).fetchone():
                raise HTTPException(422, 'Select a leaf work item in this project')
            if data.supply == 'Client' and data.amount_paise:
                raise HTTPException(422, 'Client-supplied estimates must have zero company cost')
            if db.execute('SELECT 1 FROM material_estimates WHERE project=? AND building=? AND package_id=? AND item_key=?',
                          (data.project, data.building, data.package_id, data.item.casefold())).fetchone():
                raise HTTPException(409, 'An immutable estimate already exists for this material item and work item')
            row = insert(db, 'material_estimates', dict(payload(data), item_key=data.item.casefold()), actor)
            return finish(db, 'estimates', data, actor, output(row))

    @app.post('/v1/materials/routes')
    def create_route(data: Route, actor=Depends(current_actor)):
        allowed(actor, ('headoffice',))
        with transaction() as db:
            located(db, data, actor)
            previous = replay(db, 'routes', data, actor)
            if previous is not None:
                return previous
            row = insert(db, 'material_routes', dict(project=data.project, building=data.building,
                                                    roles=json.dumps(data.roles)), actor)
            return finish(db, 'routes', data, actor, dict(output(row), roles=data.roles))

    @app.post('/v1/materials/requests')
    def create_request(data: Request, actor=Depends(current_actor)):
        allowed(actor, READERS)
        with transaction() as db:
            located(db, data, actor)
            previous = replay(db, 'requests', data, actor)
            if previous is not None:
                return previous
            estimate = target(db, 'material_estimates', data.estimate_id, data)
            if estimate['supply'] != 'Company':
                raise HTTPException(422, 'Client-supplied materials cannot enter company material requests')
            route = db.execute('SELECT roles FROM material_routes WHERE project=? ORDER BY id DESC LIMIT 1',
                               (data.project,)).fetchone()
            if not route:
                raise HTTPException(422, 'Head Office must configure the material approval process first')
            row = insert(db, 'material_requests', dict(payload(data), route=route['roles']), actor)
            return finish(db, 'requests', data, actor, request_output(db, row))

    @app.post('/v1/materials/requests/{request_id}/decisions')
    def decide(data: Decision, request_id: int = ApiPath(ge=1, le=9223372036854775807), actor=Depends(current_actor)):
        allowed(actor, FIELD_WRITERS)
        with transaction() as db:
            row = db.execute('SELECT * FROM material_requests WHERE id=?', (request_id,)).fetchone()
            if not row:
                raise HTTPException(404, 'Material request not found')
            require_location(db, actor, row['project'], row['building'])
            operation = f'requests/{request_id}/decisions'
            previous = replay(db, operation, data, actor)
            if previous is not None:
                return previous
            current = request_output(db, row)
            if current['status'] != 'Pending':
                raise HTTPException(409, 'This material request is already decided')
            if current['current_role'] != actor['role'] or row['created_by'] == actor['id']:
                raise HTTPException(403, 'Only the current designated reviewer may decide; self approval is unavailable')
            if data.decision == 'Reject' and not data.reason:
                raise HTTPException(422, 'A rejection reason is required')
            insert(db, 'material_decisions', dict(request_id=request_id, ordinal=len(current['decisions']),
                                                 decision=data.decision, reason=data.reason), actor)
            return finish(db, operation, data, actor, request_output(db, row))

    @app.post('/v1/materials/dispatches')
    def dispatch(data: Dispatch, actor=Depends(current_actor)):
        allowed(actor, ('headoffice',))
        with transaction() as db:
            located(db, data, actor)
            previous = replay(db, 'dispatches', data, actor)
            if previous is not None:
                return previous
            request = target(db, 'material_requests', data.request_id, data)
            source = db.execute('SELECT * FROM material_dispatches WHERE source_key=?', (data.source_key,)).fetchone()
            if source:
                if json.loads(source['body']) != payload(data):
                    raise HTTPException(409, 'Source line key already identifies a different immutable dispatch')
                return finish(db, 'dispatches', data, actor, output(source))
            if request_output(db, request)['status'] != 'Approved':
                raise HTTPException(409, 'Stores can dispatch only fully approved material requests')
            total = db.execute('SELECT COALESCE(SUM(quantity_milli),0) FROM material_dispatches WHERE request_id=?',
                               (request['id'],)).fetchone()[0]
            if total + data.quantity_milli > request['quantity_milli']:
                raise HTTPException(422, 'Dispatch quantity exceeds the approved request balance')
            row = insert(db, 'material_dispatches', dict(payload(data), body=json.dumps(payload(data))), actor)
            estimate = db.execute('SELECT * FROM material_estimates WHERE id=?', (request['estimate_id'],)).fetchone()
            db.execute("INSERT INTO material_postings VALUES(?,?,?,?,?,'Material',?)",
                       (row['id'], data.project, data.building, estimate['package_id'], estimate['id'], data.amount_paise))
            return finish(db, 'dispatches', data, actor, output(row))

    @app.post('/v1/materials/receipts')
    def receipt(data: Receipt, actor=Depends(current_actor)):
        allowed(actor, FIELD_WRITERS)
        with transaction() as db:
            located(db, data, actor)
            previous = replay(db, 'receipts', data, actor)
            if previous is not None:
                return previous
            source = target(db, 'material_dispatches', data.dispatch_id, data)
            if str(data.receipt_date) < source['dispatch_date']:
                raise HTTPException(422, 'Receipt date cannot precede dispatch')
            total = db.execute('SELECT COALESCE(SUM(quantity_milli),0) FROM material_receipts WHERE dispatch_id=?',
                               (source['id'],)).fetchone()[0]
            if total + data.quantity_milli > source['quantity_milli']:
                raise HTTPException(422, 'Receipt quantity exceeds the unacknowledged dispatch balance')
            row = insert(db, 'material_receipts', payload(data), actor)
            return finish(db, 'receipts', data, actor, output(row))

    @app.post('/v1/materials/issues')
    def issue(data: Issue, actor=Depends(current_actor)):
        allowed(actor, FIELD_WRITERS)
        with transaction() as db:
            located(db, data, actor)
            previous = replay(db, 'issues', data, actor)
            if previous is not None:
                return previous
            source = target(db, 'material_dispatches', data.dispatch_id, data)
            # Check every issue-date balance, not just today's aggregate. A backdated
            # issue is valid if neither it nor any later issue makes dated stock negative.
            receipts = list(db.execute('SELECT receipt_date,quantity_milli FROM material_receipts WHERE dispatch_id=?',
                                       (source['id'],)))
            issues = list(db.execute('SELECT issue_date,quantity_milli FROM material_issues WHERE dispatch_id=?',
                                     (source['id'],)))
            issue_date = str(data.issue_date)
            dates = {issue_date} | {r['issue_date'] for r in issues if r['issue_date'] >= issue_date}
            for day in dates:
                received = sum(r['quantity_milli'] for r in receipts if r['receipt_date'] <= day)
                issued = sum(r['quantity_milli'] for r in issues if r['issue_date'] <= day)
                if issued + data.quantity_milli > received:
                    raise HTTPException(422, 'Issue quantity exceeds acknowledged stock available on an issue date')
            row = insert(db, 'material_issues', payload(data), actor)
            return finish(db, 'issues', data, actor, output(row))

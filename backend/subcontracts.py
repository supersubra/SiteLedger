"""Immutable subcontract rates, cumulative certification and matched full settlements.

Certified work posts incurred Subcontract labor once. Invoices and payments do not
post again. Tax, retention, adjustments, partial settlement and customer billing
are deliberately outside this pilot's financial calculations.
"""
import json
from datetime import date, datetime, timezone
from typing import Annotated, Literal
from uuid import UUID

from fastapi import Depends, HTTPException, Path
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

STAFF = ('supervisor', 'siteengineer', 'pm', 'headoffice')
ID = Annotated[int, Field(strict=True, ge=1, le=9223372036854775807)]
Quantity = Annotated[int, Field(strict=True, ge=1, le=1000000000000)]
Money = Annotated[int, Field(strict=True, ge=1, le=100000000000000000)]
SCHEMA = """
CREATE TABLE IF NOT EXISTS subcontract_commands(
 client_id TEXT PRIMARY KEY, operation TEXT NOT NULL, actor TEXT NOT NULL REFERENCES accounts,
 body TEXT NOT NULL, response TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS subcontract_agreements(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 contractor_id INTEGER NOT NULL REFERENCES contractors, package_id INTEGER NOT NULL REFERENCES work_packages,
 quantity_milli INTEGER NOT NULL CHECK(quantity_milli>0), rate_paise INTEGER NOT NULL CHECK(rate_paise>0),
 unit TEXT NOT NULL, reference TEXT NOT NULL, basis_note TEXT NOT NULL,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
 UNIQUE(project,building,contractor_id,package_id));
CREATE TABLE IF NOT EXISTS subcontract_measurements(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 agreement_id INTEGER NOT NULL REFERENCES subcontract_agreements,
 cumulative_quantity_milli INTEGER NOT NULL CHECK(cumulative_quantity_milli>0),
 measured_on TEXT NOT NULL, work_reference TEXT NOT NULL, note TEXT NOT NULL,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS subcontract_decisions(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 measurement_id INTEGER NOT NULL UNIQUE REFERENCES subcontract_measurements,
 action TEXT NOT NULL CHECK(action IN ('Certify','Reject')), reason TEXT NOT NULL,
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS subcontract_certifications(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 agreement_id INTEGER NOT NULL REFERENCES subcontract_agreements,
 measurement_id INTEGER NOT NULL UNIQUE REFERENCES subcontract_measurements,
 decision_id INTEGER NOT NULL UNIQUE REFERENCES subcontract_decisions,
 contractor_id INTEGER NOT NULL REFERENCES contractors, package_id INTEGER NOT NULL REFERENCES work_packages,
 quantity_milli INTEGER NOT NULL CHECK(quantity_milli>0), cumulative_quantity_milli INTEGER NOT NULL,
 rate_paise INTEGER NOT NULL CHECK(rate_paise>0), unit TEXT NOT NULL, amount_paise INTEGER NOT NULL CHECK(amount_paise>0),
 measured_on TEXT NOT NULL, created_by TEXT NOT NULL REFERENCES accounts,
 created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS subcontract_postings(
 certification_id INTEGER PRIMARY KEY REFERENCES subcontract_certifications,
 project TEXT NOT NULL, building TEXT NOT NULL, package_id INTEGER NOT NULL REFERENCES work_packages,
 work_date TEXT NOT NULL, head TEXT NOT NULL CHECK(head='Subcontract labor'),
 amount_paise INTEGER NOT NULL CHECK(amount_paise>0));
CREATE TABLE IF NOT EXISTS subcontract_invoices(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 certification_id INTEGER NOT NULL UNIQUE REFERENCES subcontract_certifications,
 contractor_id INTEGER NOT NULL REFERENCES contractors, invoice_reference TEXT NOT NULL, invoice_key TEXT NOT NULL,
 invoiced_on TEXT NOT NULL, amount_paise INTEGER NOT NULL CHECK(amount_paise>0),
 created_by TEXT NOT NULL REFERENCES accounts, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
 UNIQUE(contractor_id,invoice_key));
CREATE TABLE IF NOT EXISTS subcontract_settlements(
 id INTEGER PRIMARY KEY, project TEXT NOT NULL, building TEXT NOT NULL,
 invoice_id INTEGER NOT NULL UNIQUE REFERENCES subcontract_invoices,
 paid_on TEXT NOT NULL, reference TEXT NOT NULL, amount_paise INTEGER NOT NULL CHECK(amount_paise>0),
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
            if not value and info.field_name not in ('reason', 'note'):
                raise ValueError('Enter a nonempty value')
        if isinstance(value, date) and value > datetime.now(timezone.utc).date():
            raise ValueError('Record dates cannot be in the future')
        return value


class Agreement(Command):
    contractor_id: ID
    package_id: ID
    quantity_milli: Quantity
    rate_paise: int = Field(strict=True, ge=1, le=100000000)
    unit: str = Field(min_length=1, max_length=40)
    reference: str = Field(min_length=1, max_length=240)
    basis_note: str = Field(min_length=1, max_length=2000)


class Measurement(Command):
    agreement_id: ID
    cumulative_quantity_milli: Quantity
    measured_on: date
    work_reference: str = Field(min_length=1, max_length=240)
    note: str = Field(default='', max_length=2000)


class Decision(Command):
    measurement_id: ID
    action: Literal['Certify', 'Reject']
    reason: str = Field(default='', max_length=2000)

    @model_validator(mode='after')
    def rejection_reason(self):
        if self.action == 'Reject' and not self.reason:
            raise ValueError('Give a reason for rejection')
        return self


class Invoice(Command):
    certification_id: ID
    invoice_reference: str = Field(min_length=1, max_length=240)
    invoiced_on: date
    amount_paise: Money


class Settlement(Command):
    invoice_id: ID
    paid_on: date
    reference: str = Field(min_length=1, max_length=240)
    amount_paise: Money


def output(row):
    result = dict(row)
    result.pop('invoice_key', None)
    result['created_at'] = result['created_at'].replace(' ', 'T') + 'Z'
    return result


def payload(data):
    return data.model_dump(mode='json', exclude={'client_id'})


def replay(db, operation, data, actor):
    row = db.execute('SELECT * FROM subcontract_commands WHERE client_id=?', (str(data.client_id),)).fetchone()
    if row:
        if (row['operation'], row['actor'], json.loads(row['body'])) != (operation, actor['id'], payload(data)):
            raise HTTPException(409, 'Submission key already used for another subcontract record')
        return json.loads(row['response'])


def insert(db, table, values, actor):
    values = dict(values, created_by=actor['id'])
    cursor = db.execute(f"INSERT INTO {table}({','.join(values)}) VALUES({','.join('?' for _ in values)})",
                        tuple(values.values()))
    return output(db.execute(f'SELECT * FROM {table} WHERE id=?', (cursor.lastrowid,)).fetchone())


def finish(db, operation, data, actor, result):
    db.execute('INSERT INTO subcontract_commands VALUES(?,?,?,?,?)',
               (str(data.client_id), operation, actor['id'], json.dumps(payload(data)), json.dumps(result)))
    return result


def install(app, transaction, current_actor, require_location, get_project_settings):
    def allowed(actor, roles):
        if actor['role'] not in roles:
            raise HTTPException(403, 'This subcontract operation is unavailable for your role')

    def target(db, table, identifier, data):
        row = db.execute(f'SELECT * FROM {table} WHERE id=? AND project=? AND building=?',
                         (identifier, data.project, data.building)).fetchone()
        if not row:
            raise HTTPException(422, 'Select a subcontract record at this project/building')
        return row

    def scope_rows(db, agreements):
        result = dict(agreements=agreements, measurements=[], decisions=[], certifications=[], invoices=[], settlements=[])
        # Traverse selected agreement identities rather than project scope, including for contractors.
        for agreement in agreements:
            measurements = [output(r) for r in db.execute(
                'SELECT * FROM subcontract_measurements WHERE agreement_id=? ORDER BY id', (agreement['id'],))]
            result['measurements'].extend(measurements)
            for measurement in measurements:
                row = db.execute('SELECT * FROM subcontract_decisions WHERE measurement_id=?', (measurement['id'],)).fetchone()
                measurement['status'] = 'Pending' if not row else ('Certified' if row['action'] == 'Certify' else 'Rejected')
                if row:
                    result['decisions'].append(output(row))
            certifications = [output(r) for r in db.execute(
                'SELECT * FROM subcontract_certifications WHERE agreement_id=? ORDER BY id', (agreement['id'],))]
            result['certifications'].extend(certifications)
            for certification in certifications:
                row = db.execute('SELECT * FROM subcontract_invoices WHERE certification_id=?', (certification['id'],)).fetchone()
                if row:
                    invoice = output(row)
                    result['invoices'].append(invoice)
                    settlement = db.execute('SELECT * FROM subcontract_settlements WHERE invoice_id=?', (invoice['id'],)).fetchone()
                    if settlement:
                        result['settlements'].append(output(settlement))
        return result

    @app.get('/v1/subcontracts')
    def records(project: str, building: str, actor=Depends(current_actor)):
        allowed(actor, STAFF)
        with transaction() as db:
            require_location(db, actor, project, building)
            settings = get_project_settings(db, project)
            result = scope_rows(db, [output(r) for r in db.execute(
                'SELECT * FROM subcontract_agreements WHERE project=? AND building=? ORDER BY id', (project, building))])
            result['packages'] = [dict(r) for r in db.execute(
                'SELECT id,name FROM work_packages WHERE project=? AND level=? ORDER BY id',
                (project, settings['breakdown_depth']))]
            result['contractors'] = [dict(r) for r in db.execute('SELECT id,name FROM contractors ORDER BY name,id')]
            return result

    @app.get('/v1/contractor/packages/{package_id}/subcontracts')
    def contractor_records(package_id: Annotated[int, Path(ge=1, le=9223372036854775807)], actor=Depends(current_actor)):
        allowed(actor, ('contractor',))
        with transaction() as db:
            # A company link alone, or a parent-package grant, never grants financial access.
            grant = db.execute('SELECT ca.contractor_id FROM contractor_accounts ca '
                               'JOIN package_assignments pa ON pa.account=ca.account '
                               'WHERE ca.account=? AND pa.package_id=?', (actor['id'], package_id)).fetchone()
            if not grant:
                raise HTTPException(404, 'Assigned work package unavailable')
            return scope_rows(db, [output(r) for r in db.execute(
                'SELECT * FROM subcontract_agreements WHERE contractor_id=? AND package_id=? ORDER BY id',
                (grant['contractor_id'], package_id))])

    @app.post('/v1/subcontracts/agreements')
    def agreement(data: Agreement, actor=Depends(current_actor)):
        allowed(actor, ('headoffice',))
        with transaction() as db:
            require_location(db, actor, data.project, data.building)
            previous = replay(db, 'agreement', data, actor)
            if previous:
                return previous
            settings = get_project_settings(db, data.project)
            if not db.execute('SELECT 1 FROM work_packages WHERE id=? AND project=? AND level=?',
                              (data.package_id, data.project, settings['breakdown_depth'])).fetchone():
                raise HTTPException(422, 'Select an exact leaf work item in this project')
            if not db.execute('SELECT 1 FROM contractors WHERE id=?', (data.contractor_id,)).fetchone():
                raise HTTPException(422, 'Select an existing contractor')
            if db.execute('SELECT 1 FROM subcontract_agreements WHERE project=? AND building=? AND contractor_id=? AND package_id=?',
                          (data.project, data.building, data.contractor_id, data.package_id)).fetchone():
                raise HTTPException(409, 'An immutable agreement already exists for this contractor and work item here')
            result = insert(db, 'subcontract_agreements', payload(data), actor)
            return finish(db, 'agreement', data, actor, result)

    @app.post('/v1/subcontracts/measurements')
    def measurement(data: Measurement, actor=Depends(current_actor)):
        allowed(actor, STAFF)
        with transaction() as db:
            require_location(db, actor, data.project, data.building)
            previous = replay(db, 'measurement', data, actor)
            if previous:
                return previous
            agreement = target(db, 'subcontract_agreements', data.agreement_id, data)
            last = db.execute('SELECT * FROM subcontract_certifications WHERE agreement_id=? '
                              'ORDER BY cumulative_quantity_milli DESC LIMIT 1', (data.agreement_id,)).fetchone()
            if not (0 if last is None else last['cumulative_quantity_milli']) < data.cumulative_quantity_milli <= agreement['quantity_milli']:
                raise HTTPException(422, 'Cumulative quantity must exceed certified work and stay within the agreement')
            if last and str(data.measured_on) < last['measured_on']:
                raise HTTPException(422, 'Measurement date cannot precede the previous certified measurement')
            if db.execute('SELECT 1 FROM subcontract_measurements m LEFT JOIN subcontract_decisions d ON d.measurement_id=m.id '
                          'WHERE m.agreement_id=? AND d.id IS NULL', (data.agreement_id,)).fetchone():
                raise HTTPException(409, 'This agreement already has a pending measurement')
            delta = data.cumulative_quantity_milli - (0 if last is None else last['cumulative_quantity_milli'])
            if delta * agreement['rate_paise'] % 1000:
                raise HTTPException(422, 'Measured value has fractional paise; rounding policy is not configured')
            result = insert(db, 'subcontract_measurements', payload(data), actor)
            result['status'] = 'Pending'
            return finish(db, 'measurement', data, actor, result)

    @app.post('/v1/subcontracts/decisions')
    def decision(data: Decision, actor=Depends(current_actor)):
        allowed(actor, ('pm',))
        with transaction() as db:
            require_location(db, actor, data.project, data.building)
            previous = replay(db, 'decision', data, actor)
            if previous:
                return previous
            measured = target(db, 'subcontract_measurements', data.measurement_id, data)
            if measured['created_by'] == actor['id']:
                raise HTTPException(403, 'A PM cannot decide their own measurement')
            if db.execute('SELECT 1 FROM subcontract_decisions WHERE measurement_id=?', (data.measurement_id,)).fetchone():
                raise HTTPException(409, 'This measurement already has a final decision')
            result = insert(db, 'subcontract_decisions', payload(data), actor)
            if data.action == 'Certify':
                agreement = target(db, 'subcontract_agreements', measured['agreement_id'], data)
                last = db.execute('SELECT COALESCE(MAX(cumulative_quantity_milli),0) FROM subcontract_certifications '
                                  'WHERE agreement_id=?', (agreement['id'],)).fetchone()[0]
                delta = measured['cumulative_quantity_milli'] - last
                value = delta * agreement['rate_paise']
                if delta <= 0 or measured['cumulative_quantity_milli'] > agreement['quantity_milli'] or value % 1000:
                    raise HTTPException(409, 'Measurement no longer fits the agreement and certified balance')
                certification = insert(db, 'subcontract_certifications', dict(
                    project=data.project, building=data.building, agreement_id=agreement['id'], measurement_id=measured['id'],
                    decision_id=result['id'], contractor_id=agreement['contractor_id'], package_id=agreement['package_id'],
                    quantity_milli=delta, cumulative_quantity_milli=measured['cumulative_quantity_milli'],
                    rate_paise=agreement['rate_paise'], unit=agreement['unit'], amount_paise=value // 1000,
                    measured_on=measured['measured_on']), actor)
                db.execute('INSERT INTO subcontract_postings VALUES(?,?,?,?,?,?,?)', (
                    certification['id'], data.project, data.building, agreement['package_id'], measured['measured_on'],
                    'Subcontract labor', certification['amount_paise']))
                result['certification'] = certification
            return finish(db, 'decision', data, actor, result)

    @app.post('/v1/subcontracts/invoices')
    def invoice(data: Invoice, actor=Depends(current_actor)):
        allowed(actor, ('headoffice',))
        with transaction() as db:
            require_location(db, actor, data.project, data.building)
            previous = replay(db, 'invoice', data, actor)
            if previous:
                return previous
            certification = target(db, 'subcontract_certifications', data.certification_id, data)
            if data.amount_paise != certification['amount_paise']:
                raise HTTPException(422, 'Invoice must match the exact certified value; tax and retention adjustments are unsupported')
            if str(data.invoiced_on) < certification['measured_on']:
                raise HTTPException(422, 'Invoice date cannot precede the measured work')
            if db.execute('SELECT 1 FROM subcontract_invoices WHERE certification_id=? OR (contractor_id=? AND invoice_key=?)',
                          (data.certification_id, certification['contractor_id'], data.invoice_reference.casefold())).fetchone():
                raise HTTPException(409, 'Certification or contractor invoice reference is already invoiced')
            result = insert(db, 'subcontract_invoices', dict(payload(data), contractor_id=certification['contractor_id'],
                                                            invoice_key=data.invoice_reference.casefold()), actor)
            return finish(db, 'invoice', data, actor, result)

    @app.post('/v1/subcontracts/settlements')
    def settlement(data: Settlement, actor=Depends(current_actor)):
        allowed(actor, ('headoffice',))
        with transaction() as db:
            require_location(db, actor, data.project, data.building)
            previous = replay(db, 'settlement', data, actor)
            if previous:
                return previous
            invoice = target(db, 'subcontract_invoices', data.invoice_id, data)
            if data.amount_paise != invoice['amount_paise']:
                raise HTTPException(422, 'Settle the exact full invoice amount; partial settlement is unsupported')
            if str(data.paid_on) < invoice['invoiced_on']:
                raise HTTPException(422, 'Payment cannot precede the invoice date')
            if db.execute('SELECT 1 FROM subcontract_settlements WHERE invoice_id=?', (data.invoice_id,)).fetchone():
                raise HTTPException(409, 'This invoice is already settled')
            result = insert(db, 'subcontract_settlements', payload(data), actor)
            return finish(db, 'settlement', data, actor, result)

"""Read-only reporting over the source posting tables."""
import csv
import io
from datetime import date
from typing import Literal, Optional

from fastapi import Depends, HTTPException, Query
from fastapi.responses import Response

from backend.commercial import project_values

CostHead = Literal['Material', 'Direct labor', 'Subcontract labor', 'Site overhead']
Source = Literal['dispatch', 'attendance', 'certification', 'expense']
HEADS = ('Material', 'Direct labor', 'Subcontract labor', 'Site overhead')
PAGE_SIZE = 50

# Each branch starts from its posting table and only joins one-to-one records.
# Receipts, issues, invoices and settlements do not enter the union.
POSTINGS = """
SELECT 'dispatch' AS source, p.dispatch_id AS source_id, p.head AS cost_head,
       p.amount_paise, d.dispatch_date AS posted_on, p.package_id,
       d.source_key AS reference, e.item AS description
FROM material_postings p
JOIN material_dispatches d ON d.id=p.dispatch_id
JOIN material_estimates e ON e.id=p.estimate_id
WHERE p.project=:project AND p.building=:building
UNION ALL
SELECT 'attendance', p.attendance_id, p.head, p.amount_paise, p.work_date, p.package_id,
       'Attendance #' || p.attendance_id, a.account || ' · ' || a.minutes || ' min'
FROM attendance_postings p JOIN attendance a ON a.id=p.attendance_id
WHERE p.project=:project AND p.building=:building
UNION ALL
SELECT 'certification', p.certification_id, p.head, p.amount_paise, p.work_date, p.package_id,
       'Certification #' || p.certification_id,
       'Agreement #' || c.agreement_id || ' · Measurement #' || c.measurement_id
FROM subcontract_postings p JOIN subcontract_certifications c ON c.id=p.certification_id
WHERE p.project=:project AND p.building=:building
UNION ALL
SELECT 'expense', p.claim, p.head, p.amount, pay.paid_on, NULL,
       printf('EXP-%04d', p.claim),
       COALESCE(json_extract(c.details, '$.category'), 'Allowance') || ' · ' ||
           COALESCE(json_extract(c.details, '$.description'), '')
FROM postings p JOIN payments pay ON pay.claim=p.claim JOIN claims c ON c.id=p.claim
WHERE p.project=:project AND p.building=:building
"""


def wire_amount(value):
    # Native clients decode regular JSON integers as signed 64-bit.
    return str(value) if value is not None and value > 9223372036854775807 else value


def scoped_records(db, actor, require_location, get_project_settings, project, building,
                   cost_head, source, from_date, to_date, package_id):
    """Validate the report scope and return its packages and every matching posting, newest first."""
    if actor['role'] not in ('headoffice', 'pm'):
        raise HTTPException(403, 'Cost reports require Head Office or an assigned PM')
    require_location(db, actor, project, building)
    if from_date and to_date and from_date > to_date:
        raise HTTPException(422, 'Start date must be on or before end date')
    depth = get_project_settings(db, project)['breakdown_depth']
    packages = [dict(row) for row in db.execute(
        'SELECT id,name FROM work_packages WHERE project=? AND level=? ORDER BY name,id',
        (project, depth))]
    if package_id is not None and not any(item['id'] == package_id for item in packages):
        raise HTTPException(422, 'Select a leaf work item in this project')
    filters = dict(project=project, building=building, cost_head=cost_head,
                   source=source, start=from_date, end=to_date, package=package_id)
    records = db.execute(f"""
        WITH postings_by_source AS ({POSTINGS})
        SELECT s.*, w.name AS package_name
        FROM postings_by_source s LEFT JOIN work_packages w ON w.id=s.package_id
        WHERE (:cost_head IS NULL OR s.cost_head=:cost_head)
          AND (:source IS NULL OR s.source=:source)
          AND (:start IS NULL OR s.posted_on>=:start)
          AND (:end IS NULL OR s.posted_on<=:end)
          AND (:package IS NULL OR s.package_id=:package)
        ORDER BY s.posted_on DESC, s.source, s.source_id DESC
    """, filters).fetchall()
    return packages, records


# Spreadsheet applications evaluate cells beginning with these characters as formulas.
FORMULA_PREFIXES = ('=', '+', '-', '@', '\t', '\r')


def csv_cell(value):
    text = '' if value is None else str(value)
    return "'" + text if text.startswith(FORMULA_PREFIXES) else text


def install(app, transaction, current_actor, require_location, get_project_settings):
    @app.get('/v1/cost-report.csv')
    def export(project: str, building: str, cost_head: Optional[CostHead] = None,
               source: Optional[Source] = None, from_date: Optional[date] = None,
               to_date: Optional[date] = None,
               package_id: Optional[int] = Query(default=None, ge=1, le=9223372036854775807),
               actor=Depends(current_actor)):
        with transaction() as db:
            _, records = scoped_records(db, actor, require_location, get_project_settings, project,
                                        building, cost_head, source, from_date, to_date, package_id)
            buffer = io.StringIO()
            writer = csv.writer(buffer, lineterminator='\n')
            writer.writerow(['source', 'source_id', 'posted_on', 'cost_head', 'amount_paise',
                             'package', 'reference', 'description'])
            for row in records:
                writer.writerow([csv_cell(row['source']), row['source_id'], csv_cell(row['posted_on']),
                                 csv_cell(row['cost_head']), row['amount_paise'],
                                 csv_cell(row['package_name']), csv_cell(row['reference']),
                                 csv_cell(row['description'])])
            return Response(buffer.getvalue(), media_type='text/csv; charset=utf-8',
                            headers={'Content-Disposition': f'attachment; filename="cost-report-{project}-{building}.csv"'})

    @app.get('/v1/cost-report')
    def report(project: str, building: str, cost_head: Optional[CostHead] = None,
               source: Optional[Source] = None, from_date: Optional[date] = None,
               to_date: Optional[date] = None,
               package_id: Optional[int] = Query(default=None, ge=1, le=9223372036854775807),
               page: int = Query(default=1, ge=1, le=2147483647),
               actor=Depends(current_actor)):
        with transaction() as db:
            packages, records = scoped_records(db, actor, require_location, get_project_settings, project,
                                               building, cost_head, source, from_date, to_date, package_id)
            rows = []
            summaries = {head: dict(cost_head=head, actual_paise=0, posting_count=0) for head in HEADS}
            offset = (page - 1) * PAGE_SIZE
            for index, row in enumerate(records):
                summary = summaries[row['cost_head']]
                summary['actual_paise'] += row['amount_paise']
                summary['posting_count'] += 1
                if offset <= index < offset + PAGE_SIZE:
                    rows.append(dict(row))
            heads = list(summaries.values())
            actual = sum(head['actual_paise'] for head in heads)
            for head in heads:
                head['actual_paise'] = wire_amount(head['actual_paise'])
            quotation = {key: wire_amount(value) for key, value in project_values(db, project).items()}
            return dict(project=project, building=building, page=page, page_size=PAGE_SIZE,
                        actual_paise=wire_amount(actual),
                        posting_count=sum(head['posting_count'] for head in heads),
                        heads=heads, packages=packages, quotation=quotation, rows=rows)

# Attendance and daily notes

Open **Attendance and daily notes** from the signed-in ledger after selecting a project/building. This shared screen supports Android, Windows, macOS and iPhone. These operations require an online session. An expense receipt queue does not store these forms.

## Set up and enter

1. Head Office creates the project work breakdown through **Customers, contractors and work packages**. Complete the configured two or three levels: attendance and notes reference leaf work items.
2. Assign each employee to the project. Head Office opens **Attendance and daily notes**, selects an employee and adds an eight-hour daily rate with an effective-from date. Rates are in integer paise and apply to that employee across projects. They are immutable; a new effective date adds a new rate.
3. A Supervisor, Site Engineer, PM or Head Office enters employee attendance, business date, minutes, work item and optional work area/unit. The server selects the latest rate effective on that date. A technician can read personal attendance and enter daily notes.
4. For example, a rate of 80000 paise (₹800) effective on 2026-12-01 and 360 minutes on that date creates ₹600 of Direct labor. The source rate, amount, author and UTC creation time remain recorded even if another rate is added later.
5. Enter a daily note against a date and work item. Technicians see their own notes; authorized supervisors and office roles can see location records.

Only Head Office can view the full employee rate history. All roles seeing an attendance record can see that record's saved valuation. Contractors cannot enter or read these operational records. Current assignments are checked on every request; revocation takes effect under existing tokens.

## Integrity and limits

Attendance and its single Direct labor posting commit together. Retrying an unchanged submission in the same screen session uses the same UUID and returns the saved record. Reusing a key for different content or a different author conflicts. A duplicate employee/date/building/work-item/work-area allocation is rejected; the same employee's total across projects cannot exceed 1440 minutes per calendar date. Split allocations must reflect actual time. Rates do not infer overtime, GST, retention, spending ceilings or payroll policy.

Amounts must be exact whole paise (`minutes × daily rate / 480`); fractional values are rejected pending management's rounding policy. Attendance is an incurred cost, not proof of wages paid. The existing main ledger comparison remains **paid Site overhead** and excludes these Direct labor postings until the combined comparison increment.

Records have no edit/delete/correction workflow yet. Validate entries before saving; production use requires an auditable reversal/correction workflow. Offline operational capture, payroll settlement, cross-midnight shift interpretation, calendar integration and combined cost reporting remain follow-ups. Failed refresh removes live records and entry options; saved-command acknowledgement remains distinct from refresh failure. Retry keys last for the current screen session, so after restarting check the record list before re-entering data.

## API

- `GET /v1/operations?project=...&building=...` returns authorized employees, leaf packages, attendance and notes; full rates are included only for Head Office.
- `POST /v1/operations/rates`: `client_id`, `account`, `effective_from`, `day_rate_paise`.
- `POST /v1/operations/attendance`: `client_id`, `project`, `building`, `package_id`, `work_area`, `work_date`, `account`, `minutes`.
- `POST /v1/operations/notes`: `client_id`, `project`, `building`, `package_id`, `work_area`, `work_date`, `text`.

Business dates use YYYY-MM-DD. Monetary fields are integer paise, durations are integer minutes and package IDs are integers. Server-calculated rate and amount fields must never be submitted by the client. Unknown command fields are rejected. Normal service initialization adds the new tables without rewriting historical expense or commercial records.

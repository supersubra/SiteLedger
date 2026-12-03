# Attendance and daily notes

## Scope and approach

Implement the next bounded increment from pending_works.md in the existing FastAPI service and shared Flutter client. An online immutable record workflow is preferable to extending the expense outbox (which currently carries receipts and expense corrections), or introducing payroll before policy decisions. Existing expense, commercial and dashboard behavior stays compatible.

## Records and authority

All employee roles can create daily notes for an assigned project/building and a configured-depth work item, with a business date, optional work area/unit reference and nonblank narrative. Technicians read their own notes and attendance. Supervisors, Site Engineers, PM and Head Office read location-scoped records and enter attendance for currently assigned employees. Contractors have no operational access. Every request rechecks live role and assignments. Work items must belong to the selected project at its configured leaf depth.

Head Office records immutable effective-dated eight-hour employee rates in integer paise. One rate per employee/effective date; later effective dates add history rather than overwrite it. Rates are global employee rates in this increment. Only Head Office can browse the full rate history. Attendance snapshots disclose only the rate actually used for that record to its authorized readers.

Attendance records employee, date, location, work item, optional work area, minutes, source rate ID, saved daily rate, exact incurred amount, creator and UTC creation time. Six hours at an eight-hour daily rate of 80000 paise posts 60000 paise. Fractional-paise amounts are rejected until a rounding policy exists. A positive duration cannot exceed a calendar day; aggregate employee minutes cannot exceed 1440 across projects on the same business date. This is a data consistency check, not an overtime or pay-ceiling policy. Duplicate employee/date/location/work-item/work-area rows are rejected. Split attendance requires distinct allocations and accurate durations.

## Integrity and delivery

Attendance insertion and exactly one Direct labor source posting commit atomically. Expense postings retain their existing schema. The existing comparison continues to say paid Site overhead; no combined comparison is implied. Daily notes and attendance are immutable in this increment. Correction/reversal, payroll settlement, offline operational entry and exports are follow-ups.

Each create command carries a UUID. A retry with the same owner and equivalent payload returns the saved record; changed content or another owner conflicts. Retry lookup precedes mutable employee/rate checks once current caller location authority has been established, preserving lost-ack recovery after a later rate change. Flutter retains retry keys for unchanged form contents during that screen session. Record saving and refresh errors are distinct so an acknowledged write does not appear unsaved. Failed refresh clears displayed live records and entry options.

## Verification

API tests cover exact valuation, preserved rates, rate-date selection, duplicate prevention, transaction/posting integrity, strict numeric validation, idempotency, role scope and live revocation. Widget tests cover role controls, payload fields, UUID retention and unavailable-data behavior. Full backend and Flutter regressions and available native builds verify integration. Windows and physical-device acceptance require their toolchains/devices and remain explicitly outstanding.

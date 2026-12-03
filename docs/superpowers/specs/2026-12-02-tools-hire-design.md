# Tools, custody and hire charges

## Scope and choice

Continue the tool increment in pending_works.md using the shared Flutter client and existing FastAPI transactions. Prefer immutable online custody records and explicit hire charge drafts over extending the offline receipt queue or automatically accruing rental days before policy decisions. The user authorized autonomous implementation without approval pauses. No commits or deployments are part of this increment.

## Records and permissions

Head Office registers project tools with a permanent unique code, owned/rented identity, vendor, reference daily/monthly rate and starting condition. Masters are immutable; later financial transactions snapshot their terms. Supervisor, Site Engineer, PM and Head Office issue tools to assigned employees at a selected building and record dated returns and condition. A table keyed uniquely by tool permits only one open issue per tool. Historical custody dates cannot overlap. Returns select Good, Damaged or Lost; an owned tool returned damaged or lost requires an explanatory note. No automatic damage charge is created.

All employee reads recheck live project access. Technicians see the project catalog and their own custody history and charge drafts; supervisors and other operational readers see selected-building records. Contractors have no tool access, including with stale employee assignments. Tool masters cannot be used across projects. Returning a tool releases custody; issue and return records themselves remain immutable.

## Hire charges and expenses

Technicians prepare explicit charge drafts for their own rented-tool issue; supervisors prepare drafts for rented tools in their assigned location. A draft records inclusive coverage dates as an overlap boundary, an explicitly agreed integer-paise total, basis note and original vendor/reference rate. Inclusive overlap prevention is a duplicate-coverage constraint, not a hire-day pricing formula. Periods must lie within custody dates; open hire periods must have elapsed. A later return cannot predate recorded charge coverage. No automated daily/monthly accrual, GST, rounding or proration is inferred.

The owner attaches a receipt and submits one existing Tool rental claim linked to the charge. Link creation and claim creation commit atomically. One draft can link to one claim for its lifetime, including after rejection or cancellation. Payment uses the existing Site overhead posting and mandatory PM route. Returned claims retain charge identity and financial facts while allowing evidence/description corrections. Legacy unlinked rental claims remain compatible; operators must avoid entering the same charge manually as well as through tools.

## Client and integrity

The selected-location Tools and hire charges screen supports master registration, custody and charge creation, readable history and linked claim submission. Entry is online. File receipts are available on all four Flutter targets; existing claim corrections retain their current offline queue. Each operation uses a stable UUID for unchanged contents after a lost acknowledgment. An acknowledged save remains shown as saved if refresh fails. Failed refresh clears live records and disables dependent actions. Account, role and location changes reset forms and retry state and ignore old responses.

## Verification and follow-ups

Backend tests cover role/location revocation, stable replay, one active holder, chronology, overlapping charges, immutable financial links and atomic claim/payment behavior. Flutter tests cover entry, manual totals, role controls, stable retries, refresh failures and selected-location navigation. Run all backend tests, Flutter analysis and widget tests and available native builds. Windows and physical-device acceptance stay open until exercised on those targets. Rental request approval, editable draft financial corrections, master amendments, hire-day policies, offline tools capture, automatic accrual and combined actual-cost reporting remain separate follow-ups.

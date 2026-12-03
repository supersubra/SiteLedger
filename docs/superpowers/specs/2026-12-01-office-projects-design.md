# Head Office projects and employee assignments

The next handoff milestone gives Head Office project setup and assignment management in the shared Flutter application. The user authorized implementation and verification without approval pauses. Existing account provisioning remains the source of employee identities.

## Choice and scope

Reuse the existing buildings catalog and project-name assignment keys. A separate project-ID migration would require rewriting serialized historical claims, retry digests, queued payloads and paid postings; it is unnecessary for this increment. An external administration console would leave the requested shared desktop workflow incomplete. Use office-only API routes and an in-app screen instead.

Projects must begin with at least one building. Head Office can add buildings, inspect existing employees and grant or revoke project-wide assignments. Names are trimmed, bounded and nonblank. Duplicate creates fail clearly. Assignment changes are idempotent. Project renaming, deletion, employee creation, contractor packages, customers and work breakdowns belong to following increments.

## API and permissions

`GET /v1/me` returns current account, role and assigned locations. Office routes list/create projects, add a building, list employees without credentials and grant/revoke assignments. Each route requires a current Head Office session. Use existing transaction boundaries and project strings; do not rewrite claims or postings. Initialization must seed assignments only for newly created demo accounts so restarts preserve revocations.

All data access checks current database assignments, including existing session tokens, receipt downloads, approvals, comparisons and submission retries. Removing an assignment does not remove historical claims or unsent device data. Head Office retains global visibility as before.

## Client behavior

Head Office opens a management screen from the ledger. Forms support project/building creation and existing employee assignment changes, show inline validation/server errors, and refresh after mutations. The layout works with desktop width and narrow screens.

Ledger refresh fetches live locations and preserves the selected location if still accessible. Clear stale remote claim/comparison views on refresh failure. A technician with no remaining assignment can still inspect unsent work and attempt sync. Failed submissions retain the original receipt and UUID and explain that work remains on the device. Refresh locations when returning from management.

## Verification

Exercise API authorization, validation, duplicate requests and atomicity. Assign two technicians to separate jobs and check visibility. Revoke using the same active token, then check claims, receipt download, reviewer decision, comparison and queued/retried submission. Restart initialization and verify revocation persists. Preserve historical project identifiers and one-posting payment behavior.

Flutter tests cover office forms and assignment actions, live assignment refresh, account switching and persistent outbox retention after an HTTP denial. Run backend tests, Flutter analysis and widget/outbox tests; build the desktop application where the local toolchain supports it. Report Windows/physical-device acceptance separately from automated tests.

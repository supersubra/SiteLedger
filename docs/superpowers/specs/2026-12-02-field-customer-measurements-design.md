# Quantity-only field customer measurements

Date: 2 December 2026. User authorized autonomous implementation without approval pauses.

## Decision and scope

Use a separate immutable field-capture and Engineer-check ledger feeding the existing customer measurement ledger. Extending the financial ledger directly would make privacy harder to audit; creating a second certification engine would duplicate quantity and source validation. The chosen approach preserves the existing Head Office/PM entry and PM certification workflow.

Assigned Supervisors capture cumulative building quantities against an exact approved leaf, head, unit, quotation and original/variation tranche, with measurement date, work reference and note. Assigned Site Engineers inspect the saved quantities and submit or reject with a required rejection reason. They cannot edit captures. An Engineer submission atomically creates one Pending customer measurement with its commercial snapshot and capture/check provenance. An independent assigned PM certifies or rejects through the existing route. Capture and check do not certify work or post actual costs.

## Privacy and authorization

Supervisor and Site Engineer GET and write acknowledgments use an explicit recursive field allowlist containing quantity, source identity, description, status and audit fields. Rates, amounts, GST and nested commercial snapshots are excluded on initial writes, reads and replay. Existing commercial POST measurement entry stays Head Office/PM only. Supervisor writes field captures; Engineer writes checks; PM alone decides certification. Live role/location authorization precedes replay. A PM cannot decide a record they captured or checked under a previous role.

## Integrity and persistence

Capture and submission revalidate exact current approved source, date, certified high-water mark and project-wide quantity ceiling. One open capture or Pending commercial measurement per building/tranche prevents parallel cumulative entries. Rejection releases a capture for replacement. Submitted captures remain immutable; their linked commercial measurement determines whether that tranche is still pending. Submission reserves no global quantity; PM certification rechecks the global balance atomically. A quotation change requires rejecting and recapturing. Original and variation identities survive incorporation. Fractional-paise commercial valuation remains rejected at submission, without revealing financial terms to field users.

New additive field-capture/check tables share the existing UUID command ledger. Every command binds actor, operation and exact body to its acknowledgment in the same transaction. Lost acknowledgments and service initialization cannot duplicate submissions. Existing schemas and historical commercial records remain compatible.

## API and client

GET /v1/customer-measurements adds field_measurements and field_checks. POST /field-measurements uses the existing quantity/source Measurement body. POST /field-checks accepts client_id, project, building, field_measurement_id, action (Submit or Reject) and reason. Capture status is Awaiting engineer, Submitted or Rejected. Submitted checks include the linked measurement_id.

The shared Flutter screen enables Supervisor capture and Engineer checks, suppressing all financial presentation for those roles even if a malformed response includes financial fields. Head Office/PM retain existing entry, history and certification. All four supported clients share navigation and code. Failed live reads remove data and controls; acknowledged saves survive a failed refresh as saved messages. Unchanged retries retain UUIDs. Account/role/location generation checks prevent stale read/write responses including A→B→A.

## Verification and boundaries

Backend tests cover field-role redaction including replays, role/access revocation, complete capture/check/certify flow, independent actors, pending conflicts, stale quotation/global ceilings and rollback. Flutter tests cover forms, hidden prices, navigation, retries and failed/stale responses. Run complete backend/Flutter suites, analysis and available Android/macOS/iPhone simulator builds.

No bills, tax/retention/rounding policy, offline capture, attachments, revisions/reversals, Tally mapping, deployment or release. Windows and physical-device shared-service acceptance remain outstanding. Next development work must avoid inventing unresolved financial policies.

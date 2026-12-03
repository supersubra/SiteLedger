# Customer work measurement and PM certification

Date: 2 December 2026. User authorized autonomous continuation without review pauses.

## Chosen approach

Extend the existing approved commercial entitlement with a separate online customer measurement ledger. Keep subcontract costs independent. Reusing subcontract agreements would mix customer prices with incurred costs; issuing bills immediately would require unresolved tax, retention and rounding policies. This increment implements measurement and certification only.

Head Office and assigned PMs read and record customer measurements. Only another assigned PM certifies or rejects; rejection requires a reason. This preserves existing customer commercial-rate visibility. Field roles and contractors cannot access this pilot workflow. Head Office can record measurements when only one assigned PM is available.

## Quantities and source snapshots

The exact line identity is project, leaf work package, cost head, unit and nullable source variation ID. Each building records cumulative quantities against that identity. Its certified high-water mark determines the new increment; project-wide certified increments across all buildings must never exceed current approved entitlement. One pending measurement per building/identity prevents competing cumulative submissions there. Different approved variation rate tranches remain separate, including after incorporation into a revision.

Measurement captures the current approved quotation ID and complete entitlement terms, cumulative and delta quantities, measurement date, reference, note, recorder and UTC time. Client sends source identity and quotation ID, never an applied rate or amount. Certification rechecks the current approval and saved terms under the same transaction. A changed quotation requires rejection and a fresh measurement. Rejection can release a stale pending entry. Certified snapshots retain the original rate source, applied rate, exact delta value, quantity ceiling and GST metadata permanently. Integer thousandths and paise follow the commercial baseline. Fractional paise fail rather than use an invented rounding rule; zero customer rates remain valid.

Quotation creation and approval must reject reductions below globally certified quantities, including a draft prepared before later certifications. Earlier certificates remain unchanged when later quotation rates change.

## API and storage

Use additive customer_commands, customer_measurements, customer_decisions and customer_certifications tables (final table naming may include the full module prefix). GET /v1/customer-measurements requires project/building and returns approved entitlements with global and building certified totals, plus selected-building measurement, decision and certification histories and leaf names. POST /measurements records a cumulative measurement. POST /decisions certifies or rejects a selected measurement. All endpoints recheck live role/location access before idempotent replay.

UUID commands bind operation, actor and canonical content to the original response. Measurement, decision, certification and command acknowledgment are atomic. Retries cannot create extra certified quantity. No actual-cost posting, invoice or bill is produced.

## Shared client and verification

One Flutter screen opens from selected-location commercial navigation on Android/Windows and macOS/iPhone. Show separate rate tranches, global approved ceiling, global certified total and selected-building cumulative quantity. Entry and decision controls derive from current live records. Failed reads remove records and write controls; acknowledged saves remain explicit if refresh fails. A generation counter rejects late responses after account/role/location changes, including A→B→A. Unchanged retries retain UUIDs within the screen session.

Test mixed original/variation sources and incorporation, cumulative deltas, cross-building caps, stale quotation rejection, reduction guards, permissions, retries and rollback. Flutter widget tests cover forms, source selection, failure/retry and stale responses. Run backend and Flutter suites, analysis and available native debug builds. Windows and physical-device acceptance remain separate observed limitations.

## Boundaries

No RA bill issuance, collections, margin, GST application, retention, corrections/reversals, offline capture, attachments, export or building-budget allocation. These remain explicit follow-ups; example policy values in historic fixtures are not approved financial policy.

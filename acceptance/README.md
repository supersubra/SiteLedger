# SiteLedger first milestone

Use the sibling commercial-cases.json as independent acceptance examples. Each example starts with zero prior postings unless a prior quantity is specified. These are synthetic inputs and expected outputs for development. Business owner review is pending.

## Walk the transactions

1. Save the allowance offline, restart, and reconnect. Resubmit the same client identifier after a lost acknowledgment. Expect one claim, a traceable review by each assigned reviewer, and zero actual cost until Head Office pays. Retry the payment and reconcile the single posting on the project comparison.
2. Route the single-day rental. Its tool reference and rental period follow the payment posting. Even this small rental requires PM review.
3. Select the live order and view both material estimate lines. Raise a numbered site indent for company cable and preserve the initiator and purpose. Try the client panel separately and expect the indent to be blocked. The cable request deliberately exceeds estimate to exercise reporting. For this fixture assume the authorized reviewers accept the request.
4. Apply the process assigned to the project. Stores receives the indent only after its final approval. Link a purchase for any shortage. Import the two delivery challans separately. Inspect the comparison after each import and retry the second import. The purchase link, site receipt and repeated import each add zero incremental project cost. Preserve the original estimate and drill from the variance to both source lines.
5. Track dispatched and acknowledged quantities separately so stores can see material still in transit. A site receipt against the first challan acknowledges 60 m. With both challans dispatched, the site has acknowledged 60 m and 50 m awaits acknowledgment. Confirm the receipt evidence and responsible designation with the site lead.
6. Start the independent billing example with ten PM-certified units. Issue one part bill, check work, tax, retention and net due, then test the remaining certification ceiling. A challan alone supplies zero billable certified quantity.

## Permission examples

| Actor | In-scope action | Expected control |
| --- | --- | --- |
| Technician | Submit own allowance on assigned project | Sending the same queued version twice creates one claim |
| Supervisor and Site Engineer | Review assigned claim in sequence | An out-of-turn decision cannot advance the claim |
| Project Manager | Review routed rental and certify measured work | Certification above available approved quantity fails |
| Head Office | Mark payable, record payment and issue a certified bill | Payment retry creates one posting and a draft bill contributes zero issued value |
| Designated indent reviewer | Decide the current step on an assigned project | A reviewer from a different project's process cannot advance the indent |
| Stores | Act on a fully approved indent | Pending approval keeps the indent out of the actionable stores queue |
| Approved contractor | View own assigned subcontract package | Another contractor's package and employee claims are outside scope |

## Inputs needed for the first integration

The project plan selects offline allowance through payment as the first application workflow. The materials fixture establishes an additional accounting boundary for that implementation. Use one material posting per linked Tally challan line across reports. Confirm how existing material issues map to those lines before enabling both sources.

Head Office and the PM should confirm the overhead allowance and treatment of incurred costs above budget. Head Office should verify the illustrated GST and retention basis. Operations should supply one actual project approval process and its designation assignments. Request a redacted Tally export with stable voucher and line identifiers, an amended or cancelled challan, and a partial delivery before choosing import keys or correction rules. The example keys and approval designations are illustrative.

## Commercial baseline acceptance — implemented 2 December 2026

Use a synthetic project with a two- or three-level work breakdown and a PM assignment. These steps exercise the online commercial workflow; they do not issue an invoice or enforce a spending ceiling.

1. Head Office saves, submits and approves an original leaf line of 100 m at ₹80/m. Expect ₹8,000 before GST. Confirm parents cannot carry commercial rates.
2. Assigned PM proposes 20 m extra at ₹90/m. Until Head Office approves, entitlement remains ₹8,000. After final approval, expect separate rate tranches totaling ₹9,800.
3. Head Office prepares a revision incorporating that approved variation. Approve it and confirm entitlement is still ₹9,800, with the variation counted once. The predecessor is Superseded and still shows its original quantity/rate.
4. Prepare competing revisions against the same active predecessor. Approve one and verify the other's approval fails with a stale-base conflict. Refresh and restart from the current approved quotation.
5. Reduce the original 100 m line to 90 m in a new revision. Expect its original history to remain 100 m. Increasing that last approved 90 m back to 95 m requires a separate approved variation.
6. Revoke the PM's project assignment while their session is active. Refresh/propose must fail. A contractor with a stale employee assignment must still be denied all project-wide commercial records.
7. Retry creation using the same UUID/content after a lost acknowledgment, and retry decisions. Expect one snapshot and one audit event for each action. Changing content with the same UUID must conflict.
8. Initialize an old ledger containing a paid claim, approve/revise a quotation, then retry the old claim/payment. Confirm unchanged serialized details, digest, UUID, version, assignment and exactly one historical cost posting.

The backend commercial/foundation suites cover these invariants. Flutter tests cover entry, exact quantities/rates, revision incorporation, role restrictions, retry content, refresh failure and leaving the screen during a request. Windows and physical-device walkthroughs are still required.

## Employee dashboard acceptance

- Sign in with each employee role on a project containing claims at different review stages. Confirm only the current role's actionable claims enter **Needs my decision**; Head Office's **Ready for payment** includes Payable claims, not merely Approved claims.
- Change project/building and account. Counts and filters must follow the new selection. Revoke the selected assignment while signed in and refresh; a fallback location must not inherit the previous filter.
- Save an allowance locally without syncing. Confirm it changes only the separate device queue count. Paid/submitted totals must remain based on acknowledged server records.
- Fail refresh or revoke access. Hide previously loaded server totals and claim data; retain unsent owner-partitioned claims on the device.
- At phone width, verify all summary text and filter chips remain accessible. A contractor must continue to see only its separate assigned-package screen.

## Expense workflow acceptance — implemented 2 December 2026

Use [expense workflow](../docs/expense-handling.md) for the API and current boundaries. Automated checks cover these examples; device acceptance requires a reachable shared service.

1. Technician ordinary claims at ₹10,000 finish operational review at Site Engineer; ₹10,000.01 also requires PM. A ₹500 Tool rental always requires PM. Supervisor-originated claims begin at Site Engineer and cannot be self-approved.
2. Return a claim with a reason after one approval. Correct its amount/receipt through the offline queue. Expect a new cycle, the same EXP number, preserved original snapshot/receipt/reason and fresh review. Retry the correction after acknowledgment loss and expect no third cycle.
3. Reject with a reason and attempt cancellation/resubmission; both fail. Cancel an open unpaid own claim and verify terminal status. Paid claims resist cancellation.
4. Pay a petty purchase and confirm one Material posting and no change in Site overhead. Other cannot become Payable until Head Office selects a cost head. Retry payment and expect one posting.
5. Capture a receipt on Android/iPhone, save offline, reconnect or resume, and verify automatic sync. On failed sync, restart/sign in and retry the same UUID. Switch accounts and verify the other account cannot send or display that queue.

Windows and physical-device camera/permission/reconnect acceptance remain outstanding; simulator/native build results are recorded in pending_works.md. Financial policy decisions and the wider material/billing fixtures remain open.

## Attendance and daily notes acceptance — 2 December 2026

1. Configure a leaf work item, assigned employee and Head Office rate effective 2026-12-01 at 80000 paise per eight-hour day. Record 360 minutes. Expect an immutable attendance snapshot and exactly one Direct labor posting of 60000 paise. Retry the same UUID and expect the same record and no second posting.
2. Add a later effective-dated rate, then retry/read the first entry. Its saved rate and amount remain unchanged. New entries select the latest rate effective on their work date; missing or fractional-paise valuation fails without a posting.
3. Submit the same employee/date/location/work-item/work-area with a different UUID. Expect a duplicate conflict. Allocate distinct work areas and verify aggregate employee time across buildings/projects cannot exceed 1440 minutes in one date.
4. Technician enters a daily note and reads personal attendance. Another technician's notes/attendance stay hidden. Supervisors/engineers/PM read their assigned location, and Head Office sees all locations. Full rate history is Head Office only. Contractor access fails even with a stale project assignment.
5. Revoke an assignment under an active token. Operations refresh and writes fail. Flutter removes unavailable live records and entry options. Fail a write response and retry unchanged content; the UUID remains stable. A successful save followed by failed refresh still says the record was saved.
6. Walk this screen on Windows/Android delivery devices and Mac/iPhone test clients against the same service. Confirm narrow-screen scrolling, dated rates, work-item selection and persisted records after reopening. Native builds alone do not complete this acceptance step.

This increment does not settle wages, edit/void records, capture attendance offline or include Direct labor in the existing paid Site overhead comparison. See [workflow and limits](../docs/attendance-daily-notes.md).

## Material request and reconciliation acceptance — 2 December 2026

This bounded online pilot registers **external source records manually**. It does not import a production Tally file or replace stock/purchase accounting. See [material workflow](../docs/material-requests.md) for supported fields and limits.

1. Head Office configures leaf work items and creates CABLE-DEMO: Company, 100 m, ₹8,000; PANEL-DEMO: Client, 2 Nos, zero company cost. Configure the project route Site Engineer → PM. Submit a 110 m cable request with purpose. Client panel submission must fail.
2. Confirm the request has a server-generated MAT number and saved route. PM cannot decide before Site Engineer; the initiator cannot approve their own step. Pending requests cannot be dispatched. Change the project's route and confirm the original request retains its snapshot. Revoke a reviewer's assignment under their active token and verify their decision/read fails.
3. Approve the two saved steps. Head Office registers DEMO-DC1-1: 60 m, ₹4,800, and DEMO-DC2-1: 50 m, ₹4,250 with external dates and an optional purchase reference. Retry the second source. Expect exactly two Material postings totaling ₹9,050, unchanged 100 m/₹8,000 estimate, 10 m over quantity and ₹1,050 cost variance. No customer bill is created.
4. Acknowledge 60 m against the first dispatch with date and evidence. Expect 60 m received and 50 m awaiting acknowledgment. Issue part of that acknowledged stock to the saved leaf/work area. Receipts, linked issues and purchase references each add zero incremental cost. Reject excess receipt/issue quantities and cross-location source IDs.
5. Fail a submission response, then retry unchanged form content. Expect the same UUID and one transaction. Fail refresh after a successful save: the client still reports saved while hiding unavailable live records. Switch location/account while a response is pending and confirm the prior location never replaces the new screen's data.
6. Repeat on Windows/Android delivery clients and macOS/iPhone test clients against the same service. Check source drill-down, phone scrolling and records after reopening. Native builds alone do not complete these device steps.

Corrections/reversals, real Tally key/cancellation handling, source item/order imports, stock/shortage purchase lifecycle, separate stores permissions, offline operational capture and report exports remain explicit follow-ups. Do not count the same purchase once through an expense and again as an independent challan source; cross-system matching awaits the agreed accounting mapping.


## Tool custody and hire acceptance — 2 December 2026

1. Head Office registers an owned megger with zero rental rate and a rented scaffold with vendor and reference daily rate of 50000 paise. Issue the scaffold to an assigned Technician. A second open issue, including at another building, must fail. Revoke the recorder's assignment under their active token and verify reads/writes fail.
2. Return the tool with date and condition, then reissue it. A new issue before the earlier return fails; same-day handover is allowed. Return an owned megger as Damaged/Lost: a note is required and no automatic financial posting is created.
3. As Supervisor, prepare a two-day scaffold charge of 75000 paise with an agreement note. Expect 75000, not an automatically computed 100000. Periods outside custody or overlapping existing coverage fail. An open hire charge cannot cover future days, and return cannot predate recorded charge coverage.
4. Attach a receipt to the draft and submit a linked Tool rental claim. A second claim or overlapping draft fails. Site Engineer and PM approve, Head Office marks payable and pays. Retry payment and verify exactly one 75000-paise Site overhead posting. Custody/draft actions create no postings.
5. Return a linked claim for clearer evidence. Correct particulars/receipt through Claims. The original charge identity and total/period/tool/vendor stay fixed in the queue and server. Cancellation/rejection does not release the reserved draft period.
6. Simulate a lost acknowledgment and retry unchanged content. Expect one saved record and the same UUID. Fail refresh after an acknowledged save: expect saved status and unavailable live records. Change account/location with a request pending and verify no old records replace the new scope.
7. Repeat using Windows/Android delivery devices and macOS/iPhone test clients against one reachable service. Exercise file receipts, scrolling, reopening and review/payment. Compilation alone does not complete this walkthrough.

See [tool workflow and limits](../docs/tools-hire.md). Avoid duplicate entry through legacy manual rental expenses. Automatic hire-day/proration pricing, draft/master amendments, rental request approvals, offline tool capture and physical-device/Windows acceptance remain open.


## Subcontract measurement and settlement acceptance — 2 December 2026

See [workflow/API and boundaries](../docs/subcontracts.md). Use a contractor company with an exact leaf grant and an authorized PM distinct from the measuring account.

1. Head Office agrees 100 m at ₹25/m for that company, leaf and building. Record quantity `100000` and rate `2500`. Duplicate agreements for the same scope, parent packages, unknown companies and invalid integer values must fail.
2. Supervisor measures cumulative 40 m. A second pending measurement must fail. PM certifies, yielding one 40000-thousandth/100000-paise Subcontract labor posting. Confirm the agreement/rate, recorder, PM and UTC audit snapshots remain readable.
3. Record cumulative 100 m. Certification applies only the remaining 60 m and ₹1,500. Expect two source postings totaling ₹2,500, with no customer bill. A repeated/lower cumulative quantity or quantity above the agreed 100 m must fail. A rejected measurement creates no cost and can be replaced; its reason/history stays readable. PM cannot decide their own measurement.
4. Head Office matches an invoice to the first ₹1,000 certification and records a full ₹1,000 settlement. Retry commands with the same UUID: get original acknowledgments and no duplicates. A different key cannot invoice the same certificate, reuse that company's invoice reference or pay the invoice again. Partial/different amounts and payment dates before invoice dates must fail. Invoice and payment add zero cost postings.
5. Give another company access to the same leaf and the first company access only to a parent of another leaf. Each contractor reads only their company and exact granted node. Revoke the grant under the active session, refresh and confirm the financial screen clears unavailable data. Stale employee assignments must not turn contractor accounts into staff readers/writers.
6. Force posting failure during certification. Confirm no decision, certification, posting or command acknowledgment survives; retry after removing failure succeeds once. Fail a response and retry unchanged form contents. Fail refresh after an acknowledged save and confirm saved status remains while live records clear. Switch account/location with pending responses, including A→B→A, and confirm stale data cannot reappear.
7. Walk staff and contractor navigation on Windows/Android delivery targets and macOS/iPhone test targets against one reachable service. Check scrolling, exact-package selection, invoice/payment history and reopening. Automated tests/native builds do not complete this device acceptance.

Invoice files, multi-certificate invoices, amendments/reversals, GST, retention, deductions, partial payment and rounding require future extensions. The existing comparison still covers only paid Site overhead.

## Combined actual-cost report

Use one building with a ₹4,800 material dispatch, ₹600 attendance cost, ₹1,000 subcontract certification and a ₹1,200 paid allowance. Open **Actual cost report** as an assigned PM. Expect four postings totaling ₹7,600. Retry dispatch registration and allowance payment, then invoice and settle the subcontract. The report still shows ₹7,600.

Filter by the measured/work date and the shared leaf for attendance and certification. Expect ₹1,600 if both entries share that date and leaf. Expand each posting and confirm its source identifier. Switch to an empty building in the same project. Expect zero actuals and the same project quotation values. Incorporate an approved variation into an approved revision and confirm entitlement counts it once.

Revoke the PM's project assignment while signed in and refresh. The report clears the actuals, quotation values and posting details. A contractor continues to use the existing exact-package screen. Repeat the report walkthrough on the delivery devices as part of shared-service acceptance.

## Customer measurement and certification — 2 December 2026

Use [workflow and API](../docs/customer-measurements.md). This increment stops at immutable pre-tax certification; the historical bill example above still depends on financial policies and bill implementation.

1. Approve 100 m at ₹80/m on a leaf. As Head Office, record cumulative 40 m in Main. PM certifies: expect a 40 m/₹3,200 certificate, unchanged actual-cost postings and no issued bill. Record cumulative 60 m; certify only the additional 20 m/₹1,600. Duplicate/lower quantities and a second pending measurement in Main fail.
2. With Main certified at 60 m, attempt Annex cumulative 50 m; it fails the project ceiling. Record/certify 40 m there. If competing pending measurements initially fit independently but together exceed the ceiling, only the fitting certification succeeds; the other can be rejected and replaced. Inspect building histories and global certified totals separately.
3. Approve an extra 20 m variation at ₹90/m. Select that separate tranche and certify 10 m for ₹900. Incorporate the variation into a revision: certified totals remain 10 m against the same variation identity, with no duplicated allowance. A fresh cumulative 20 m certifies only its final 10 m.
4. Record a measurement then approve a new quotation revision. Certification of the old source must fail; reject with a reason and remeasure. Certificates issued before rate changes retain their old quotation ID, rate and value. Prepare a reducing draft before more certification, then attempt approval below the now-certified project total; approval fails and preserves the prior active quotation.
5. PM cannot decide their own measurement; Head Office can record but cannot certify. Technicians and contractors remain denied, including a contractor with stale employee assignments. Supervisor and Site Engineer access is quantity-only through the field stages below. Revoke PM access under an active token: reads, writes and retries fail.
6. Retry unchanged UUID/content after acknowledgment loss and after service initialization. Expect the original snapshot and one certificate. Changed content/actor/operation with that UUID conflicts. Force certification/command storage failure: no decision or certificate survives. Reject missing reasons and fractional-paise values; permit zero-rate customer lines.
7. Fail refresh after an acknowledged save: saved status remains but live records/write controls clear. Switch account or location with read/write responses pending, including A→B→A, and confirm stale records never reappear. Exercise narrow-screen scrolling and separate original/variation selection on Windows/Android and macOS/iPhone against one shared service.


## Quantity-only field measurements — 2 December 2026

1. Approve 100 m at ₹80/m. As an assigned Supervisor, capture cumulative 40 m in Main against that exact approved original tranche. Inspect the screen and API responses: source identity, quantities and audit history are present; rates, amounts and GST are absent. Retry the unchanged UUID and expect the same quantity-only acknowledgment. Technician and contractor access fails.
2. Before Engineer submission, try another capture and Head Office/PM direct entry against the same building/tranche. Both fail. Engineer inspects the saved reference, note, source and quantities and submits. Expect one linked Pending commercial measurement and no certification or actual cost. The Engineer response and subsequent field history still contain no prices.
3. PM inspects the saved commercial snapshot and certifies 40 m/₹3,200. Both field roles see certified quantities without values; Head Office/PM retain financial history. Capture cumulative 60 m and repeat: the next certificate is only 20 m/₹1,600. The original Head Office/PM entry path remains usable.
4. Engineer rejection requires a reason and permits a replacement capture. A PM rejection of a Submitted capture's linked measurement also permits replacement. Neither immutable capture nor check can be edited. A PM cannot decide a record they captured or checked before changing roles.
5. Change the approved quotation between capture and submission: Submit fails, while Reject remains available. Race submissions/certifications in Main and Annex: global certified quantity never exceeds the approved ceiling. Verify separate variation identity survives incorporation into a revision.
6. Revoke assignments under active tokens, then read/write/replay: access fails. Simulate acknowledgment loss, failed post-save refresh and A→B→A account/location changes: retries do not duplicate submission, acknowledged saves remain identified and stale responses cannot restore old data. Force command/check insertion failure and verify no partial linked commercial measurement survives.
7. Exercise narrow layouts, navigation and history on Windows/Android delivery devices and macOS/iPhone test clients against one shared service. Native compilation and automated tests do not complete physical-device or shared-service acceptance.

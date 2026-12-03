# SiteLedger mobile and desktop work plan

**Assessment date — 1 December 2026.** Use Android for work recorded where it happens. Give Windows and Mac users the same office functions. Use one set of accounts, one project breakdown and one backend for all three. For example, a technician can submit a receipt on Android, a supervisor can approve it on site, accounts can record payment on a Mac, and a manager on Windows should see the same expense counted once.

Windows and Android are the Coimbatore client’s delivery targets. macOS and iPhone are development and testing targets. Test the same office workflow on both desktops and the same field workflow on both phones. Device placement below is a recommendation about where each job is easiest. A user's role and project assignment determine what they can actually do.

## 1. Which work belongs where?

| Work and responsible user | Android phone or tablet | Windows and macOS desktop |
|---|---|---|
| Project setup — Head Office | Select an assigned project, building and work item. Show cached choices and their last update. | Create customers, sites, buildings, orders, employees, contractor agreements and tools. Assign people. Set up work packages with two or three levels of detail. |
| Estimates, quotations and changes — Head Office and Project Manager | Read the current approved allowance for a work item. Let the PM review a proposed change on site when supporting details are visible. | Prepare and revise quotation lines, quantities, rates and GST. Compare versions. Route extra work through the PM and then Head Office. Preserve the approved terms used by earlier bills. |
| Expenses — technician and other eligible field staff | Primary entry for allowances, stay rent, travel, tool rental, petty purchases and other expenses. Add receipt photos or PDFs, save offline, track payment and correct returned claims. | Inspect the claim beside its documents and approval history. Filter work queues by project, reviewer and status. |
| Expense decisions — supervisor, engineer, PM and accounts | Give field reviewers an online queue for assigned decisions, including return or rejection with reasons. Show the claimant the next reviewer. | Support the same authorized approvals. Give Head Office the payment queue, date and reference entry, and access to the resulting job-cost entry. |
| Daily records — site team | Enter daily notes and attendance where the work happened. Select employee, hours, building and work item. | Review and enter attendance and material issues, check allocations and trace labor cost to the employee rate for that day. |
| Materials — site team, designated reviewers and stores | Request company-supplied material, state purpose, follow approvals and acknowledge quantities received. Record field issues where the project uses them. | Maintain estimated quantities and client/company supply responsibility. Route approved requests to stores, link shortage purchases, import Tally delivery challans and reconcile dispatch, receipt, issues and cost. |
| Equipment — supervisor and engineer | Issue and return tools against the holder and building, record condition and request hire. See tools still out. | Maintain owned/rented inventory, vendors and rates. Review accrued rent, open hires and linked rental claims. |
| Subcontracts — contractor and project team | Contractor sees only assigned packages, their measurements and payment status. Site staff record measured quantities. | Manage package assignments, agreed rates, certified cost, invoices and settlement. Keep subcontract costs separate from employee expenses. |
| Completed work — supervisor, engineer and PM | Supervisor records measured work. Engineer checks and submits it. PM can inspect evidence and certify online with the remaining quantity visible. | PM reviews previous, current and cumulative quantities side by side and certifies. Office staff can trace each billed quantity back to certification. |
| Customer billing and collections — Head Office | Show authorized staff certified, billed and outstanding status on their projects. | Prepare, preview and issue numbered running account (part) bills. Calculate GST and retention, record client receipts and reconcile previous and current bills. |
| Cost control and dashboards — field leads, PM and Head Office | Role-specific home screen with pending work and simple read-only cost cards for assigned projects. | Cross-project dashboard, quotation versus actual drill-down, remaining spend/bill balances, overruns, both margin measures and filtered print-ready reports. |

**Connectivity rule.** Prioritize offline expense entry for technicians and supervisors. Make queued records distinguishable from submitted claims. Keep approvals, variations, payments, certification and bill issue online so two devices cannot authorize against the same stale balance. Offline measurements or stores transactions would be a separate extension.

## 2. What the existing mobile app actually covers

This is a source and test review. Device behavior, signed installers and deployment were not verified in this review. “Implemented” below means there are client and service paths for the described action. A sample transaction in the acceptance folder documents intended behavior and is not proof of a working screen.

| Area | Evidence in the current project | Work still required |
|---|---|---|
| Identity and project selection | One demo sign-in screen offers Technician, Supervisor, Site Engineer, PM and Head Office. CityCare and Block A are fixed in code. | Individual accounts, multiple projects/buildings, project-scoped queues, contractor package access and separate role dashboards. |
| Mobile claim entry | Technician can select Daily, Food or Conveyance allowance, enter date, days, rate and particulars, and pick one PDF/JPEG/PNG up to 2 MiB. All three choices are subtypes of one expense category. | Five other expense categories, supervisor-originated claims, tax and allocation fields, multiple particulars/attachments, camera capture and editable drafts. |
| Offline operation | Following online sign-in, saving writes the payload and receipt to SQLite. A “Waiting to sync” entry remains until the user presses “Sync saved claims” and the server acknowledges it. The outbox test covers reopening the database and retrying after a lost acknowledgment. | Reconnect-triggered sync, cached assignment choices, reopening the app offline under the right account, visible recovery options and isolation by individual user. The current queue owner is the service address plus demo role. |
| Review and payment | A submitted technician allowance routes to Supervisor and Site Engineer, adding PM above ₹10,000. Head Office marks payable and records payment date/reference. The claim displays status, action history and a receipt download. A retry is covered by the backend payment test. | Return, reject, mandatory remarks, edit/resubmit, unpaid cancellation, self-step handling and routing all rentals to PM. Build a dedicated office queue. |
| Job costs and reporting | Payment creates a Site overhead posting. The comparison endpoint returns a posting count and total against a fixed zero quotation for that head. | Approved quotation and variation data, spending controls, all cost sources, filters, line-level variance, billing balances and exports. |
| Site work, stores and billing | The screen and API contain no workflow for daily notes, attendance, materials, tools, contractor packages, measurement certification or customer bills. | Implement the operational workflows and reporting dependencies in section 3. |
| Platform delivery | Android and Windows runner projects are present. The progress note reports an Android debug build. Its named APK was absent at the documented path during review. The Flutter UI is one scrolling screen shared by roles and devices. No macOS runner directory was present. | Reproduce the Android build, verify Windows on Windows, add the macOS target, and test native storage, receipt access, networking and printing on each relevant platform. Build the office layout for both desktops. |

**Coverage in business terms.** Of the three core business goals, expense reimbursement has one usable pilot path in code. Cost comparison has one summary figure. Certification and customer billing still need their first end-to-end implementation. The progress note describes automatic sync and camera selection more broadly than the code supports. The current UI has an explicit sync button and a file picker.

## 3. Work to do, in delivery order

### 1. Agree the financial rules and expected examples

- [ ] Head Office and PM decide how overhead is budgeted, which actions must stop at the approved ceiling, and how an already-incurred excess is recorded and escalated. The allowance pilot posts against a zero overhead budget.
- [ ] Accounts signs off on GST, rounding, retention, allocation across buildings and both margin calculations. Operations confirms reviewer assignments, self-step handling, and how rental days and partial months are charged.
- [ ] Stores supplies a redacted Tally export with stable voucher/line IDs, a partial dispatch and a correction. Agree when an issue and a challan represent the same cost.
- **Acceptance:** The business owners approve expected results for an allowance, a rental, a material delivery and a part bill. Record unresolved policy choices alongside those examples.

### 2. Establish shared identity, project setup and desktop delivery

- [ ] Replace demo role selection and fixed project constants with individual accounts, role assignments and project/building selectors. Scope contractor access to assigned packages. Enforce the same access for files, reports and exports.
- [ ] Build the desktop masters, two- and three-level work breakdowns, original quotation, revision history and PM → Head Office variation approvals. Preserve historical quantities and rates.
- [ ] Add the macOS runner and test signing, network access, database opening and file picking. Verify the Windows runner on Windows. Introduce phone navigation and a keyboard-friendly desktop layout.
- **Acceptance:** On Android, Windows and Mac, a user sees the same assigned job. Another project's records and attachments are inaccessible. An approved quotation revision preserves the prior version.

### 3. Complete expenses from field entry to payment

- [ ] Extend the existing allowance flow to all six claim types, with the relevant employee, period, vendor, GST, job allocation and evidence. Include stay dates/place, tool and hire period, and a required note for Other.
- [ ] Separate editable local drafts from submitted versions. Add camera/file capture, automatic reconnect sync, manual retry and failure feedback. Preserve pending work across restart and session expiry.
- [ ] Implement returns, resubmissions, rejection and cancellation with history. Add online queues, self-step handling, and the rental exception. Post each paid allocation once to its proper cost head.
- **Acceptance:** Three days at ₹400 produce one ₹1,200 overhead posting after payment, including after a lost acknowledgment. Ordinary claims of ₹10,000 and ₹10,000.01 take the correct different routes. A ₹500 rental requires PM review. A returned claim retains its original decisions after resubmission.

### 4. Deliver material, labor, tool and subcontract costs

- [ ] Add site notes, employee attendance and material issue forms. Preserve rates used on the entry date. Six hours at ₹800 per eight-hour day should post ₹600.
- [ ] Add tool issue/return, condition, one active holder, rental accrual and one draft rental claim per chargeable period. Record owned-tool damage as a note.
- [ ] Build the supplemental material-request and stores workflow from the field expenditure requirements. Support supply responsibility, numbered requests, configurable approvals, shortage purchases, partial challans, site acknowledgments, corrections and drill-down to the source.
- [x] Add restricted contractor views, measured subcontract work, certification at agreed cost rates and invoice/payment matching. Preserve separate client billing rates. Online pilot uses immutable agreements, cumulative measurements, PM certification and exact full settlement; amendments, invoice files and tax/retention/partial-payment policies remain follow-ups. See [workflow](docs/subcontracts.md).
- **Acceptance:** The fixture's two cable dispatches total 110 m and ₹9,050 against a 100 m, ₹8,000 estimate. A 60 m receipt leaves 50 m awaiting acknowledgment. Reimporting the challan leaves two cost postings; the client-supplied panel request is blocked. Neither a delivery nor a contractor settlement creates client-billable work by itself.

### 5. Deliver comparison, spending controls and dashboards

The online [actual cost report](docs/cost-report.md) combines source postings, filters building actuals and displays project quotation entitlement. Spending controls, allocated variance, bill balances and print remain open.

- [ ] Calculate quoted, quoted plus approved variations, actual, variance, issued bill value, available spend and available billing from a shared ledger. Include Material, Direct labor, Subcontract labor and Site overhead.
- [ ] Add building, work-breakdown, cost-head and date filters. Handle zero budgets and mixed units. Show the source transactions behind each total. Apply the agreed spending ceiling at the transaction that consumes it.
- [ ] Deliver read-only mobile cards and a desktop comparison with print/PDF output. Give each role its work queue. Connect certified progress, billing and margin indicators as stage 6 becomes available.
- **Acceptance:** Phone, Windows, Mac and print agree for the same filters. Below 90% of original quote shows Within limit, 90–100% inclusive shows Near limit, and above 100% shows Overrun. An approved variation increases available spend once while keeping the original quote visible.

### 6. Measure completed work, issue part bills and collect payments

- [ ] Capture building, work item, unit and measured quantity on site. Engineer submits; PM certifies against approved quantity plus approved changes. Calculate progress from certified quantity, with amount-weighted parent totals.
- [ ] Give Head Office a bill preview with previous, current and cumulative quantities and amounts. Reserve certified quantities once, number bills per project, preserve rates/taxes, apply retention and record collection references.
- [ ] Complete the project control panel for contract value, approved changes, certification, billed gross, retention held, cash collected, cost, billed margin and cash margin.
- **Acceptance:** With 400 units approved and 10 certified, another 391 fails until the necessary variation receives both approvals. Uncertified work cannot be issued. Under the proposed example, 10 units at ₹1,150 yield ₹11,500 work value, ₹2,070 GST, ₹575 retention and ₹12,995 due. Two users attempting to bill the same units cannot issue them twice.

### 7. Package client releases and validate Apple test builds

- [ ] Prepare a shared deployed service, versioned database migrations, private attachment storage, account provisioning, backups and a tested restore. Keep demo credentials and data in the demo environment.
- [ ] Produce a signed Android package and Windows installer for the client. Maintain installable Mac and iPhone development builds for testing. Verify install, update, login, receipt access, keyboard/touch layouts and both desktop print paths. Exercise offline loss/recovery on a physical Android device.
- [ ] Run one real-world pilot with a field lead, PM and accounts using an approved test dataset. Reconcile one expense cycle and one billing period against agreed manual figures. Record exact builds, remaining limitations and support ownership.
- **Acceptance:** A phone-originated claim can be approved and paid from the desktops and reconciles once on all three. A measured job can be certified, billed, printed, collected and restored with its history and documents.

## Implementation update — 1 December 2026

The first platform increment adds the macOS runner to the existing allowance pilot. The debug build compiled, the native macOS queue test ran, and the existing two backend and two Flutter tests passed. The native test reopens the app database and checks receipt persistence through a failed acknowledgment and a successful retry. The three-device allowance walkthrough, individual identities and project selection remain open. Stage 1 accounting choices still require business-owner input.

### Individual account and iPhone increment

The service now issues sessions for individually provisioned accounts, exposes assigned project/building choices and checks scope on claims, receipts, approvals and cost totals. The Flutter form uses the selected location and partitions queued receipts by signed-in account. The original role accounts remain available for synthetic demo data. The iPhone runner shares the mobile implementation and passed the native offline queue test on an iPhone 17 simulator. Physical iPhone signing and Windows acceptance remain open.

### Customer, contractor and work-breakdown increment

Head Office now creates customer and contractor masters, links project customers, defines two-/three-level work breakdowns, and grants exact package nodes to provisioned contractor accounts in the shared Flutter client. Contractor sign-in has a separate restricted package view; legacy employee assignments cannot broaden its scope. Project names, historical claim digests and offline queue payloads remain intact. All 16 backend and 11 Flutter tests pass, and Flutter analysis reports no issues. Android, macOS and iPhone simulator debug builds compiled. Quotation revisions/rates, employee role dashboards, operational cost sources and customer billing remain open; this is not full stage-2 or release acceptance.

### Commercial baseline increment — 2 December 2026

Head Office now creates immutable original quotations and revisions with historical leaf quantities/rates. Assigned PM accounts propose extra work for final Head Office approval. Approved variation tranches can be incorporated explicitly; current entitlement counts each once. Original quantities may be reduced, while increases/new work require approved variations. All 24 backend and 18 Flutter tests pass, and Flutter analysis is clean for the commercial increment. Android, macOS and iPhone simulator debug builds succeeded for the combined commercial/dashboard increment. GST remains metadata; financial gates and issued billing/certification are not implemented. See [commercial workflow](docs/commercial-baseline.md).

### Employee dashboard increment — 2 December 2026

Employee home cards now summarize the selected project's/building's implemented claims for each role. Review/payment filters use the same current reviewer and state as the existing service decisions. Local unsynced claims remain separate from acknowledged records; account/location switches and revoked-location fallback reset filters. Failed refresh displays unavailable live totals. All 25 Flutter tests pass and analysis is clean. These dashboards do not yet cover unimplemented daily records, stores, certification or billing workflows.

## 4. Evidence and limits of the original assessment

- [Assignment prompt](SiteLedger%20-%20Assignment%20Prompt.docx) and [implementation plan](SiteLedger-Implementation-Plan.md) define workflows, platform intent and commercial rules.
- [Pilot README](README.md) and [progress note](PROJECT_PROGRESS.md) record setup, historical build information and milestones.
- [Flutter screen](client/lib/main.dart), [local queue and API client](client/lib/ledger.dart) and [backend routes](backend/app.py) establish the current code paths.
- [Backend workflow tests](backend/test_workflow.py), [queue test](client/test/outbox_test.dart) and [widget test](client/test/widget_test.dart) cover specific assertions. The widget test checks demo sign-in. These tests were inspected, not run during this assessment.
- [Acceptance examples](acceptance/commercial-cases.json) and [acceptance notes](acceptance/README.md) supply expected values for material control and part billing as well as the allowance pilot. Their wider scenarios still need implementation and device testing.


## Material workflow implementation update — 2 December 2026

The bounded online material pilot now adds company/client estimates, explicitly configured project designation routes, numbered requests and sequential decisions, externally recorded dispatch links, dated partial site acknowledgments, linked stock issues and source-level estimate reconciliation. Dispatch is the sole Material cost source in this workflow; purchase references, receipts and linked issues add zero incremental cost. The selected-location screen is shared across all Flutter native targets. See [workflow and limits](docs/material-requests.md) and the current [handoff](pending_works.md).

The wider stage-4 material checkbox remains open: real Tally ingestion/corrections require redacted stable-key examples, imported item/order/process masters and stock/shortage purchasing remain integrations, and physical-device/Windows acceptance is outstanding. This pilot does not complete combined-cost comparison, customer/period report filtering, billing or production delivery.


## Customer certification pilot update — 2 December 2026

[Customer measurements and PM certification](docs/customer-measurements.md) adds online cumulative building measurements, independent PM decisions, immutable customer rate/value snapshots and a project-wide approved quantity ceiling across buildings. Approved variation tranches remain distinct through quotation incorporation. Quotation revisions cannot reduce a line below certified work. This pilot preserves commercial access for Head Office/assigned PMs; the broader field quantity-only capture and engineer-submission flow in stage 6 remains open. Bills, financial policy calculations, collections, progress aggregation and control-panel billing/margin indicators remain follow-ups. See [handoff](pending_works.md) for current verification; earlier milestone coverage tables are historical.

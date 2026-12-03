# Material requests, external dispatch links and site reconciliation

## Scope and alternatives

The next bounded increment implements the material fixture in acceptance/commercial-cases.json, using the existing FastAPI service and shared Flutter client. The original Field expenditure control.docx says accounting software owns stock, purchasing and challans. An online immutable link-and-reconcile workflow fits that boundary. Extending the expense outbox would mix two distinct accounting sources; building a replacement stores ledger would duplicate the accounting system. Both are deferred. The user explicitly authorized autonomous continuation without approval pauses.

## Records and authority

Head Office creates immutable material estimate lines at a configured-depth project work item and building. Each has an item code/label, unit, quantity in thousandths, amount in paise and Company/Client supply responsibility. Client supply has zero company amount and cannot be requested from company stores. Estimates are independent planning snapshots; they do not change commercial quotations or create customer billable quantities. Imported live order and 5,000-code item masters remain a future integration; existing project setup and manually entered estimate item identifiers support this bounded pilot.

Head Office explicitly configures a project approval route using employee designations. Every request retains that route snapshot. Employees submit numbered company-material requests with purpose; the current designated reviewer approves in sequence or rejects with a reason, with no self approval. Only fully approved requests become dispatchable. Different projects can use different processes. Existing employee accounts and live assignments apply on every read/write; contractors stay excluded even with stale employee assignments. Head Office performs stores linking in this pilot; a separate delegated stores identity awaits account/role administration.

Head Office registers a delivery source already recorded externally, linking its stable synthetic/manual source key, date, quantity, amount and optional shortage-purchase reference to an approved indent. Partial dispatches cannot exceed its approved quantity, but a request can exceed estimate; overruns remain visible without inventing a spending ceiling. One source line creates one Material posting atomically. This is manual source registration, not a production Tally importer. No source key convention is claimed suitable for real Tally exports.

Supervisors, Site Engineers, PM and Head Office acknowledge partial receipts with evidence and record issues against that dispatch and its existing leaf. Receipt totals cannot exceed dispatch; issue totals cannot exceed acknowledged quantity. Receipts, purchase links and issues create zero incremental cost. Independent cost-valued issues are deferred until accounting confirms source equivalence, preventing duplicate expense/challan postings. Technicians see the estimate catalog and their own requests and linked records; broader location reconciliation belongs to other employee roles.

## History, reporting and reliability

Records retain actors, UTC timestamps and immutable submitted content. UUID retries return the original write snapshot; content/owner conflicts fail. Dispatch source keys also reject changed duplicate content. Live authorization precedes replay. Request decisions preserve immutable history despite later route changes. All related inserts and quantity checks use the existing serialized database transaction.

The selected-location screen shows estimates, approvals, dispatch source detail, receipts, issues and reconciliation: estimated/dispatched/received/issued quantities, awaiting acknowledgment, remaining estimate, over-quantity, actual Material amount and cost variance. Material totals stay separate from the existing paid Site overhead comparison. No GST, retention, ownership transfer, customer bill, rounding or budget enforcement is added.

Forms are online and retain submission keys for unchanged retry content during the screen session. Scope changes clear prior choices. Failed refresh clears live records and disables entry; an acknowledged save followed by refresh failure remains reported as saved. The same shared screen serves Windows/Android delivery and macOS/iPhone testing.

## Verification and follow-ups

Verify 100 m/800000 paise cable estimate, 110 m request, dispatches 60 m/480000 and 50 m/425000, duplicate source replay, 60 m receipt and 50 m still awaiting receipt. Expect two postings totaling 905000 paise and 105000 paise variance. Block the client-supplied panel request. Exercise role sequencing, self-approval, assignment revocation, cross-location IDs, strict exact values, posting rollback, receipt/issue overages and stable retries. Run backend and Flutter regressions and available native builds.

Corrections/reversals, stock availability, standalone shortage purchasing, real Tally imports/refresh/cancellation, reusable approved-process masters, item/order imports, report export/customer/period filters, offline capture and combined-cost reporting remain follow-ups. Tool issue/return and hire charges, subcontract measurements/settlement and customer billing are subsequent increments. Financial policies still require Head Office decisions. Windows and physical-device acceptance require their actual toolchains/devices.

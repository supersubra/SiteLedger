# Expense handling increment

The pending-work handoff identifies this as the next bounded increment. The user authorized implementation and verification without approval pauses on 2 December 2026. Work remains local; preserve the existing working tree and staged IDE files.

## Chosen approach and scope

Extend the existing claim workflow, rather than creating separate expense APIs or replacing the allowance/outbox schema. Separate APIs would duplicate routing/payment authority, while a full expense rewrite would increase migration risk for historical paid claims and offline retries. Additive tables preserve submission cycles, decision reasons and authorized cost heads alongside the existing claim record.

Technicians and supervisors create Allowance, Stay rent, Travel, Tool rental, Petty purchase and Other claims. Existing allowance payloads remain valid and retain their serialized digest. The amount is always user-entered positive integer units/days multiplied by integer paise; period metadata does not calculate rental proration. Stay rent records landlord and dates; rentals record a tool reference and dates. Particulars capture the expense purpose and stay place. One PDF/JPEG/PNG receipt, up to 2 MiB, remains required.

## Authority and lifecycle

Technician submissions start at Supervisor, supervisor submissions at Site Engineer. Site Engineer follows Supervisor, with PM required above ₹10,000 and for every Tool rental. The claimant cannot approve their own claim. Current assignments remain authoritative for every read, historical receipt and mutation.

The current reviewer may return or reject with a mandatory reason; Head Office may do so at Approved or Payable. Return permits the owner to correct and submit a fresh cycle. Rejection closes the claim. The owner may cancel an open unpaid claim; Paid, Rejected and Cancelled are terminal. Decisions use an expected version. Existing payment retries remain idempotent and create one posting.

Resubmission uses a new client UUID, the expected claim version and the full replacement payload against the same project/building. Retain immutable submission snapshots, receipt bytes, cycle-specific decisions and reasons. A lost acknowledgment may be retried with the same UUID and payload after the workflow advances. Previous-cycle retries must acknowledge their original UUID without restoring old content.

## Cost heads and deferred financial policy

Allowance and Stay rent post to Site overhead. Travel and Tool rental retain the current pilot Site overhead allocation, recorded explicitly rather than calculating new policies. Petty purchase defaults to Material. Other requires Head Office to select a cost head when marking payable. The existing comparison remains explicitly Site overhead; Material postings must not inflate that figure. GST, retention, overhead budgets, shared-building allocations, rental accrual/proration and spending ceilings remain deferred until the decisions identified in the handoff.

## Client and synchronization

Use the shared Flutter screen and existing SQLite queue. Android/iPhone offer camera capture in addition to file selection; desktop retains file selection. Captures pass the same type/size validation and receipt bytes are durable once saved to the queue. Camera permission strings are declared on iOS.

Corrections use local queue metadata to identify the target claim/version; the transport helper removes metadata and sends the resubmission envelope. Existing queue entries go to the original endpoint unchanged. Never alter an already queued payload in place: an acknowledgment may have been lost after server acceptance.

Connectivity events, application resume and online sign-in trigger a serialized sync attempt. Remember reconnect events received during another UI action. The server request determines reachability and authorization; a network interface alone proves neither. Failure leaves UUIDs, payloads and receipts in SQLite, shows feedback and permits manual retry. Queue ownership remains service address plus account. Sign-out cancels no server transactions and exposes no other account's queue.

## Verification and boundaries

Exercise backend category validation, threshold routing, rental exception, supervisor origin, reasons, stale decisions, terminal states, assignment revocation, immutable cycles and retry compatibility. Exercise client receipt validation, correction payloads, decision dialogs, terminal dashboards and reconnect/account isolation. Run full backend and Flutter suites plus analysis. Build supported native clients with available toolchains, reporting actual observed results separately from physical-device acceptance.

This increment does not implement material/store transactions, tool inventory/accrual, attendance, measurements, customer billing, offline credential restoration, editable local drafts before queuing, multi-attachment claims or production deployment. A camera activity destroyed before saving may require recapture. Real Windows/Android and physical-iPhone walkthroughs remain delivery acceptance work when their hardware/toolchains are unavailable.

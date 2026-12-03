# Expense claims

Technician and Supervisor accounts can record expenses against an assigned project/building, attach one PDF/JPEG/PNG receipt up to 2 MiB, save to the device queue and sync. On Android/iPhone, **Photograph receipt** opens the camera; desktop uses file selection. Receipt bytes are persistent after saving. A capture interrupted before saving may need to be repeated.

Choose Allowance, Stay rent, Travel, Tool rental, Petty purchase or Other. Allowance retains Daily/Food/Conveyance and days × daily rate. Other types use quantity/days × rate; enter the actual payable amount using one unit when appropriate. Period dates describe the claim; the app does not infer inclusive days or prorate months. Stay rent requires landlord/vendor and dates; include place and occupant details in particulars. Tool rental requires tool reference and period. All amounts use integer paise.

## Review and corrections

- Technician → Supervisor → Site Engineer; supervisor-originated claims begin with Site Engineer.
- PM also reviews totals above ₹10,000 and every Tool rental, including a ₹500 rental.
- Head Office marks approved claims payable, then records a payment date and reference. Payment retry posts once.
- The current reviewer may Return or Reject with a reason. Returned claims can be corrected by the owner on the same project/building and saved as a fresh queued submission cycle. Rejected claims stay closed.
- Owners may Cancel an open unpaid claim. Paid, Rejected and Cancelled claims cannot be cancelled or resubmitted.

Expand a claim to inspect its decisions, reasons and previous submission details. The original snapshot and receipt remain available on the server after correction. New approval decisions apply to the new cycle. Project revocation blocks all live operations, including historical receipt reads.

## Reconnect and retry

The signed-in eligible account's queue syncs on reconnect or resume and after a fresh online sign-in; **Sync saved claims** remains available. Connectivity is only a trigger: the request can still fail when Wi-Fi has no service access. Expired sessions, missing assignments or conflicts retain the queued claim and receipt. Sign in again for an expired session; restore project access before retrying a revoked assignment. A rejected/stale queued claim remains saved while independent valid claims can continue syncing. A conflicting correction requires reconciliation with the live claim; do not blindly rewrite the queued UUID or payload because an earlier request may have succeeded.

Queues remain isolated by account and service address. The app does not restore sign-in credentials offline after restart. Already queued payloads are immutable; editable pre-submission local drafts remain future work. Capture and save before leaving the entry screen.

## Posting and API

Allowance, Stay rent, Travel and Tool rental use the pilot Site overhead head. Petty purchase defaults to Material. Head Office explicitly chooses the head for Other while marking payable. The current comparison shows only Site overhead. No GST, retention, rental accrual, shared-building allocation or budget gate is calculated.

`POST /v1/claims` accepts the original allowance fields plus `category`, `vendor`, `period_start`, `period_end` and `tool_reference`. Omitted category preserves legacy Allowance behavior. `POST /v1/claims/{id}/resubmit` accepts `{version, claim: <new full payload with new client_id>}`. `POST /v1/claims/{id}/decision` adds Return, Reject and Cancel, with `reason` required for Return/Reject. Other's Mark payable request includes `cost_head`. `GET /v1/claims/{id}/receipt?cycle=N` retrieves a historical receipt subject to current access. Responses include `cycle`, submission snapshots and cycle/reason audit metadata.

No deployment is included. Use the same reachable test service for all device acceptance participants.

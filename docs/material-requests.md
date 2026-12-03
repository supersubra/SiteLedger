# Material requests and stores reconciliation

This is an online pilot for linking company-material requests to externally recorded dispatches, site receipts and issues. Open **Material requests and stores** from the signed-in selected-location ledger on any supported Flutter client. Accounting software remains the source for stock, purchases and delivery challans; SiteLedger does not issue an invoice or transfer ownership when material is dispatched.

## Setup and workflow

1. Head Office sets up the project work breakdown, then creates material estimates at its configured leaf depth and building. Enter a material identifier, unit, estimated quantity and amount. The same material identifier can have a separate estimate for each leaf allocation. Choose Company or Client supply. Client supply requires zero company cost and cannot enter the company stores request path.
2. Head Office explicitly configures the project's designation approval route. No assumed route is installed. Select designations and arrange their order before saving. A new request snapshots the current process; changing the route affects later requests only.
3. An assigned employee requests company material with its quantity and purpose. The server generates an indent number. The request may exceed estimate; excess remains visible rather than silently raising the estimate. Reviewers decide in the saved sequence. An initiator cannot approve their own request; configure a process that can be completed by other accounts. Rejection requires a reason and is terminal for that request.
4. After final approval, Head Office links a partial or complete external dispatch. Enter a source line key, external dispatch date, quantity, recorded cost and optional shortage-purchase reference. Use stable synthetic keys only for evaluation. Re-registering unchanged source content does not create another dispatch or cost; changing an existing key conflicts. Total dispatch cannot exceed approved request quantity.
5. A Supervisor, Site Engineer, PM or Head Office records a partial receipt with dated acknowledgment evidence. Total receipts cannot exceed dispatched quantity. Issue entries consume acknowledged quantity on that same dispatch and work item, retaining work area and purpose. Total issues cannot exceed received quantity. Receipt evidence is text in this pilot; file attachments are not implemented.
6. Review source records and estimate reconciliation. The two cable dispatches in the acceptance fixture total 110 m and ₹9,050 against 100 m and ₹8,000 estimated. Receiving 60 m leaves 50 m awaiting acknowledgment. Expect ₹1,050 over estimated cost, 10 m over quantity and exactly two Material postings.

## Cost boundary and access

Only dispatch registration creates Material cost here. Its source and posting commit atomically. Purchase references, receipts and linked issues add zero cost. Independent valued issues are intentionally unavailable until accounting confirms how legacy issues and challans map to one expenditure. Do not register a purchase as an expense claim and then register its full challan cost as a new independent expenditure: cross-system matching is not yet implemented.

Material reconciliation is separate from the existing paid Site overhead comparison. Dispatch does not certify work, consume billing entitlement, issue customer bills or change an approved quotation. No GST, retention, overhead allocation or budget ceiling is inferred. Enter exact quantities to three decimal places and rupees to two; values are stored as integer thousandths and paise without rounding.

Head Office maintains estimates/routes and performs stores linking. All employee roles can create assigned-location requests. Designated reviewers can decide only their current step under live assignments. Supervisors/engineers/PM/Head Office read location reconciliation and record receipts/issues. Technicians see the estimate catalog and their own requests and related records, without location cost totals. Contractors are excluded even with stale employee assignments. Revocation applies to active sessions and write retries.

## API

All routes are under `/v1/materials`, using the normal bearer session. `GET /v1/materials?project=...&building=...` returns `packages`, `estimates`, current `route`, `requests`, `dispatches`, `receipts`, `issues` and per-estimate `summary`. Records include immutable creator/time information. Requests include saved routing, decision history and current status.

Every POST has a `client_id` UUID. Unchanged retries by the same account return the saved snapshot. Reusing that UUID for different content or another account conflicts. Scope is checked before replay. The client preserves UUID/content for unchanged submissions during the screen session; these operational forms do not use the offline expense queue. An acknowledged save with a failed refresh still reports saved; refresh failure clears live records and disables entry.

| POST suffix | Additional payload fields |
| --- | --- |
| `/estimates` | `project`, `building`, `package_id`, `item`, `unit`, `supply`, `quantity_milli`, `amount_paise` |
| `/routes` | `project`, `building`, `roles` |
| `/requests` | `project`, `building`, `estimate_id`, `quantity_milli`, `purpose` |
| `/requests/{id}/decisions` | `decision` (`Approve`/`Reject`), `reason` |
| `/dispatches` | `project`, `building`, `request_id`, `source_key`, `quantity_milli`, `amount_paise`, `dispatch_date`, `purchase_reference` |
| `/receipts` | `project`, `building`, `dispatch_id`, `quantity_milli`, `receipt_date`, `evidence` |
| `/issues` | `project`, `building`, `dispatch_id`, `quantity_milli`, `issue_date`, `work_area`, `purpose` |

## Remaining integrations

Real Tally ingestion needs a redacted export with stable voucher/line identifiers, partial dispatch and amended/cancelled examples before key design or correction handling. Manual source registration is not that integration. Imported item/order masters, reusable approved process masters, a delegated stores role, stock availability, separate purchase lifecycle, dispatch corrections/reversals, offline material entry, receipt files, report export/period/customer filters and combined actual-cost reporting remain follow-ups. Existing project setup substitutes for a live-order import in the pilot. Records are immutable and cannot currently be edited or cancelled.

Automated tests exercise the synthetic fixture and authorization/integrity boundaries. Windows builds and complete physical Android/iPhone/shared-service acceptance remain required before customer delivery. Native compilation does not establish end-to-end device acceptance.


## Verification record — 2 December 2026

All 45 backend tests and 55 Flutter tests pass; Flutter analysis is clean. The material suite includes the acceptance reconciliation, source/UUID replay, role sequencing and revocation, zero-cost sources, separate leaf estimates, dated stock balances and forced-posting rollback. Widget tests include phone forms, exact payloads, zero cost, route ordering, allocation labels, receipt/issue links, stable retries, unavailable refresh, saved-write handling and selected-location navigation. Android, macOS and iPhone simulator debug builds succeeded. See the [handoff](../pending_works.md) for details and outstanding physical-device/Windows acceptance.

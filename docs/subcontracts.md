# Subcontracts: measurement, certification and settlement

This online pilot keeps subcontract rates separate from customer quotation rates and employee expenses. Open **Subcontracts and settlement** at the selected project/building as Supervisor, Site Engineer, PM or Head Office. A contractor opens an explicitly assigned package to read only their company's records for that exact node, across its buildings. Parent grants do not expose children. Current access is rechecked on every API read and write, including command retries.

## Operational sequence

1. Head Office creates an immutable agreement: contractor, exact leaf work item, unit, maximum quantity, agreed rate, agreement reference and basis note. There is one agreement per contractor/work item/building. Confirm terms before saving: amendment and reversal are not supported yet.
2. Site staff record the **total cumulative quantity to date**, not an incremental quantity. Enter the date, work reference and optional note. The cumulative quantity must exceed previously certified work, stay within the agreement and use a date no earlier than the previous certified measurement. One pending measurement is allowed per agreement.
3. A different PM account certifies or rejects. Rejection requires a reason, creates no cost and permits a replacement. A PM who recorded the measurement cannot decide it; have another authorized PM decide it. Certification calculates only the increment above the last certified cumulative quantity. Each certification atomically creates one **Subcontract labor** incurred-cost posting with its historical rate and applied value.
4. Head Office registers an invoice against one certification, giving its reference, date and exact certified amount. A certification cannot be invoiced twice. Invoice references are case-insensitively unique for the contractor across projects/buildings.
5. Head Office records one full settlement against the invoice, giving payment date, payment reference and the exact invoice amount. The payment cannot predate the invoice. Neither invoice registration nor settlement posts the cost again.

Example: agree 100 m at ₹20/m. Certify a cumulative 60 m: incurred cost is ₹1,200. Later certify cumulative 100 m: only the additional 40 m posts ₹800. Invoicing and settling both certifications leaves two postings totaling ₹2,000. Repeating the 60 m measurement or settling an already paid invoice under another submission key is blocked.

## Precision and explicit limits

Quantities are integer thousandths of the stated unit (`quantity_milli`); rates and applied amounts are integer paise. Thus 60 m is entered as `60000`, and ₹20/m as `2000`. Values resulting in fractional paise are rejected pending a rounding policy. Dates are ISO `YYYY-MM-DD` and cannot be in the future. Creation audit timestamps are UTC.

GST, retention, deductions, advances, partial settlement, multi-certification invoices and rounding are **not calculated or supported** here. The matched invoice/settlement amount must exactly equal the base certified value. Do not treat that restriction as a tax exemption; invoices requiring those adjustments need an approved policy and a future workflow extension. Agreements, measurements, decisions, invoices and payments are immutable. Correction/reversal, agreement amendments and invoice files are follow-ups. No customer bill or client-billable measurement is created by certification or payment. The main comparison still shows only paid Site overhead; it does not yet aggregate subcontract costs.

## API

`GET /v1/subcontracts?project=...&building=...` returns `contractors`, exact leaf `packages`, `agreements`, `measurements`, `decisions`, `certifications`, `invoices` and `settlements` to authorized staff. Technicians and contractors cannot use this staff endpoint.

`GET /v1/contractor/packages/{package_id}/subcontracts` returns the six financial/history collections only for the signed-in contractor's company and current exact package grant. Unavailable/revoked grants return 404. There is no inherited project or hierarchy access and no contractor write endpoint.

Every POST below includes `client_id` (UUID), `project` and `building`:

| Endpoint under `/v1/subcontracts/` | Additional fields | Role |
|---|---|---|
| `agreements` | `contractor_id`, `package_id`, `quantity_milli`, `rate_paise`, `unit`, `reference`, `basis_note` | Head Office |
| `measurements` | `agreement_id`, `cumulative_quantity_milli`, `measured_on`, `work_reference`, `note` | Supervisor, Site Engineer, PM, Head Office |
| `decisions` | `measurement_id`, `action` (`Certify` or `Reject`), `reason` | PM, excluding own record |
| `invoices` | `certification_id`, `invoice_reference`, `invoiced_on`, `amount_paise` | Head Office |
| `settlements` | `invoice_id`, `paid_on`, `reference`, `amount_paise` | Head Office |

Unchanged request retries with the same UUID return the original response, even after a later lifecycle step. A measurement creation acknowledgment therefore retains `Pending`; refresh retrieves its current derived status. Reusing a key for different contents or actor returns 409. Cross-location source identities, invalid values and unsupported amounts fail without partial state. Certification decisions include their immutable `certification` snapshot in the acknowledgment. Financial history contains identities, actors and timestamps.

The Flutter forms retain retry identities within the screen session, clear unavailable live data, ignore responses from a previous account/location, and distinguish an acknowledged save from a failed refresh. These forms do not use or modify the offline receipt queue.

## Verification

Backend tests cover cumulative certification and cap enforcement, exact amounts, invoice reference uniqueness, retries, scoped histories, active-session revocation and forced rollback. Flutter tests cover role-specific entry/history, retry identity, failed refresh, saved acknowledgment, account changes and navigation. See `pending_works.md` for the latest measured suite/build results. Full Windows and physical-device acceptance remains required before release.

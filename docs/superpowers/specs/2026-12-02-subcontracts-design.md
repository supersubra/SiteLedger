# Subcontract measurements and settlement

## Scope and approach

The pending-work handoff selects this bounded increment after tools. The user authorized autonomous implementation, including agents, with no approval pauses. Keep the existing shared Flutter/FastAPI architecture. No commit, deployment or production release is included.

Use immutable online agreements and cumulative measurements. A free-form expense would lose quantity/rate provenance; a full GST/retention/partial-payment engine would require policies not provided. Cumulative quantities provide a high-water mark that blocks repeated certification of an already certified quantity while allowing an explicit rejected record to be replaced.

## Agreement and permissions

Head Office records one immutable agreement for a contractor company, selected building and exact configured-depth leaf work package. It preserves the agreed quantity ceiling, unit, integer-paise rate, reference and basis note. No inferred customer quotation rate is used. Amendments and additional tranches require a future explicit workflow; the current agreement cannot be edited or duplicated for its scope.

Supervisor, Site Engineer, PM and Head Office read their selected authorized location and submit measurements. PM certifies or rejects with a mandatory rejection reason. A PM cannot certify their own measurement. Head Office alone records invoice matching and settlement. Technicians have no subcontract financial access.

Contractor accounts only read records belonging to their linked company AND an exact package currently granted to that account. Parent, child, sibling, project and other companies' financial records are not inherited. Each read rechecks the grant. There are no financial files or reports in this increment; future attachments and reports must enforce the same scope.

## Quantities, valuation and lifecycle

Measurements record cumulative quantity in integer thousandths, measured date, work reference and note. Quantities must increase above the certified high-water mark without exceeding the agreement ceiling. Only one measurement may await decision for an agreement. Rejection creates immutable history with no cost and permits a replacement. Certification consumes the positive difference from the prior certified quantity and snapshots agreement identity, rate, quantity and applied value. Fractional-paise values are rejected rather than rounded. The certification and one source-keyed Subcontract labor posting commit atomically. No customer-billable work is created.

Head Office matches one invoice to one certification, with contractor-unique normalized invoice reference, invoice date and exact certified amount. Head Office then records one full settlement, dated no earlier than the invoice, with a payment reference and the exact matched amount. Payment retry cannot create another payment or another cost. This bounded workflow supports explicitly agreed base values; it does not calculate GST, retention, deductions, advances, partial payments or rounding. Such invoices must wait for an approved policy and an extension. No invented zero-tax exemption is implied.

## Integrity and client behavior

All new records are additive and immutable with actor and UTC creation time. UUID command journals replay the original acknowledgment for identical requests and reject reused keys with different content. Live role/location checks precede replay. Database transactions and unique constraints protect against simultaneous duplicate approvals, invoice matching and payments.

The selected-location Subcontracts and settlement screen provides role-specific forms and readable financial history. Contractor package rows open a read-only scoped history across buildings for that exact package. Forms retain retry keys for unchanged payloads after a lost acknowledgment. Failed refresh clears live records. An acknowledged save stays identified as saved when its refresh fails. Account/location changes reset retry state and stale responses are ignored.

## Validation and remaining scope

Exercise backend lifecycle, cumulative ceilings and duplicate guards, exact financial snapshots, live access revocation, company and package isolation, strict values, immutable retries, and rollback after forced posting failure. Exercise Flutter forms/roles, retry identity, unavailable records, navigation and contractor scope. Run all backend and Flutter tests plus analysis and available native builds. Windows and physical-device/shared-service acceptance remain open until actually exercised.

Follow-ups include agreement amendments, measurement corrections/reversals, invoice attachments and multi-certification invoices, partial settlement and policy-driven tax/retention, offline capture, combined actual-cost reporting and customer billing. Existing overhead comparison remains explicitly paid Site overhead only.

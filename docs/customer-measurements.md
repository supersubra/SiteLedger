# Customer measurements and certification

Head Office and assigned PMs open **Customer measurements and certification** from the selected project/building. This online pilot keeps customer rates within existing commercial permissions. Head Office or a PM records a measurement; a different assigned PM certifies or rejects it. Head Office cannot certify. Rejection requires a reason. Supervisors and Site Engineers use the quantity-only field stages below. Technicians and contractors have no access. Customer rates and values remain restricted to Head Office and assigned PMs.

## Supervisor capture and Engineer submission

Assigned Supervisors open the same selected-building screen and record a cumulative quantity against the exact approved leaf/head/unit and original/variation tranche. The capture snapshots quotation identity, approved quantity ceiling, date, reference, note, recorder and UTC time. This stage has no customer valuation. Supervisor and Site Engineer responses contain only explicitly allowed quantities, source identity, status and audit details; rates, values and GST are excluded from reads, write acknowledgments and UUID replays.

An assigned Site Engineer inspects the immutable capture and chooses Submit or Reject. Rejection requires a reason and permits a replacement capture. Submission rechecks the current quotation, available quantity and date, then atomically creates one Pending commercial measurement with a server-derived rate/value snapshot. The field roles cannot read that financial snapshot. The existing independent PM decision is still required; neither capture nor Engineer submission certifies work, posts cost or issues a bill. A PM cannot decide work they previously captured or checked under another role.

Capture status is Awaiting engineer, Submitted or Rejected. A Submitted capture links to its commercial measurement, whose Pending/Certified/Rejected state records the PM outcome. One awaiting capture or Pending commercial measurement blocks another entry for that building/tranche across both entry paths. If an approved quotation changes, reject the stale capture or measurement and enter a replacement against the current source. Captures cannot be edited. All stages remain online.

## Prepare and measure

Approve a quotation in **Quotations and variations** first. Select its exact leaf, cost head, unit and rate tranche. Original work and each approved variation remain separate choices, even when a revision incorporates a variation. A pending or rejected variation grants no quantity. The screen shows the approved project ceiling, certified project quantity and selected-building certified quantity for each tranche.

Enter a **cumulative quantity for the selected building**, a measurement date, work reference and optional note. Quantities use integer thousandths of a unit: 40 m is `40000`. A later cumulative 60 m certifies only the additional 20 m. A repeated or lower quantity fails. Only one measurement can remain pending per building and exact line; reject an incorrect measurement with a reason before entering a replacement. Measurement dates cannot be future dates or precede the last certified measurement for that building/line.

The ceiling covers the entire project, across all buildings. For an approved 100 m line, 60 m certified in Main leaves at most 40 m for Annex. Pending measurements in different buildings do not reserve entitlement. Certification checks the remaining project quantity in an atomic transaction; if another building has consumed it, reject the stale measurement and record a valid replacement.

## Certify and inspect history

The server derives the delta, rate and exact pre-tax value from approved commercial terms. The client cannot choose an applied price. At ₹80/m, the first 40 m yields ₹3,200 and a subsequent cumulative 60 m yields a separate ₹1,600 certificate. Certification creates no incurred-cost posting and issues no customer bill. A subcontract agreement at ₹25/m remains an independent cost source and does not change customer valuation.

Every measurement retains its approved quotation ID, variation source where applicable, description, leaf, head, unit, rate, quantity ceiling, GST metadata, applied delta/value, recorder and UTC timestamp. Certificates retain these snapshots and the deciding PM. Decisions are final and histories remain readable. GST metadata is preserved for future policy decisions; no tax is computed.

If an approved quotation changes after measurement entry, certification fails. Reject and remeasure against the current approval. Quotation revisions cannot reduce a line below its globally certified quantity. The restriction is rechecked at approval, including for drafts prepared before further certification. Later rate changes affect future measurements; existing certificates retain their saved rates and amounts. Variation incorporation does not reset certified quantities or create a new entitlement tranche.

## API and retries

`GET /v1/customer-measurements?project=...&building=...` returns:

- `entitlements`: current approved commercial lines with `source_quotation_id`, project-wide `certified_quantity_milli` and `location_certified_quantity_milli`.
- `packages`: leaf IDs/names for the project.
- `field_measurements`, `field_checks`: immutable Supervisor capture and Engineer check histories. Field-role responses redact all commercial terms from every collection.
- `measurements`, `decisions`, `certifications`: immutable histories for the selected building; measurement `status` is Pending, Certified or Rejected.

`POST /v1/customer-measurements/measurements` accepts `client_id` (UUID), `project`, `building`, `package_id`, `cost_head`, `unit`, `source_variation_id` (null for original work), `source_quotation_id`, `cumulative_quantity_milli`, `measured_on` (YYYY-MM-DD), `work_reference`, and optional `note`.

`POST /v1/customer-measurements/field-measurements` accepts the same source/quantity fields as `/measurements`, for Supervisors only. It returns a quantity-only capture with status Awaiting engineer.

`POST /v1/customer-measurements/field-checks` accepts `client_id`, `project`, `building`, `field_measurement_id`, `action` (Submit or Reject), and `reason` (required for Reject), for Site Engineers only. Submit returns an immutable check linked by `measurement_id` to a new commercial measurement. The entire operation and its acknowledgment are atomic.

`POST /v1/customer-measurements/measurements` remains Head Office/PM only. `POST /v1/customer-measurements/decisions` accepts `client_id`, `project`, `building`, `measurement_id`, `action` (Certify or Reject), and optional `reason` (mandatory for Reject). A Certify acknowledgment includes `certification`.

All requests recheck current role and project/building access. Unchanged retries with the same UUID and actor return the original acknowledgment without adding quantities. Reusing a UUID with different content, operation or actor conflicts. The client retains retry keys within the current screen session. A failed live refresh clears records and write controls; an acknowledged save remains explicitly identified as saved if the subsequent refresh fails. Responses from an old account/location generation cannot replace current records.

## Current boundaries

No RA bills, GST/retention/rounding calculations, collections, margins, corrections/reversals, attachments, print/export, offline measurement capture or building-budget allocations are implemented. Fractional-paise values fail pending a rounding policy; zero customer rates are permitted. A single assigned PM can certify measurements entered by Head Office. Quantity-only Supervisor capture and Engineer submission are implemented; field corrections require rejection and a new capture.

Automated tests and native builds do not replace Windows/physical-device/shared-service acceptance. Exercise delivery devices (Windows and Android) and test devices (macOS and iPhone) against the same reachable service.

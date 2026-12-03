# Actual cost report

Head Office and assigned PMs open **Actual cost report** from the selected location. The building summary and posting details use the same filters. Expand a row to see its source reference, description and work package where recorded. All matching postings contribute to the displayed totals across pages.

| Source | Cost recorded | Date used by the filter |
| --- | --- | --- |
| Material dispatch | External dispatch line amount, including zero-cost lines | Dispatch date |
| Attendance | Valued minutes in Direct labor | Work date |
| Subcontract certification | Certified quantity increment at the agreed rate | Measurement date |
| Paid expense | Paid claim amount under its recorded cost head | Payment date |

The report reads each source posting once. Dispatch receipts, stock issues, subcontract invoices and settlements do not add to the totals. Paid expenses have no work package allocation and do not appear under a leaf filter. Separate expense and dispatch records for the same purchase still need manual reconciliation. Existing source records and the paid Site overhead comparison API are preserved.

The quotation card shows the original approved quotation, current approved revision and current entitlement including approved variations. An incorporated variation already forms part of the current revision. These pre-tax values describe the whole project, independent of report filters. The report does not calculate building variance or remaining spend because building allocation and spending policies have not been defined.

`GET /v1/cost-report` requires `project` and `building`. Optional filters are `cost_head`, `source` (`dispatch`, `attendance`, `certification` or `expense`), `from_date`, `to_date`, and a leaf `package_id`. Dates are inclusive. `page` defaults to 1 and displays up to 50 rows in descending business-date order. The source type and ID identify a posting together. Totals are exact paise integers, serialized as decimal strings if they exceed signed 64-bit range. Quotation values are null until an original approval exists.

`GET /v1/cost-report.csv` takes the same `project`, `building`, `cost_head`, `source`, `from_date`, `to_date` and `package_id` filters and the same access rules. It returns every matching posting, not a page, as a `text/csv` attachment with columns `source, source_id, posted_on, cost_head, amount_paise, package, reference, description`, newest first. Amounts are plain paise integers. Text cells that begin with `=`, `+`, `-`, `@`, tab or carriage return are prefixed with an apostrophe so spreadsheet applications do not evaluate them. The CSV contains no quotation values; the on-screen quotation card remains the only entitlement view. The Flutter screen exports this CSV with the currently applied filters through the **Export CSV** action in the app bar, saving through the platform file dialog. Browser print is not yet implemented.

The API rechecks project access on every request. Contractors use their existing exact-package history, and the staff report does not provide contractor access.

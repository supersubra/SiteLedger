# Commercial baseline

The commercial module uses the existing project names and immutable work-package IDs. It adds quotations and positive additional-work variations without changing allowance payloads, posting allocation or project identity.

## Workflow

Head Office opens **Quotations and variations** from the ledger. Select a project with work packages already configured. Two-level projects price level-2 items; three-level projects price level-3 items. Parent packages cannot carry commercial lines.

Create an original quotation using one or more leaf lines. Each line records a description, cost head (Material, Direct labor or Subcontract labor), unit, quantity, unit rate and GST percentage metadata. Saving creates an immutable Draft snapshot. Submit it, then approve it. An approved original becomes the project's first active quotation.

Create subsequent quotations from the current approved revision. The predecessor remains available in history; approving the replacement atomically supersedes it. A draft prepared against a superseded revision cannot become active. Create a fresh snapshot against the current approved revision instead. Drafts are immutable: corrections are saved as a new draft, preserving what was previously submitted.

A PM assigned to the project proposes additional quantities or new lines. Submission records PM approval and waits for Head Office's final decision. Head Office approves or rejects; rejection requires a reason. Unapproved proposals contribute no entitlement. Current permissions are checked on every call, including under sessions issued before an assignment was revoked.

A variation's approved quantity and rate form a distinct tranche. An approved revision may explicitly incorporate those tranches; once incorporated, they must be carried forward. Approved variations not yet incorporated remain additional entitlement. Historical rates stay on their original sources. A revision can reduce an original line to a positive quantity no lower than its project-wide certified customer quantity, and revise its rate; it cannot increase its last approved quantity or introduce a new original line. Additional work requires a separate approved variation. Existing original leaf/head/unit identities and incorporated variation terms are retained.

## Precision and financial policy

Quantities travel as integer thousandths of a unit (`quantity_milli`) and unit rates as integer paise (`rate_paise`). GST is stored as basis points (`gst_basis_points`). For example, 2.5 m at ₹80/m is 2500 quantity units and 8000 paise, giving an exact ₹200 line value.

This increment accepts products that yield whole paise and rejects finer fractions. It does not choose a financial rounding convention. GST percentages are retained as metadata; the service does not calculate tax, retention, overhead allocation, shared-building allocation or payment ceilings. Head Office decisions listed in the work plan remain prerequisites for those calculations.

Commercial amounts are project-level. The existing Site overhead comparison still reports paid allowance costs against zero allocated overhead; it must not compare a project's entire material/labor quotation against one building's overhead costs.

## Compatibility and future issued records

The schema is additive. Existing project assignments, contractor grants, serialized claim details, request digests, UUIDs, versions and paid postings are preserved. Contractors read only their own scoped subcontract history under exact-package grants; they have no customer commercial access.

[Customer measurements and PM certification](customer-measurements.md) now retain immutable quotation/variation source IDs, quantity ceilings, cumulative and incremental quantities, applied rates, exact pre-tax amounts and GST metadata. Quotation creation and approval recheck the globally certified quantity floor. A later approval never updates an earlier measurement or certificate. Customer bills are not issued yet; tax, retention and rounding policy decisions remain prerequisites for their calculations.

Commercial operations require an online session. The existing offline allowance queue is separate. Creation UUIDs make retries safe within a form session; a changed payload must receive a new UUID. Inspect history after restarting the app following an uncertain submission result.

## API and verification

`GET /v1/commercial?project=<name>` supplies package choices, quotation history, variation history and current entitlement. Head Office can read all projects; PM can read currently assigned projects. Other roles are denied.

Creation routes are `POST /v1/commercial/quotations` (Head Office) and `POST /v1/commercial/variations` (assigned PM). Decisions use `POST /v1/commercial/quotations/{id}/decision` and `POST /v1/commercial/variations/{id}/decision`. The running service's `/docs` describes all request fields and constraints.

Run `python3 -m unittest discover -s backend -v`, then from `client/` run `flutter analyze` and `flutter test`. Automated tests cover permissions, history, transitions, retries, incorporation and unchanged legacy claims. Native device builds and physical-device acceptance are distinct checks.

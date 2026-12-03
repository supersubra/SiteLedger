# SiteLedger expense pilot

This developer demo takes technician and supervisor expenses from an offline queue to an audited payment and a project cost posting. Windows (office) and Android (field) are the client delivery targets. macOS and iPhone are companion test targets for the same Flutter client and FastAPI service. The initial demo seeds CityCare and Block A, with one account per employee designation. Head Office can add projects, customers, contractors and work breakdowns. All amounts travel in integer paise.

## Run the service

From this folder with Python 3.9 or newer:

```sh
python3 -m venv .venv
. .venv/bin/activate
python -m pip install -r backend/requirements.txt
export SITELEDGER_DEMO_PASSWORD='local-demo-only'
python -m uvicorn backend.app:app --host 127.0.0.1 --port 8000
```

The service creates .siteledger/demo.sqlite on first launch. To start with an empty ledger, point SITELEDGER_DB at a new file before starting the service. The API contract and interactive request forms are available at http://127.0.0.1:8000/docs while running. Use synthetic receipts and a local development machine. All five demo roles share the configured password. Session tokens expire after an hour. Sign in again to resume a saved queue.

## Individual pilot accounts and assigned jobs

Run this example from the repository root using the same database configuration as the service. The command prompts privately for the new password and creates the location if needed.

```sh
python -m backend.create_account field.one technician "Coimbatore pilot" "Main building"
```

Repeat for each reviewer using their own account name and the appropriate role (`supervisor`, `siteengineer`, `pm` or `headoffice`). Use `--also-assign "Second project" "Building name"` during account creation for additional assignments. An assignment covers every building in its project. Head Office sees all locations. Technicians see their own claims. Reviewers see claims on assigned jobs. The dropdown sets the location for a new expense and filters the displayed claims and comparison. The sync button sends all queued claims belonging to the signed-in account.

For a synthetic demo the five role names also work as account names when `SITELEDGER_DEMO_PASSWORD` is set. Leave that variable unset when only individual accounts should sign in. Existing pilot records and queued claims retain the original role-account owners. Use the updated service with the new client.

## Head Office project and assignment management

Sign in as Head Office and open **Projects and assignments**. Create a project with its initial buildings, add a building to an existing project, then select an existing employee and grant or revoke a project assignment. Employees still need personal accounts provisioned with the command above. Each assignment covers all buildings in its project; Head Office always has global access.

Use **Refresh** in the ledger to fetch current assignments without signing out. Revocation immediately blocks further server reads, receipt downloads, approvals, comparisons and submissions under existing sessions. Previously downloaded data cannot be recalled. Saved claims and receipts remain in the employee's local queue if sync fails, including when no assigned locations remain; Head Office can restore access before the employee retries the original claim. Restarting the service preserves revocations.

Project and building names remain the identifiers used by historical claims and postings. This increment adds locations without renaming or deleting existing ones. A future identifier migration must map historical claim JSON, retry digests, payments/postings and queued device payloads before identifiers change.

The management API is under `/v1/office/`: `projects` (GET/POST), `buildings` (POST), `employees` (GET) and `assignments` (POST with `account`, `project`, `assigned`). `GET /v1/me` returns the session's current assignments. Only Head Office can use the management routes; employee responses exclude credentials.

## Customers, contractors and work packages

From **Projects and assignments**, open **Customers, contractors and work packages** using the office app-bar button. The management screen has tabs for masters, project work packages and contractor access. Add a customer with optional contact details and a contractor with an optional trade. Names are trimmed and duplicate names are rejected without regard to case.

Select an existing project to link its customer and choose a two- or three-level work breakdown. Existing projects default to three levels with no customer. Add a top-level package, then select a parent to add sub-heads and (for three-level jobs) leaf items. Parent choices stay within the selected project and depth. Depth is locked after the first node; project and package renaming/deletion are not exposed. Quantities, rates and quotation revisions are managed separately in **Quotations and variations**.

Contractor masters are companies, not login accounts. After creating a contractor master, find its numeric ID in the masters list or `GET /v1/office/contractors`, then run this from the repository root with the same database environment as the service:

```sh
python3 -m backend.create_contractor_account mno.one 1
```

Replace `1` with that contractor's ID. The command prompts privately for a password and binds the account to that contractor. It creates no project or package access. Head Office then selects the existing contractor account and grants or revokes individual packages in the **Access** tab. Each grant covers exactly the selected node; it does not include parents, children or siblings. Grant each required node separately. Multiple accounts for one company have independent grants.

A contractor signs in through the same client and sees a separate assigned-package screen with refresh and sign-out. Contractor sessions cannot read employee claims, receipt files, cost comparisons, customer contacts or office masters. Even an old employee project-assignment row cannot expand contractor access. Revocation applies immediately to existing sessions and survives service restart. Previously displayed information cannot be recalled from a device or screenshot.

New management routes: `office/customers` and `office/contractors` (GET/POST), `office/project-settings` and `office/work-packages` (GET with `project` query; POST with fields), `office/contractor-accounts` (GET), and `office/package-assignments` (GET with `project`; POST with `account`, `package_id`, `assigned`). Contractor-only `GET /v1/contractor/packages` returns only explicitly granted nodes. All management routes require Head Office.

The database upgrade is additive and runs during normal service initialization. Existing employee assignments, historical claim JSON/digests, paid postings and offline queue payloads are preserved. Customer links and packages do not reallocate historical costs. See [project identity compatibility](docs/project-identity-migration.md) before any future identifier migration. Back up the ledger before updating a service used for real evaluation.

## Quotations and approved variations

Head Office and assigned Project Managers open **Quotations and variations** from the signed-in ledger. Head Office prepares immutable quotation drafts, submits them and approves original/replacement revisions. PM proposes extra work; this records the PM approval stage and waits for Head Office approval or rejection. Rejection requires a reason.

Commercial lines reference the configured-depth work leaves and retain quantity, unit, cost head, rate and GST metadata. Earlier quotation snapshots remain readable after replacement. Extra quantities and new lines require approved variations. Explicit incorporation preserves separate rate tranches and prevents counting the same variation twice. Original lines must be carried forward; their quantities may be reduced, while increases require approved variations. Previously incorporated variation terms remain unchanged.

Quantities use thousandths of a unit and unit rates use integer paise. This increment rejects fractional-paise line values pending a rounding policy. GST is metadata only; tax, retention, spending ceilings, overhead and shared-building allocations are not calculated. Commercial entitlement is project-level; the allowance comparison remains specific to paid Site overhead. The legacy offline claim path is unchanged.

See [commercial workflow and API](docs/commercial-baseline.md) for exact rules, retry behavior and future issued-transaction requirements. Commercial routes are under `/v1/commercial`; current role/project authority is checked on every request. Contractors have no access to these project-wide commercial records.

## Employee dashboards and claim filters

After sign-in, the selected project/building has a role-specific summary. Technicians see their own submitted/paid claims and a separate device-only count waiting to sync. Supervisors and Site Engineers see the claims awaiting their review. PM sees project allowance status and PM decisions. Head Office sees claims to mark payable, claims ready for payment and paid claims.

Use the claim filter chips to show all claims, personal paid/unpaid claims, claims needing the signed-in role's decision, or Head Office's ready-for-payment queue. Filters reset when the account or location changes. Summaries use the server-authorized claim list and do not grant approval authority; the backend still validates every decision. Counts cover implemented expense claims only, not material costs, measurements or customer billing. Commercial management remains available to PM and Head Office through **Quotations and variations**.

## Expense categories, corrections and capture

Technicians and Supervisors can save Allowance, Stay rent, Travel, Tool rental, Petty purchase and Other claims. Supervisor claims begin with Site Engineer review; every Tool rental requires PM review, regardless of amount. Current reviewers can return or reject with reasons. Owners can correct returned claims through the same offline queue or cancel open unpaid claims. Earlier submission details, receipts and decisions remain on the server.

Android and iPhone offer camera receipt capture as well as files. Connectivity changes, app resume and online sign-in trigger serialized queue sync; failures retain the original UUID, payload and receipt for retry. The queue remains isolated by account and service address. Cancelled/rejected claims are excluded from open unpaid dashboard totals.

Petty purchases post to Material; Head Office chooses a cost head for Other before marking payable. The comparison continues to show only paid Site overhead. See [expense workflow and API](docs/expense-handling.md) for fields, retry behavior, policy boundaries and capture limitations.

## Attendance and daily notes

Select a location and open **Attendance and daily notes**. Head Office adds effective-dated eight-hour employee rates; Supervisors, Site Engineers, PM and Head Office enter attendance against assigned employees and leaf work items. All employee roles can add daily notes. Technicians read personal records. The server snapshots the applicable rate and atomically records one Direct labor posting: six hours at ₹800/day incurs ₹600. Rates and entries are immutable; these online forms retain retry UUIDs for unchanged submissions in the current screen session.

See [attendance workflow and API](docs/attendance-daily-notes.md) for setup, visibility, duplicate protection, exact-paise handling and current limits. The main comparison still covers paid Site overhead. Operational corrections, offline capture and payroll settlement remain follow-up work.

## Material requests and stores

Select a location and open **Material requests and stores**. Head Office configures company/client material estimates and the project's designation approval route. Assigned employees raise numbered requests; reviewers approve in sequence. Head Office registers externally recorded partial dispatches and their cost. Site reviewers acknowledge receipts and record issues against acknowledged stock. Each dispatch source posts Material once; purchase references, receipts and linked issues add no second cost. Estimates and source history remain visible with delivered/received/issued balances and variance.

See [material workflow and API](docs/material-requests.md). This online pilot uses manual external source registration, not a Tally importer or stock/purchase accounting system. Source imports/corrections require a redacted Tally sample and agreed mapping. Material totals remain separate from the paid Site overhead comparison.

## Customer measurements and certification

Assigned Supervisors capture quantity-only customer work; Site Engineers inspect and submit or reject it before independent PM certification. Those field roles see approved source identity, quantities and audit history without customer rates, values or GST. The existing Head Office/PM entry path remains available. See [field workflow and API](docs/customer-measurements.md).

Head Office and assigned PMs open **Customer measurements and certification** from the selected building. Record cumulative building quantities against an approved quotation or variation tranche; another assigned PM certifies or rejects. Global certified quantities across buildings cannot exceed approved entitlement. Immutable certificates retain their source rate, quantity and exact pre-tax value independently of subcontract costs. Quotation revisions cannot reduce quantities below certified work. See [workflow and API](docs/customer-measurements.md).

This online pilot preserves existing customer-rate permissions and creates no cost posting or issued bill. GST, retention, rounding, corrections, collections and bill calculations remain future work.

## Actual cost report

Head Office and assigned PMs can open **Actual cost report** after selecting a building. Filter postings by cost head, source, date or leaf work item, then expand a row to see its source reference. The report shows building actuals and the approved quotation values for the whole project. See [report workflow and API](docs/cost-report.md).

## Subcontracts and settlement

Select a location and open **Subcontracts and settlement** as Supervisor, Site Engineer, PM or Head Office. Head Office records immutable contractor rates and quantity ceilings at exact leaf work items. Staff enter cumulative measurements; another PM certifies the new quantity and atomically records incurred Subcontract labor once. Head Office matches one invoice per certification and one full settlement per invoice without posting the cost again. Contractor package rows open company-specific financial history under current exact-package access.

GST, retention, partial payments, rounding, amendments and reversals remain unsupported. Enter only exact matched base values; the main comparison remains paid Site overhead. See [workflow and API](docs/subcontracts.md).

## Tools and hire charges

Select a location and open **Tools and hire charges**. Head Office registers owned/rented tools. Supervisor, Site Engineer, PM and Head Office record dated issues and returns with one active holder and condition history. Owned damage/loss requires a note. Technicians and Supervisors prepare explicit agreed hire charges and submit one linked rental claim per covered period with a receipt. Overlapping charges and duplicate linked claims are rejected; all rentals require PM review and post Site overhead only at payment.

Reference daily/monthly rates are retained without inventing hire-day or proration policies. These forms are online; linked returned claims keep their original financial facts through the existing correction queue. See [tool workflow and API](docs/tools-hire.md). Do not also enter a linked charge as a separate manual rental expense; cross-source matching remains a follow-up.

## Run the client

For one-click Mac testing, double-click **Start SiteLedger.command** in this project folder. It prepares a local Python environment, starts a local backend on an available port, and compiles/opens the Mac app against that service. Keep its Terminal window open; quit SiteLedger with `Command-Q` when finished to stop its backend too. First launch needs internet for dependencies. The launcher enables a demo-account dropdown and prefills `local_demo_only` for all five employee demo roles; the password is restored after sign-out. Choose Other account to type a provisioned account such as a contractor. Normal builds keep manual sign-in. Existing test data in `.siteledger/demo.sqlite` is retained. Backend diagnostics are saved to `.siteledger/mac-launcher.log`.


From the client directory with Flutter installed, run `flutter pub get`, then `flutter devices`. For an Android emulator run `flutter run -d <emulator-id>`. For Windows desktop run `flutter run -d windows` on a Windows development machine with Visual Studio C++ desktop tools. For macOS run `flutter run -d macos --dart-define=API_URL=http://127.0.0.1:8000` with the local service running. Pass the same URL override for local Windows development. On an Android emulator use `--dart-define=API_URL=http://10.0.2.2:8000`. For clients on different machines, configure the same reachable service address on each client. Local HTTP on Android is configured for debug builds.

1. Start with an empty demo database. Sign in online as Technician. Disconnect the network, enter three days at ₹400, fill in the expense date and particulars, and attach a PDF, PNG or JPEG up to 2 MiB. Save to the offline queue. The client stores the receipt bytes with the claim.
2. Reconnect or resume the app for automatic sync; sign back in if the app restarted. **Sync saved claims** also provides a manual retry. The same client UUID is reused until the server acknowledges the claim. Expand its EXP entry to see the current reviewer and history.
3. Switch to Supervisor and approve. Switch to Site Engineer and approve. For amounts above ₹10,000 also sign in as Project Manager and approve.
4. Sign in as Head Office, mark the claim payable, then enter the payment date and reference. The server saves payment, audit event and Site overhead posting in one transaction.
5. Refresh on the other client. For this example the comparison changes from zero postings to one posting of ₹1,200. The original quotation carries zero under Site overhead. The demo records cost without enforcing an overhead budget pending management's decision.

## Test on an iPhone

From `client`, choose an iPhone simulator with `flutter devices` after booting it in Xcode. Run `flutter run -d <simulator-id> --dart-define=API_URL=http://127.0.0.1:8000` to use the backend on the Mac. Run `flutter test integration_test/native_outbox_test.dart -d <simulator-id>` for native receipt persistence. For a physical iPhone, select your development team and a registered bundle identifier in Xcode's Runner signing settings, enable Developer Mode on the device, and point the app at a reachable HTTPS test service.

## Verification

From the root, install `httpx==0.28.1` into the test environment and run `python -m unittest discover -s backend -v`. From client run `flutter analyze` and `flutter test`. The API tests exercise the real routes with an isolated database. The outbox test closes and reopens SQLite and simulates a lost acknowledgment.

## macOS pilot verification

From `client`, run `flutter test integration_test/native_outbox_test.dart -d macos` to exercise the installed app's database and receipt queue on macOS. The test uses a unique queue owner and a simulated server acknowledgment. Build the regular local pilot afterward with `flutter build macos --debug --dart-define=API_URL=http://127.0.0.1:8000`. The output is `client/build/macos/Build/Products/Debug/siteledger.app` relative to the repository root.

## Pilot boundaries

This milestone supports positive technician/supervisor expenses with zero GST, one receipt, return/resubmit, rejection, unpaid cancellation and the approval-to-payment path. Reconnect/resume sync is automatic while signed in, with manual retry; report refresh remains explicit. The service uses SQLite for local evaluation. Production delivery still requires PostgreSQL migrations, account lifecycle administration, secure attachment storage, deployment and device acceptance. Editable local drafts before queuing, multiple attachments, full materials integration and client billing belong to later milestones. Quotation and variation management is available online; tax calculations and financial gates still await policy decisions. The acceptance folder retains the wider business examples.

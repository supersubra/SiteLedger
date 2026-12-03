# Tools and hire charges

Open **Tools and hire charges** from the signed-in ledger for the selected project/building. This online increment records custody and agreed rental charges. It does not infer billable days, monthly proration, GST, damage compensation or a rental-request approval policy.

## Workflow

1. Head Office registers a project tool with a unique code, name, ownership, vendor/owner, initial condition and reference rent. Owned tools use basis `None` and zero rate. Rented tools require a vendor, `Daily` or `Monthly` basis and a positive rate. Masters are immutable in this pilot.
2. Supervisor, Site Engineer, PM or Head Office issues a tool to a currently assigned employee, recording date and condition at the selected building. One tool can have only one active holder across buildings. A later custody record cannot start before an earlier return. Dates are business dates; same-day handover is supported without recording time-of-day.
3. Record return with date and `Good`, `Damaged` or `Lost` condition. Damaged/lost owned tools require a note. The return releases the active holder, preserves history and creates no financial charge. Return cannot predate issue or a recorded hire charge's end. Future issue/return dates are rejected against the service UTC date.
4. A Technician drafts hire charges only for their own rented-tool custody; a Supervisor can draft charges for rented-tool custody at their assigned location. Enter start/end coverage dates, an agreed total in whole paise and the basis for that amount. The reference rate is displayed and snapshotted, but **no total is calculated from it**. A two-day hire at a reference ₹500/day may have an explicitly agreed ₹750 total; the draft stores ₹750 without substituting ₹1,000.
5. Periods must fit within issue/return dates; open hires may cover only elapsed dates. Coverage includes both entered boundaries for duplicate checks. Overlapping charge drafts for a tool are rejected, even across custody records and even if their linked claim was cancelled or rejected. Drafts reserve their period permanently in this pilot. Incorrect drafts currently require operational follow-up; there is no draft amendment/release endpoint.
6. The draft owner selects a PDF, JPEG or PNG receipt up to 2 MiB, enters particulars and an expense date, and submits a linked rental claim online. The agreed total becomes `days=1` and `rate_paise=amount_paise` in the existing expense contract; this represents one agreed charge, not a hire-day calculation. The claim snapshots vendor, tool code, period and amount. It always includes PM review. Review, return, cancellation and payment happen in the existing Claims workflow. One paid claim posts Site overhead once; custody and charge creation post no cost.
7. A returned linked claim can correct particulars/evidence through the existing offline correction queue. Its charge ID, category, location, vendor, tool, coverage and total must stay unchanged. The client rejects such financial edits before queueing, and the server rechecks them. Rejecting/cancelling a claim does not permit a replacement claim for that draft or overlapping coverage.

## Authority and retries

Every read/write checks current employee role and project assignment, including retries. Contractors remain excluded even if a stale employee assignment exists. The project catalog is visible to assigned employees. Custody and charge history are selected-building scoped; technicians see personal custody and their own charge drafts. Only Head Office creates masters. Head Office, PM and Site Engineer cannot submit charge claims on behalf of employees; a Technician or Supervisor owns and submits them under the existing expense permissions.

Each tool command has a UUID. Exact retries by the same actor return the original response, including a draft's initial unlinked snapshot after it has subsequently been linked; refresh retrieves current linkage. Different content/actor/operation with that UUID conflicts. Writes and command acknowledgments commit together. Claim creation and the unique hire-draft link commit in one transaction. Failed refresh clears live records; a write that was acknowledged still displays its saved status. Scope changes reset the Flutter forms and ignore old responses.

The linked path enforces one claim per draft/covered period. **Existing manual unlinked Tool rental expenses remain supported and are not automatically matched to tools. Do not enter the same expenditure through both paths.** Cross-source duplicate matching is a follow-up. The existing comparison remains paid Site overhead, including paid linked rentals; this increment does not add a combined actual-cost report.

## API

All tool endpoints use normal bearer authentication. `GET /v1/tools?project=...&building=...` returns `tools`, `employees`, `issues`, `returns` and `charges`. Masters belong to a project; other records carry both project and building. Charges include `claim_id` plus immutable tool/vendor/reference-rate snapshots. Creator and UTC creation time are returned with each record.

Every POST below requires `client_id`, `project` and `building`.

| Endpoint | Additional fields |
| --- | --- |
| `/v1/tools/catalog` | `code`, `name`, `ownership` (`Owned`/`Rented`), `vendor`, `rate_basis` (`None`/`Daily`/`Monthly`), `rate_paise`, `condition` |
| `/v1/tools/issues` | `tool_id`, `holder`, `issued_on`, `condition` |
| `/v1/tools/returns` | `issue_id`, `returned_on`, `condition` (`Good`/`Damaged`/`Lost`), `note` |
| `/v1/tools/charges` | `issue_id`, `period_start`, `period_end`, `amount_paise`, `basis_note` |

`POST /v1/claims` accepts optional `hire_charge_id` in the existing Tool rental payload. The owner, location, period, category, tool code, vendor and total must match that draft. `POST /v1/claims/{id}/resubmit` preserves those linked facts. A second claim against the same draft conflicts. Maximum charge total is 100000000 paise, compatible with one agreed-charge expense line. Values are strict integers, with no rounding.

## Follow-ups and acceptance

Automatic accrual and billed-through pricing need agreed inclusive/exclusive hire-day and monthly policies before implementation. Rental requests/approval, editable or voidable draft terms, master amendments, vendor masters, custody corrections/reversals, offline tools capture, photos of condition and combined-cost reports remain follow-ups. No deployment or customer release is implied.

Automated coverage includes one active holder across buildings, chronology, owned damage notes, overlapping periods, exact replays after later changes, role/live revocation, atomic rollback, linked claim corrections, mandatory PM review and exactly one paid posting. Flutter tests cover the shared screen, selected-location navigation, manual amounts, receipts, role controls, failed-refresh behavior and retry identity. The handoff records current full-suite and native-build results. Windows and full physical-device acceptance still require their actual delivery environments.

## Verification — 2 December 2026

All 53 backend tests and 70 Flutter tests passed, and Flutter analysis reported no issues. Android, macOS and iPhone simulator debug builds succeeded. Android emits the existing file_picker Kotlin-plugin future-compatibility warning; it did not prevent the build. Windows and full physical-device/shared-service walkthroughs remain unverified. The existing native receipt-queue tests were not rerun for this increment; linked correction payload persistence is covered by Flutter regression tests.

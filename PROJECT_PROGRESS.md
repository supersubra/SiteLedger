# SiteLedger — Project Progress & Implementation Status

**Current update (2 December 2026):** Customer measurement and independent PM certification are implemented for Head Office/assigned PMs. Cumulative building quantities consume a project-wide approved entitlement ceiling; original/variation tranches retain immutable quotation, quantity, rate and pre-tax value snapshots. Quotation revisions cannot reduce a line below certified work. Certification creates no actual cost or issued bill. All 72 backend tests and 105 Flutter tests pass; Flutter analysis is clean. Android, macOS and iPhone simulator debug builds succeeded. Quantity-only field capture/Engineer submission, financial policies and bills, Windows and physical-device/shared-service acceptance remain open. [Workflow](docs/customer-measurements.md) · [Handoff](pending_works.md)

**Previous update — combined actual-cost report:** The report combines Material, Direct labor, Subcontract labor and paid expenses for a selected building. Head Office/PM filter postings and inspect source detail; approved quotation/variation values cover the project. All 64 backend/88 Flutter tests passed for that increment. [Report workflow](docs/cost-report.md)

**Previous update (2 December 2026):** The online subcontract increment adds immutable contractor/leaf/building agreements, capped cumulative measurements, independent PM certification/rejection and one source-keyed incurred Subcontract labor posting per certified increment. Head Office matches exact invoices and full settlements without posting costs again. Contractor history is limited to the linked company and current exact-package grants. All 60 backend tests and 84 Flutter tests pass; Flutter analysis is clean. Android, macOS and iPhone simulator debug builds succeeded. Windows and full physical-device/shared-service acceptance remain open. GST/retention/rounding, agreement amendments, reversals, invoice files and partial settlements remain unsupported. This increment left project-wide quotation allocation and spending policies open. Earlier tools, materials, attendance, expense, commercial and dashboard work remains available. The current handoff is in `pending_works.md`; the milestone narrative below is historical.

**Repository:** `VRS_Electrical_Contract`  
**Current Milestone:** Pilot Slice (Offline Allowance Claim → Multi-Tier Approval → Payment → Cost Posting)  
**Date:** November 2026  

---

## 1. Executive Summary

**SiteLedger** is an integrated field financial control and commercial management application built for electrical contracting operations (demonstrated with the **CityCare Block A Electrification** project). It bridges the operational disconnect between site personnel and Head Office by answering three core commercial questions:
1. **What did the field team spend?** (Site allowances, tool rentals, material issues, and labor).
2. **How does actual spend compare with the quotation?** (Quoted vs. committed ceiling vs. actual postings with variance and overrun flags).
3. **How much completed work can Head Office bill?** (Field measurements, certified quantities, and client RA bills).

To date, the **first functional vertical slice**—the offline-capable field allowance lifecycle, multi-tier operational and commercial approval workflow, payment processing, and cost ledger posting—has been designed, implemented, tested, and built for Android and Windows.

---

## 2. Completed Deliverables

### A. Business Requirements & Architectural Specifications
- **Core Assignment Prompt (`SiteLedger - Assignment Prompt.docx`):** Requirements for a unified codebase supporting field mobility (Android) and office management (Windows) under INR currency with integer-paise precision.
- **Management Note (`Note to Management - Advantages of the Proposed System.docx`):** Justification for continuous site capture vs. post-facto manual compilation.
- **Material Expenditure Specification (`Field expenditure control.docx`):** Rules for material estimates, client vs. company scope, indents, delivery challans, and consumption variance.
- **System Blueprint (`SiteLedger-Implementation-Plan.md`):** Comprehensive 7-section technical and domain plan detailing:
  - Role definitions and permissions (Technician, Supervisor, Site Engineer, Project Manager, Head Office, Subcontractor).
  - Offline sync protocol and idempotency guarantees.
  - Multi-tier approval routing rules and financial threshold gates.
  - Database schema and integrity constraints.
  - Measurement-to-billing calculation methodology (pre-GST work values, 18% GST, 5% retention).
- **Synthetic Acceptance Fixtures (`acceptance/commercial-cases.json`, `acceptance/README.md`):** Complete test matrices for allowance workflows, ₹10,000 approval boundary tests, tool rentals, material indents, and RA billing.

---

### B. Backend API & Ledger Engine (`backend/`)
Implemented as a modular, high-performance service in **FastAPI** using **SQLite** with strict transaction isolation (`BEGIN IMMEDIATE`) and integer-paise monetary representation:

- **Authentication & Session Management (`POST /v1/login`):**
  - Session tokens with 1-hour expiration.
  - 5 defined persona roles (`technician`, `supervisor`, `siteengineer`, `pm`, `headoffice`).
- **Durable Claim Submission (`POST /v1/claims`):**
  - Restricted to assigned technician.
  - Client-generated UUID tracking with SHA-256 payload digest to guarantee idempotent retries.
  - Receipt validation: Magic bytes inspection (`PDF`, `JPEG`, `PNG`) and 2 MiB file size limits.
  - Stored in integer paise (e.g., ₹400.00 = 40,000 paise).
- **Approval Workflow & State Machine (`POST /v1/claims/{claim}/decision`):**
  - Automatic dynamic routing:
    - Standard claims: `Supervisor` → `Site Engineer` → `Head Office`.
    - High-value claims (> ₹10,000.00 / 1,000,000 paise): Automatically routes through `Project Manager (PM)` prior to Head Office.
  - Optimistic locking via incremental version checking to prevent race conditions.
  - Detailed immutable audit trail (`events` table recording actor, action, timestamp, and version).
- **Payment & Financial Posting Engine:**
  - Head Office actions: `Mark payable` → `Pay` (with required payment date and reference).
  - Atomic transaction: Payment confirmation, audit event logging, and cost ledger posting (`postings` table under `Site overhead`) commit together.
  - Idempotent payment retries.
- **Comparison Engine (`GET /v1/comparison`):**
  - Aggregates live postings count and actual spend against quoted contract allocations.
- **Deployment Ready:**
  - Added root `requirements.txt` configured for cloud deployments (e.g., Render / Linux VMs).

---

### C. Cross-Platform Client (`client/`)
Built with **Flutter 3** targeting **Android** (field devices) and **Windows** (office desktops):

- **Data Access & Durable Outbox (`client/lib/ledger.dart`):**
  - `LedgerApi`: HTTP client managing authentication tokens, timeouts, and error handling.
  - `Outbox`: Local SQLite database (`sqflite` on Android, `sqflite_common_ffi` on Windows desktop) providing offline persistence.
  - Client-side queue holds claim details and receipt attachments securely when offline.
  - Automatic sync engine pushes queued claims on reconnect and removes them only upon server acknowledgment.
- **User Interface (`client/lib/main.dart`):**
  - Professional theme matching enterprise specs (deep blue `#173d72` with responsive constraints).
  - Role switcher supporting instant demo impersonation across all 5 user tiers.
  - Live comparison banner displaying actual spend vs. quoted figures.
  - Offline allowance entry form with days, daily rate, particulars, and native file/camera picker for receipts.
  - Pending offline queue display with individual "Waiting to sync" status.
  - Interactive claims list with status badges (`Submitted`, `Approved`, `Payable`, `Paid`).
  - Expandable claim details showing receipt viewer/download, payment details, and full audit chronology.
  - Context-aware action buttons allowing reviewers to approve, mark payable, or record payment.

---

### D. Testing & Quality Assurance
- **Backend Workflow Tests (`backend/test_workflow.py`):**
  - End-to-end integration test (`test_allowance`) verifying submission, retry idempotency, role-boundary enforcement, out-of-order rejection, approval routing, payment, and ledger posting reconciliation.
  - Boundary test (`test_boundaries_and_scope`) proving that claims ≤ ₹10,000 skip the PM, while claims at ₹10,000.01 mandate PM approval.
- **Flutter Outbox Tests (`client/test/outbox_test.dart`):**
  - Verified that database retains queued claims across app restarts and simulates recovery after network connection drops during sync.
- **Flutter Widget Tests (`client/test/widget_test.dart`):**
  - Validates initial sign-in widget hierarchy and form controllers.

---

### E. Packaging & Builds
- **Android APK Build:**
  - Gradle wrapper and Flutter Android toolchain configured.
  - Successfully compiled debug package: `client/build/app/outputs/flutter-apk/app-debug.apk` (156 MB).
- **Windows Desktop Support:**
  - Desktop runner files initialized with C++ desktop tooling compatibility and dynamic FFI loading for SQLite.

---

## 3. Project File Structure

```
VRS_Electrical_Contract/
├── README.md                                    # Developer guide & operational runbook
├── SiteLedger-Implementation-Plan.md            # Comprehensive architecture & accounting rules
├── Field expenditure control.docx               # Material estimate & indent requirements
├── Note to Management - Advantages of the Proposed System.docx # Strategic business rationale
├── SiteLedger - Assignment Prompt.docx          # Original project assignment prompt
├── requirements.txt                             # Root Python dependency manifest (for Render/cloud)
├── acceptance/
│   ├── README.md                                # Acceptance criteria documentation
│   └── commercial-cases.json                    # Synthetic CityCare Block A test cases
├── backend/
│   ├── app.py                                   # FastAPI backend, auth, SQLite schema & routes
│   ├── requirements.txt                         # Backend Python dependencies
│   └── test_workflow.py                         # Automated end-to-end backend test suite
└── client/
    ├── pubspec.yaml                             # Flutter package dependencies
    ├── lib/
    │   ├── main.dart                            # Flutter UI & workflow management
    │   └── ledger.dart                          # API client & offline SQLite Outbox
    ├── test/
    │   ├── outbox_test.dart                     # Offline sync & queue recovery unit tests
    │   └── widget_test.dart                     # UI widget smoke tests
    ├── android/                                 # Android native wrapper & build scripts
    ├── windows/                                 # Windows desktop runner & platform files
    └── build/app/outputs/flutter-apk/
        └── app-debug.apk                        # Built Android application package
```

---

## 4. Current State vs. Next Milestones

| Capability | Status | Notes |
| :--- | :---: | :--- |
| **Offline Allowance Entry** | **Done** | Local SQLite storage, receipt attachment, UUID generation |
| **Outbox Sync** | **Done** | Idempotent sync with server acknowledgment |
| **Multi-tier Approval Route** | **Done** | Supervisor → Site Engineer → PM (> ₹10k) → HO |
| **Payment & Cost Posting** | **Done** | Transactional payment, audit event, Site overhead posting |
| **Cost Comparison View** | **Done** | Quoted vs. actual postings summary |
| **Android APK Build** | **Done** | Compiled and verified (`app-debug.apk`) |
| **Tool Rental Tracking** | *Planned* | Tool registry, issue/return, rental claims routing |
| **Material Indent & Delivery** | *Planned* | Indent approval, delivery challan capture, estimate comparison |
| **Direct Labor Attendance** | *Planned* | Daily attendance tracking & hourly cost valuation |
| **Measurement & RA Billing** | *Planned* | Field measurements, PM certification, pre-GST RA bills with retention |
| **Production Infrastructure** | *Planned* | PostgreSQL migrations, multi-tenant auth, S3/GCS bucket storage |


## Expense workflow update — 2 December 2026

The [handoff](pending_works.md) is the current implementation/verification record; earlier milestone tables above describe the initial allowance slice.

Technician and Supervisor expense entry now covers Allowance, Stay rent, Travel, Tool rental, Petty purchase and Other. Return/reject reasons, unpaid cancellation and immutable resubmission cycles preserve historical details, receipts and cost-head authorizations. All rentals require PM review. Other requires Head Office allocation and petty purchases post to Material. The Site overhead comparison excludes other heads. Legacy raw claim JSON/digests and one-payment retries remain compatible.

Mobile camera capture and serialized reconnect/resume/sign-in sync are implemented. Manual retry remains available; invalid/stale queued claims stay saved while independent valid claims can sync. Camera capture is persistent once saved; activity recreation before saving can require retaking the photo. Editable pre-queue drafts, multiple attachments and offline session restoration remain future extensions.

Verification: 32 backend tests, 35 Flutter tests and clean Flutter analysis. Native receipt queue tests passed on the Pixel_9 Android emulator, macOS and iPhone 17 simulator. Android/macOS/iOS simulator debug builds compile. Regular debug artifacts are rebuilt after integration tests. Windows build and physical-device/shared-service walkthroughs remain pending. No deployment or commits were performed. Financial policy gates remain deferred as described in the handoff.


## Quantity-only field customer measurements — 2 December 2026

Supervisor quantity capture and Engineer Submit/Reject now feed the existing independent PM certification workflow. Field reads, acknowledgments and retries expose only quantity/source/audit facts; customer prices, values and GST remain restricted. Duplicate pending work, stale quotations, global quantity ceilings, role-change independence and atomic submission are enforced. Shared Flutter forms/navigation preserve retry and stale-response safeguards.

Verification: 80 backend tests and 112 Flutter tests passed; final 24 measurement/navigation tests and Flutter analysis passed after audit-display additions. Android, macOS and iPhone simulator debug builds succeeded. Android retains the existing nonblocking file_picker Kotlin warning. See [handoff](pending_works.md) for outstanding Windows/physical-device/shared-service acceptance. No commit, deployment or release performed. RA bill tax/retention/rounding policy remains undecided.

# Project identity compatibility and future migration

## Current contract

Project and building names remain the external keys in employee assignments, stored claim JSON, payment postings and unsent SQLite queue payloads. This increment adds customers, contractors, project settings and immutable work-package IDs without rewriting those keys. Existing claims remain unallocated to a package; attaching a project customer or adding packages does not retroactively allocate an expense.

Initialization creates new tables and indexes idempotently. Missing settings are read as no customer and a three-level breakdown. Existing buildings and employee assignments remain valid. No customer or contractor identity is inferred from old claim text. Contractor accounts and package grants must be created explicitly. The original five demo employee accounts retain the existing seeding rules, including persistence of revoked assignments.

## Before changing project or building identifiers

A future migration needs a database schema/version record, backup and tested restore, and a stable ID plus a permanent legacy alias for each existing project/building pair. Build aliases from buildings, assignments, claims and postings, and report orphan/conflicting values before mutating anything. Keep customer identity separate: one customer may have several projects.

Add nullable stable ID columns beside current names, backfill through the checked alias map, then validate every existing transaction resolves to the same pair. Existing serialized claim details and their digest remain immutable. Historical receipts, payment references, event order, claim IDs and client UUIDs must remain unchanged. Names at posting/issue time remain available for historical reporting.

The submission adapter must accept the legacy payload version for old device queues and resolve its project/building through the alias map before scope checks. Idempotency must still compare the original accepted payload and claimant against the stored client UUID and digest, rather than a normalized/rewritten JSON body. A request with a reused UUID and changed economic details must still fail. Assignment revocation must be checked before acknowledging a retry, including an already accepted claim.

New clients may start writing stable IDs only after server support is deployed. Device migration must be transactional and preserve unsent receipt bytes, UUID and owner/service partition. Do not silently rewrite queued payloads already submitted with a lost acknowledgment: retain their original wire body or retry them through the legacy adapter. Offline clients can remain offline indefinitely, so removing the alias/legacy reader requires an explicit supported-version policy and recovery path.

## Required acceptance before rollout

Test a copy of a pre-migration ledger containing paid claims, unpaid approvals, revoked accounts and two projects with similarly named buildings. Snapshot raw claim JSON/digests, all UUIDs, history, payments and postings. After migration and repeated startup, those snapshots must agree. Retry both a queued never-submitted claim and a lost-acknowledgment claim using the old client format. Check one posting after payment retries, unchanged totals, cross-project receipt isolation and active-session revocation for old/new client versions.

Exercise device queues on Android, Windows, macOS and iPhone, including restart, offline upgrade and switching accounts at one service address. Restore the backup independently and verify the same totals and attachments. Only after these checks may a separate change expose project renaming or remove name keys.

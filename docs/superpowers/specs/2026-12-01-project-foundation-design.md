# Customers, contractors and project work breakdowns

The user authorized continuation without human approval pauses. This increment completes the next named handoff task in the existing shared Flutter and FastAPI pilot. Changes stay local for review; existing staged IDE settings and previous work are preserved.

## Design choice

Use additive SQLite masters and immutable work-package node IDs beside the current project-name keys. Replacing project identifiers now would invalidate historical serialized claims and offline retry payloads. A separate administration console would duplicate the Flutter office workflow. The chosen approach adds office management and a restricted contractor screen to the shared client.

## Data and permissions

Customer records contain a name and optional contact. Contractor records contain a name and optional trade. Names are trimmed and bounded; duplicate master names and duplicate sibling package names are rejected without regard to case. Each project can link a customer and has a breakdown depth of two or three, defaulting to three for existing jobs. Adding a package derives its level from an optional parent in the same project. Nodes may not exceed the depth, and changing depth after nodes exist is blocked. No node/project renaming or deletion is exposed.

An account with the contractor role links to one contractor master through a separate identity table. Provisioning remains a local password-prompting command, never an office password form. Head Office grants and revokes exact package nodes for existing contractor accounts. Grants do not include descendants or ancestors; each visible node requires its own grant. The contractor endpoint returns only assigned node ID, project, level and name, without parent metadata. A contractor sees no customer contacts, other contractors, employee identities, employee expense claims, receipts or aggregate cost comparisons. Legacy employee assignments never confer employee scope on contractor accounts. Every request checks current grants; restarting cannot restore revoked access.

Employee project assignments and the allowance routing/payment pipeline remain intact. New tables use foreign keys and existing immediate write transactions. Migration is additive and idempotent and never changes historical details, digests, payment identities, postings, or device queues.

## Shared Flutter workflow

Head Office opens masters and work packages from the existing office screen. Separate forms create masters, link customers, set project depth, add nodes under permitted parents, and assign/revoke selected packages for existing contractor accounts. Forms retain input on failed requests and show errors. The existing employee assignment workflow remains accessible.

Contractor sign-in opens a separate package list with live refresh and sign-out. It never loads employee claim/comparison/outbox data. Lists clear on failed refresh, and account changes rebuild the contractor screen so data cannot follow another login. Use scrollable controls on narrow phones and bounded content on desktops.

## Verification and scope

API tests cover role separation, invalid IDs, cross-project parents, depth limits, duplicate names, exact grant semantics, two contractors, active-session revocation, restart persistence and legacy claim/retry compatibility. Widget tests cover the new management forms, restricted views, failed refresh and account changes alongside the earlier office and outbox suites. Run Flutter analysis and backend/Flutter regressions, then a local desktop build if supported.

Commercial rates, quotations, certification, invoice/payment data and financial policy enforcement remain later increments. No placeholder contractor financial data is exposed. Windows and physical Android acceptance require their actual platforms; Apple builds are supplementary test targets.

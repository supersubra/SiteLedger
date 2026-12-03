# Commercial baseline increment

## Scope and approach

Continue the next task in pending_works.md with an online commercial workflow in the shared Flutter client and FastAPI service. Preserve project-name identity, immutable work-package IDs, existing claims, paid postings and offline payloads. User authorized autonomous implementation on 2 December 2026.

Mutable quotation rows would lose history. An event-only ledger would add reconstruction complexity to this pilot. Use append-only quotation and variation snapshots with explicit workflow states and transactional approval instead. Store the service implementation in a separate commercial module and the client in a separate screen.

## Records and authority

Head Office creates original quotations and revisions, submits them and approves them. A revision names its approved predecessor; approving it supersedes that predecessor atomically, and stale approval attempts fail. Each immutable line names a configured-depth work leaf, description, cost head, unit, quantity, rate and GST metadata. Preserve snapshots for every prior revision.

Assigned PM accounts propose positive additional quantities or new leaf lines. Proposal is the PM approval stage; Head Office gives final approval or rejects with a reason. Every request rechecks the current project assignment. Contractors and other employee roles have no commercial API access in this increment. The contractor financial view remains a separate future milestone.

Approved variations contribute separate rate tranches until incorporated into an approved quotation revision. Explicit source variation references and incorporation IDs prevent counting the same increment twice. Revisions may reduce original quantities to positive values and revise their rates, but cannot silently increase quantities or introduce new original lines. Original leaf/head/unit identities and incorporated variation terms are retained. Existing issued financial records have no quotation references yet; future measurement/bill workflows must reference immutable sources and store issued snapshots.

## Numeric rules

Use integer thousandths of a unit for quantities and integer paise for unit rates. Products must yield whole paise; reject unsupported fractional-paise lines rather than choose a rounding rule. GST basis points are stored as explicitly supplied metadata (client initially offers 18%); no GST amount, retention, overhead allocation or spending gate is calculated. Those policy decisions remain open with Head Office.

## Retry, history and client

Use a client UUID with content checking for creation retries. Repeat decisions are safe. Approved/superseded content remains immutable and is shown in quotation history. Client entry supports multiple lines, revisions, explicit incorporation, historical rates and PM/Head Office actions. Commercial actions require online access; the legacy expense outbox remains unchanged. Clear commercial data after failed refresh to avoid displaying revoked information.

## Implementation and verification sequence

1. Add additive schema, scoped API, state transitions, entitlement calculation and backend regression tests.
2. Add shared Flutter commercial entry/history screen and HO/PM navigation with widget coverage.
3. Review both sides against the API contract, including numeric limits and response loss.
4. Run the complete backend suite, Flutter analysis and Flutter widget tests; build available native targets as practical.
5. Update README and pending_works.md with actual results and remaining business/device prerequisites.

Acceptance includes historical rate preservation, one active revision, stale approval conflicts, unauthorized/revoked PM denial, contractor isolation, exact variation incorporation, stable retries and unchanged historical claim/posting regressions. Automated tests do not replace Windows or physical-device acceptance.

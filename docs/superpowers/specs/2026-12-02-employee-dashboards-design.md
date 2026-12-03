# Employee role dashboards

## Scope

After the commercial milestone, complete the remaining employee dashboard foundation using implemented claim and commercial workflows. User reiterated continuation on 2 December 2026. Keep existing role authorization, project/building selection, server claim scope and contractor isolation.

## Approach

A new summary API would duplicate the existing scoped claim query and require additional authorization and cache handling. A local dashboard derived from already-authorized, freshly retrieved claim data is sufficient for this pilot. Use a separate reusable Flutter widget and pure summary/filter functions, integrated into the current ledger.

Summaries and filters apply to the selected project/building and say so. Technician sees personal claim status and separately labeled local unsynced claims. Supervisor and Site Engineer see their current decision queue. PM sees assigned-project allowance status and PM decisions, with the existing commercial route available. Head Office sees approved claims awaiting payable status, payable claims awaiting payment and paid allowance values. Do not imply that material, attendance, certification or billing workflows exist.

## Behavior and integrity

Offer filters for all claims and the role's actionable decision queue, with useful paid/unpaid or payable filters as appropriate. Reviewer identity and claim state determine actionability; summary filters never grant authority. Keep server-side checks on every existing decision. A local unsynced claim is not a submitted claim or a paid cost. Use exact integer arithmetic for amounts.

Reset dashboard filters on account/project changes. Existing refresh clears server data before permission checks, and failed/revoked refresh must not leave a separate summary cache. Contractor sign-in remains on its separate package screen without employee dashboards or claim fetching.

## Verification

Widget tests cover role-specific headings/counts, selected-location filtering, actionable states, local versus server claims, narrow layouts and filter reset/account isolation. Run all Flutter tests and analysis. Finish Android, macOS and iPhone simulator builds for the combined commercial/dashboard increment. Windows and physical-device workflows remain distinct acceptance tasks.

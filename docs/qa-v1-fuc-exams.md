# ClassSync #120: FUC and exam reliability

Scope: v0.5 readiness, issue #120. This supplements the Portal integration
contract in [isep-portal.md](isep-portal.md) and preserves the FUC v10,
authenticated edition-calendar, WebForms filter allowlist, and partial-cache
recovery introduced before this issue.

## Regression contract

- A grade estimate requires confirmed weights adding to 100% (only small
  rounding tolerance), finite values/thresholds on the 0–20 scale, unique
  component identities, and compatible known course codes, academic years,
  mapped subject IDs and course-plan contexts.
  An invalid/incomplete structure explicitly declines to calculate; it is
  not a valid but unreachable grade target. Zero is a published mark; a
  missing mark remains unknown, including non-repeatable coursework (NR).
- Required averages are weighted over remaining components and must satisfy
  the overall target and each individual component minimum. A low completed
  NR/component mark below its minimum blocks the target. An imported exam
  alternative is not silently combined with a complete continuous assessment
  scheme. Partial coursework plus EG continues to require the precise
  published additive formula.
- Formula labels and published marks are linked only when unambiguous in the
  same edition/year and compatible course identities. Unknown or conflicting
  weight/grade evidence remains visible without an estimate. A user-confirmed
  legacy FUC is still subject to these structural checks.
- Exam dates and eligibility never establish registration. Exact provider
  IDs must corroborate subject, season and any available date/time; a
  date-only fallback cannot choose among several same-day sittings. Calendar
  copies merge only with compatible evidence and never an ambiguous alias.
  This is checked even when processing a partial refresh: one wildcard-room
  cached slot must not hide two distinct sittings sharing its start time;
  independent records from the same feed retain their provider identities.
- Normal, Recurso and Especial filters are distinct. Contradictory selected
  seasons and conflicting duplicate provider IDs are partial evidence, not
  successful complete reads. Transport failures after a valid view retain
  verified rows and cease filter POSTs; authorization failures continue to
  abort authenticated reads. Only explicit positive registration status
  phrases count as registered. A partial response does not delete older rows
  or advance the full-list verification cursor. Provenance links remain on
  their records.

## Synthetic test coverage

Run with the repository's normal Flutter toolchain:

```sh
cd apps/client
flutter test test/domain/grade_formula_reliability_test.dart   test/domain/academic_hub_models_test.dart   test/core/isep_portal_parser_test.dart   test/core/strict_isep_portal_parser_test.dart   test/core/portal_edition_exam_calendar_test.dart   test/core/academic_sync_service_test.dart   test/features/academic_reading_preview_test.dart
flutter analyze
flutter test
```

The fixtures exercise decimal NR/EG coefficients, weighted remaining minima,
zero versus missing marks, incomplete percentages, malformed/contradictory
minima, conflicting identities, season/date distinctions, absent registration
proof, partial reads after a 503 and duplicate calendar alias evidence. These
fixtures are synthetic, not based on student records.

## Read-only live acceptance checklist (still required)

Use a separately authorized isolated QA profile and actual application entry
point on Windows first; repeat affected visual checks on iOS. Use an existing
approved secure sign-in or let the owner enter credentials. Do not copy
credentials, cookies, HTML, academic marks, course names/IDs, screenshots
containing records, or personal URLs into logs, issues or commits. The
student may use the official Portal UI to inspect source records, but **do
not** click registration/payment/confirmation controls. The app can only use
the existing verified read-only filter POSTs.

1. Choose at least three current-year, verified enrolled course editions:
   one complete coursework formula, one with decimal or differing component
   minima, and one with non-repeatable coursework plus EG if available.
   Compare the FUC year, weights, minima, and named components side by side
   with the app solely in memory. Confirm missing/ambiguous grades are not
   linked; if sufficient scores exist verify the weighted-average and
   required-average result independently. Confirm the FUC link opens the
   correct course fiche. Record only count tested, count matched, discrepancy
   category (if any), and pass/blocked verdict; if an example is absent,
   note unavailable rather than fabricating one.
2. Compare the authenticated calendar, timetable and edition calendars for
   multiple editions. Check Normal, Recurso and Especial when offered,
   including any overlapping date or multiple room display. Confirm duplicates
   are coalesced only with evidence, different sittings remain separate, and
   the source link opens the appropriate official page. Record counts per
   season and discrepancies with no names, dates, locations or identifiers.
3. On the registration page, use only read-only dropdowns for the current
   academic year and offered seasons. Compare status/window/date in ClassSync
   to explicit Portal information. Missing state stays unknown, notwithstanding
   the official policy on Normal. Do not register an exam or change eligibility.
4. If a read naturally fails, compare cached records/counts/source-link
   availability and full-list verification timestamps before/after; do not
   induce a production fault or repeat requests excessively. Use the synthetic
   503 and mismatched-selection fixture to verify failure handling when a
   natural failure is absent. After a later complete verified read, check
   partial indicators clear and the last full verification time advances.
5. Check UI labels distinguish unavailable estimate, unreachable target,
   missing mark, uncertain registration, and stale partial list. Check the
   app's actual entry point in a clean profile, then restore the previous
   profile without replacing the installed build unless separately authorized.

Acceptance is not complete until actual authorized read-only live comparison
and native QA have been performed. Existing prior live-test reports are not
proof that this patch works against today's Portal.

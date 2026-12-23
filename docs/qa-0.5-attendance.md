# v0.5 — timetable and attendance verification (#119)

Status: synthetic regression coverage; **live Portal QA is still required**
before closing this issue. Use the same signed candidate and normal ClassSync
entry point on Windows and iOS, with a consented test/student account and
isolated QA profile/backup. Do not replace the installed build or copy secure
storage, credentials, cookies, HTML receipts or personal academic records.

## Read-only checks

1. In Portal, verify the current academic year, enrolled edition identifiers and
   semester envelope from the official school calendar. Compare actual dated
   teaching sessions in the student's **personal Horário** with ClassSync on
   the same selected week. Do not use a room/teacher/class-group calendar as
   a personal denominator. Record only pass/fail, aggregate counts and masked
   fixture identifiers in any shared QA report.
2. Compare the first/last teaching week, month/year rollover, daylight-saving
   boundary (Europe/Lisbon), an officially empty/holiday week, a cancellation,
   a make-up session and concurrent or repeated timetable entries where the
   source exposes them. Confirm navigation requests Monday through Sunday for
   the exact selected week and that distinct editions cannot overwrite each
   other. Verify that genuinely empty weeks get a verification timestamp,
   whereas malformed/stale responses do not replace the prior saved week.
3. For each enrolled edition, compare official **Ficha do Aluno → Faltas**
   recorded `ResumoFaltas.Numero` for TP, PL and TC independently, where
   reported. Count distinct dated lessons from the full verified semester
   personal timetable per type (not weeks elapsed or hours).
   Exclude exceptional exams and cancelled lessons; count verified make-ups;
   exact duplicates count once. Unresolved conflicting overlaps, category
   labels or course mappings must not yield a derived allowance. Compare
   `floor(planned / 3)` separately for each type with ClassSync's allowed
   number, and check remaining/over-limit states. An aggregate-only, hours-only
   or ambiguous numerator must remain unknown at the type level; independently
   verified denominators can still be displayed. The figure is the **standard**
   rule; special statutes/individual exemptions are not inferred.
4. Open a week not previously cached: verify one targeted read rather than a
   whole-semester scan. Open it again while fresh, then after expiry; check
   section freshness and the full five-week window on Refresh All. In Absences,
   verify manual recheck requests the complete semester when an independent
   plan is needed; background aggregate polling preserves the original same-
   edition/term proven plan age, not old missed counts. An incomplete explicit
   plan recheck leaves the denominator unknown, keeps the verified numerator
   and permits a retry; a failed attendance source retains saved data.
5. Disconnect networking and navigate a cached week, then a different empty
   or never-cached week across semester rollover. Cached values keep their
   original age; absence of cached data is not evidence of no classes. Restore
   networking and reopen/refresh the visible section; only the relevant source
   and week should be refreshed. New term/edition must never inherit an old
   term's denominator. Confirm normal UI is usable, including TC labels and
   special-statute caveat.

## Evidence to retain

- Exact candidate SHA, platform/build, timezone and test date.
- Pass/fail/blocked per numbered check and redacted mismatch classification.
- No names, student numbers, grades, exact personal schedule, account tokens,
  or screenshots of private Portal records in the repository or GitHub.
- Record which live scenarios were unavailable rather than marking them passed.
  Synthetic unit/integration fixtures complement but cannot substitute for live
  Windows/iOS/Portal comparison.

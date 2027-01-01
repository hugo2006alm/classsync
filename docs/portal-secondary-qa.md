# Portal secondary-data validation (#122)

Scope: v0.5 / roadmap #118. This is a read-only adapter hardening and QA
checklist, not a new account integration or a verified live student result.

## Source and coverage

| Section | Current repository source | Evidence / limitation |
|---|---|---|
| Enrolment | Ficha do Aluno, read-only `getDisciplinesEvent`; exact latest academic-year roster and course-edition links; exact navigation-labelled table fallback | Reject ambiguous duplicate edition IDs, conflicting rows, nonconsecutive or conflicting year ranges and duplicate panel identity. A blank or incompletely scoped roster is not an authoritative empty roster; do not silently fall back to an older tab. |
| History and ECTS | Ficha do Aluno, read-only `getStudentFileEvent`; explicitly dated latest curriculum in `#accordionStudentFile`, or recognized historical table fallback | Never combine the unscoped duplicate. Reject ambiguous latest-year sections, invalid year ranges or published dates, duplicate curriculum containers, missing latest panel and conflicting identities. Totals are confirmed earned credits only (passed final result or explicit credit/recognition, not ECTS listed for a failed or unconfirmed attempt). Duplicate attempts of the same identifiable course count once; contradictory credit values are excluded. Course-context/identity ambiguity requires manual reconciliation, not a guessed total. |
| School calendar | `/intranet/educacao/ver_calendario_escolar.aspx` | Read official date ranges and explicit grouped rows; reject impossible/reversed dates and truncated rowspans. Different date ranges remain distinct. Separate from personal timetable and exams. |
| Notices | Discover exact human-readable electronic-notice navigation link; recognized notice table shape | Date + title/content; exact repeated records collapse; malformed/conflicting batches retain last copy. Current code has a local read flag; it must never change remote read state. A real authenticated empty, paginated, or differently shaped source must be reconciled before claiming supported. |
| Official lesson summaries | Discover `sumários` / `sumarios`; recognized summary table | Subject, date/time and text. Date-only or multiple compatible local lectures stay unmatched; malformed generated summary must not block importing official text. No generated-note overwrite, no reading transcript/tool instructions from Portal. |
| Finance | `/intranet/propinas/pedidorefmb.aspx`; authenticated read-only table `tbPlanoPagamentosTotal`; exact legacy financial-route labels | Validate full known plan grid; partial payment isn't paid solely because a date exists, unknown state isn't a payable debt. Same date+amount alone isn't identity. When explicit unique installment and amount/date corroborate a matching tuition document, keep plan key and merge only compatible state. Ambiguous overlapping evidence retains the prior batch, including matching tuition installment labels with a conflicting or absent date/amount. A banner about no current debt isn't proof of an empty installment plan/history. |

Public ISEP documentation confirms the **user-facing** Portal sections, not its
private HTML schema:

- [ISEP Portal tuition guidance](https://www.isep.ipp.pt/Page/ViewPage/divisao_academica_propina)
- [ISEP renewal/enrolment guidance](https://www.isep.ipp.pt/Page/ViewPage/divisao_academica_renovacao)
- [ISEP historical academic record and ECTS](https://www.isep.ipp.pt/Page/ViewPage/divisao_academica_prescricao)
- [ISEP assessment regulation, article 10 (final grades)](https://www.isep.ipp.pt/files/Regulamentos_DAC/Regulamento_1024-2021_Regulamento_Avaliacao_ISEP.pdf#page=5)

## Synthetic local acceptance

- New tests use only synthetic HTML/data; reject a mixed valid/malformed or
  conflicting batch, preserve exact duplicates once, reject false paid,
  debt-free-as-empty, implausible dates, ambiguous payment reconciliation and
  raw/short payment references.
- Finance due-date update replaces the previous scheduled alert. Unknown,
  cancelled and paid states do not schedule new payment alerts. A date-only
  deadline is not overdue during that day. Both due/daily variants cancel
  during cache repair, account change and removal. Removed records remain
  available for retry if notification cancellation itself fails.
- Finance failure preserves its previous successful verification time and
  records, while unrelated notices and school-calendar stages may succeed.
  Local repair is selective and can run offline. Existing account epoch/guard
  tests cover changed identity and blocking late stale writes.
- Stale/failed sections are not labelled as newly verified. The source-details
  sheet includes notices and lesson-summary health independently; dedicated
  navigation for those legacy record renderers is separate UX work.
- Lecture pipeline remains separate: `SyncController.run` starts academic
  refresh concurrently and catches failures before awaiting it, while
  `SyncCoordinator.run` still processes lectures. This is code-level evidence,
  not a production end-to-end account or native notification test.

## Read-only live gate (not performed in #122)

Use the actual app entry point with an authorized account and an isolated
temporary profile. Never record/export credentials, cookies, hidden fields,
student identifiers, private emails, names, actual assessments, amounts,
bank/reference data or full HTML. Compare on-device; save aggregate counts,
coarse stage result and sanitized shape identifiers only. No registration,
payment, generation of payment references, read-status change, external
notification, enrollment submission, Notion mutation or portal form action.

1. Start with an already authorized read-only account test, not a new sign-in
   on a personal device without permission. Confirm current academic year,
   course-edition identity and source URL path; count rows only. Compare the
   roster against Ficha do Aluno and the curriculum's actual awarded ECTS
   (including credited/failed/repeated/unknown rows). For multiple course plans
   or uncertain identity, retain prior data and record unsupported shape.
2. Compare the complete school calendar and grouped period boundaries, including
   exam-only windows, holidays and year changes; no invented event, no inferred
   registration or attendance entitlement. Verify selected official year.
3. Inspect electronic notice and lesson-summary navigation separately. If the
   page requires a selection, marks read on view, requires a postback outside
   the existing verified read-only allowlist, exposes pagination/partial
   records, or cannot establish a full list, stop and mark unverified. Do not
   follow attachments or save message text. A summary with no explicit time or
   two plausible local lectures must not match.
4. Open only the existing read-only tuition plan, not reference-generation or
   payment buttons. Reconcile all installments against the displayed year and
   paid/pending/partial/cancelled values, accrued interest and upcoming/due
   dates; same-date/same-amount documents need explicit linkage. Check plans
   from a new academic year for ID reuse before allowing reminder migration.
   If a short/reference-looking value leaks beyond the masked hint or a state
   is uncertain, fail QA. Verify that the private cache/changes and encrypted
   device payload contain no full reference; confirm finance is device-local.
5. On **synthetic test database only**, simulate charge paid/cancelled/removed,
   moved due date, disabled notifications, missing layout, and notification
   cancellation failure. Confirm scheduling and retry; test local reminder
   behavior and daylight-saving transition on real iOS/Windows separately.
   Do not pay a real charge or induce a real account state change for testing.
6. Reopen offline: show prior copy and independent freshness, no requests;
   simulate a failure in each source, force selected-section refresh and
   observe unrelated cache/cursors unaffected. Account switching only in the
   synthetic profile/test account, verifying old source cache/history/reminders
   gone while user tasks and unrelated source remain, and delayed refresh
   cannot reinsert old records. Restore/remove the isolated profile.
7. Test a real lecture-independent sync with fake failure at Portal boundary;
   do not publish or mutate a real lecture merely to prove this QA. Confirm
   tests/CI on Windows/iOS/Android and review exact integrated head before
   release. No claim of live compatibility until this checklist is complete.

Limitations: legacy finance views with no explicit installment/plan relationship,
unrecognized empty/paginated lists, and account role-specific paths fail closed.
Known plan IDs use installment label; cross-year migration needs explicit
official scope verification. Native background recurrence/timezone, cross-isolate
notification races and cache shapes remain real-platform release gates.

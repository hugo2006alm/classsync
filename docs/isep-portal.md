# ISEP Portal integration

New accounts enable Portal together with Moodle during setup or later under
**Settings → Connections → Use ISEP Portal and Moodle**. Existing accounts keep
their previous enabled state during upgrade. Disabling this switch stops Portal
requests, hides imported records and sections, cancels imported reminders, and
retains credentials in secure storage for a later return.

ClassSync uses a read-only adapter for the legacy ASP.NET WebForms Portal at
`https://portal.isep.ipp.pt/intranet/`. Portal credentials and cookies never
enter SQLite, diagnostics, relay plaintext, or source control. Username and
password may cross relay only inside account's opaque AES-256-GCM configuration
snapshot; cookies and Portal content never do.

## Authentication and session flow

The public login flow verified on 2026-09-08 is:

1. `GET /intranet/` to receive the session cookie plus WebForms hidden state.
2. `POST /intranet/` as `application/x-www-form-urlencoded`, percent-encoded
   with the login page's ISO-8859-1 character set, including all hidden inputs
   and:
   - `ctl00$ContentPlaceHolderMain$txtLoginISEP`
   - `ctl00$ContentPlaceHolderMain$txtPasswordISEP`
   - the image-button `.x` and `.y` fields
3. Follow at most five same-host HTTPS redirects and keep cookies in memory for
   that sync.
4. Detect the named ISEP sign-in controls to identify an incomplete or expired
   login. The authenticated account dashboard also contains a password field;
   its presence alone is not evidence of a rejected login. Guest pages never
   count as successful account authentication.

Each connection test clears previous cookies and dashboard state and submits
to the form action resolved against the final login-page URL.

For a local interactive diagnostic, run `pwsh -STA -File
apps/client/tool/portal_login_probe.ps1` from the repository root after
`flutter pub get`. This Windows window invokes the actual Dart adapter and
shows request paths, statuses, cookie names, safe layout shapes, and record
counts. Credentials travel over the child process's standard input, never
command-line arguments. After a successful test, the optional repeat-test login
is encrypted with Windows DPAPI for the current Windows user at
`%LOCALAPPDATA%\ClassSync\portal-probe.dpapi`; plaintext credentials, cookie
values, response bodies, and profile data are not logged or stored in the
repository. Use `-UseSaved` for another sanitized probe and `-ForgetSaved` to
delete the encrypted diagnostic login.

The submitted username is preserved exactly after trimming outer whitespace;
ClassSync does not add or remove the `@isep.ipp.pt` suffix. Portal pages declare
ISO-8859-1, so the adapter uses that charset for both login form submission and
response decoding before matching Portuguese navigation labels.
Browser-equivalent origin, referrer, language, and user-agent headers accompany
the login form.

The username and password are stored only in platform secure storage so a
background refresh can establish a new short-lived session. Login replays all
hidden WebForms fields, including `__VIEWSTATE` and `__EVENTVALIDATION` when
present. Both fields are required for the first connection. Later connection
tests may leave the password blank to reuse the device's stored password.
Academic-state-changing postbacks are not exposed in the UI.

ISEP's official FAQ states that the same institutional password is used for the
Portal, Moodle, email, and wireless network, and that changing it changes access
to all of them. ClassSync therefore presents one ISEP connection. The optional
separate Moodle account remains for external Moodle identities. See the
[ISEP password FAQ](https://faqs.isep.ipp.pt/index.php?action=overview).

## Feature route discovery

Authenticated route names differ by account role and Portal deployment. After
login, ClassSync discovers exact human-readable feature labels and rejects
matches based only on URL fragments or large menu text. The resolved URL is
retained as provenance:

- student record: `Ficha Aluno`, `Dados do Aluno`;
- timetable: `Horário`, `Ver Horário`;
- exam schedule: `calendário de exames`, `exames`;
- registration context: `inscrição em exames`, `inscrições em exames`;
- enrolment comes from `getDisciplinesEvent`, current grades from
  `getPartialGradesEvent`, and academic history from `getStudentFileEvent` on
  the student record page; consecutive, unambiguous academic-year labels and
  exactly one latest panel are required for year-scoped enrolment and history.
  A malformed year or truncated latest curriculum does not verify earlier data;
  the affected section fails independently and retains its previous snapshot;
- absences use the authenticated SERAA `GetStudentYearEditions` and
  `GetStudentAttendance` JSON methods;
- the school calendar uses the read-only
  `/intranet/educacao/ver_calendario_escolar.aspx` page;
- finance is loaded from the read-only
  `/intranet/propinas/pedidorefmb.aspx` page;
- evaluation rules: `ficha de unidade curricular`, `FUC`, `método de avaliação`.
- official lesson summaries: `sumários`, `sumarios`;
- electronic notices: `notificações eletrónicas`, `notificações`;
- legacy tuition fallback: `situação financeira`, `propinas`, `pagamentos`,
  `emolumentos`.

For the current academic year, ClassSync follows each exact enrolled course
edition to its official Ficha. If that edition page has no fiche link, it
uses the read-only FUC v10 route for the same edition identifier and requires
the official assessment grid and an explicit matching academic year. It reads
the published Pesos e Mínimos grid
directly, including decimal percentages and component minimums. A complete
unambiguous set of weights can be used without manual entry; a missing or
unrecognized grid is not a zero-weight scheme. Academic year, edition identity
and source link are retained. The separate Exame Global row can complete an
otherwise incomplete non-repeatable coursework scheme only when the official
final-grade formula explicitly assigns the same coefficients to those components
and the exam. A complete coursework scheme never counts the exam or subtotals
again. Older generic FUC tables still require confirmation. Official lesson
summaries are matched to local lectures only when subject and time corroborate;
a low lexical coverage score is shown for review and never overwrites generated
notes. Publicly verified Portal routes include `/intranet/`,
`/intranet/home/Guest.aspx`, and `/intranet/ver_horario/ver_horario.aspx`; the
last route is also the authenticated student calendar when it includes the
student query parameter. Calendar events are read from its bounded static
`getEventData` literal without evaluating JavaScript. Exceptional-season events
are cached as both timetable entries and evaluations, including all rooms.
Current-grade components are read from the bounded `detailsDialog` data grammar
without evaluating JavaScript. Student JSON methods tolerate the Portal's
legacy Latin-1 response bytes before strict schema validation. The same strict
UTF-8-then-Latin-1 decoding applies to SERAA attendance JSON, so Portuguese
subject and teaching-period names retain their accents.
Academic history is read from the latest explicitly dated curriculum section in
the student-file accordion. The Portal also emits an unscoped curriculum block
that repeats completed units; combining both blocks duplicates grades and ECTS,
so ClassSync deliberately ignores that unscoped copy.

## Parsing and failure behavior

All selectors, header aliases, date/decimal normalization, registration-state
mapping, and stable external IDs live in `IsepPortalParser`. Parser tests use
sanitized representative fixtures. If required columns disappear or no valid
rows can be produced, the adapter raises `portal_layout_changed`; ClassSync
keeps the last complete cache and never saves a partial replacement.

Finance records require a transaction amount or date; exam registrations require
a reported state, date/window, or recognized exam season. Form labels and menu
text are rejected even when a table has plausible column headers. Money parsing
accepts numeric amounts, not academic years such as `2026/2027`; `Por pagar` is
pending rather than paid.

On startup and before academic sync, cached records with these identifiable
parsing errors are removed together with their change history and reminders.
This repair runs offline and is not suppressed by the old one-time cleanup
marker. Failed reminder cancellation retains the row for retry; UI and search
exclude it immediately. Affected stage freshness markers are cleared to permit
a new fetch. Valid records and user-created tasks are preserved. Local search
uses readable content fields rather than raw JSON, excluding internal IDs, URLs,
provenance and payment-reference hints from search evidence.

GET requests retry twice after transport failures. Responses are streamed with
a 2 MiB ceiling. Redirects and discovered links must remain on
`https://portal.isep.ipp.pt`; cookies are never attached to another host.

Portal refresh is independent from Fireflies → Gemini → Notion. A Portal
failure cannot stop lecture discovery, classification, summarization, or
publication.

Portal stages refresh independently. Timetable, exams, notices, and absences
expire after 30 minutes; grades and finance after 6 hours; enrolment, history,
FUC context, summaries, and the school calendar after 24 hours. Opening
Academic paints the confirmed local snapshot first. With automatic sync enabled,
foreground visits, resume and network recovery refresh affected sections when
they are missing, due, or last failed. Known-offline automatic requests do not
make calls. A transient source read can retry once (450 ms, or a short server
Retry-After); authentication, server-declared longer waits, invalid layouts and
writes are not replayed. A verified live session is reused only for the same
source identity and database account epoch; response data pages are invalidated.
**Refresh section** requests only the current section. To force a full check,
open **Sources and freshness → Refresh all sources**. Distinct scopes are queued
behind active requests so a manual request is not silently discarded. The active Academic section is re-evaluated between
requests so its next pending stage moves first without cancelling in-flight
work. A timetable refresh calls Portal's read-only calendar methods for the
selected week and the following four weeks during full sync. Navigating to a
missing week requests only that week; successful empty weeks are cached too.
The section shows its own saved verification time, not another week's time.
Week boundaries and navigation use civil calendar dates (including daylight
saving changes), not elapsed 168-hour durations. Portal's JavaScript date
rollover at month boundaries is parsed with bounded JavaScript-compatible
semantics. A recognized empty week is valid; malformed sibling events,
contradictory empty/populated data, inconsistent occurrence IDs and unverified
week dates are not. A failed read does not replace the saved week.

Attendance keeps TP, PL and TC (field classes) separate. Under article 10(2)(b) of
the [ISEP Assessment Regulation](https://www.isep.ipp.pt/files/Regulamentos_DAC/Regulamento_1024-2021_Regulamento_Avaliacao_ISEP.pdf#page=5),
the standard limit is floor(full semester classes / 3) **for each** type, not a
pooled total or a percentage of classes elapsed. A student at exactly one third
has reached but not exceeded the limit. Special statutes can differ. The app
uses explicit class plans when available; otherwise it reads every week of the
matching academic year and semester in the enrolled student's personal
timetable. A dated semester row on the official calendar bounds the search even
when its teaching blocks are separate rows; exam-only rows do not establish a
semester. Exact edition/type matching, duplicate slots, explicit
cancellations and make-up sessions are treated separately. A lesson type such as
`TP cancelada` marks a cancellation even without a separate `data-cancelled`
flag. Exact duplicates
count once; unresolved overlapping intervals of the same course/type and
ambiguous course editions or unknown class types do not produce a timetable
allowance. Independent explicit Portal plans remain authoritative when
consistent with recorded counts. Weeks and subject mappings that cannot be
confirmed do not produce an allowance, nor do hours
without a verifiable number of classes. Even when SERAA only supplies aggregate
absences, the app still obtains per-type plans and caps from the personal
timetable; it never distributes the aggregate across types. The official Ficha do Aluno labels each
SERAA lesson-type row with its `Id` (when explicitly `TP`, `PL`, or
`TC`). The corresponding `ResumoFaltas.Numero` is the absence count;
late arrivals and excused absences shown separately are not added to it.
`CDET`, unknown or contradictory category labels cannot establish counts;
repeated official group rows are rejected rather than summed. Otherwise identical
rows require distinct group IDs, regardless of JSON key order. Same-name
course editions retain separate records. Ordinary aggregate refreshes may retain the
proven same-edition, same-term plan for up to seven days, but never borrow an
old missed count. A requested full plan recheck that cannot reconfirm a
denominator shows it as unknown while retaining newly verified official counts;
a failed official attendance source read retains the previous saved record
with its original verification time. Incomplete plans can retry when the
section is revisited after 15 minutes. Full plans use a 24-hour interval unless
the user explicitly refreshes Absences. See [the read-only QA checklist](qa-0.5-attendance.md).

When the full exam calendar is not exposed or its layout cannot be verified,
ClassSync combines dated personal timetable exams and dates from the official
calendar tab of verified current-year course editions. An edition calendar is
partial evidence, not proof of a complete personal calendar or registration.
Matching course, season and start time avoids duplicate entries while keeping
saved reminders. A partial read cannot erase an authoritative full calendar.
The schedule, registration list and Moodle retain separate verification states.

Exam registration is read-only. The known Portal page is
/intranet/exames/inscricao.aspx. ClassSync may submit only its verified year and
season filter controls, never an enrollment action. The verified POST must use
the same official page with the form's viewstate and inert WebForms metadata;
other form data is not forwarded, and a redirect cannot replay the POST.
The [official ISEP policy](https://www.isep.ipp.pt/Page/ViewPage/divisao_academica_exames)
makes Normal registration automatic for eligible students. ClassSync reads the
Normal, Recurso and Especial views using Portal's confirmed read-only filter.
The request has the exact dropdown event target and includes only the approved
page-global context controls from the current authenticated form, with no row,
payment, or confirmation fields. It never infers any student's eligibility.
Distinct season filters are verified separately. If a Portal error leaves
one season unconfirmed, a fresh form is read for the next season; successful
evidence is displayed as partial and never erases previously verified rows.
ClassSync records the
Portal-reported state, opening/closing window, exam date, and fee when present,
but never interprets a timetable row as proof of registration and exposes no
generic Portal write action. Registration reminders point the student back to
the authoritative Portal page. The parser accepts WebForms grids whose first
row is a title followed by the real headers, including Portal labels such as
`Época de exame`, `Situação da inscrição`, and `Data limite de inscrição`.
An explicit no-active-registration-period message is treated as an empty valid
result; unrelated layout or menu tables still fail closed. An authenticated selected
season's exact official grid may contain roster placeholders even without
exams. ClassSync keeps only rows with a valid date, registration window or
explicit registration state. Fees, season labels and checkboxes alone do not
establish an exam or registration.

## Tuition, fees, and payments

ClassSync reads the authenticated Portal financial page when it is available,
including every row of `tbPlanoPagamentosTotal`, not only the currently payable
document. It stores a stable charge identity, description, academic year,
installment, amount, outstanding balance, due/paid dates, state, and
late-interest marker. A changed amount, due date, or state is retained in local
academic history rather than duplicated.

Finance is strictly read-only. It opens the trusted Portal page and can schedule
a local reminder before a due date plus an optional daily 09:00 reminder from
the due date onward. A charge reported paid or cancelled stops all its scheduled
reminders on the next refresh. ClassSync never starts or guarantees a payment
and never stores card or banking credentials.

Payment references are sensitive. Complete references never enter cached
records, device-sync payloads, the relay, or diagnostics. The UI keeps only a
masked final-four-character hint for recognising an item before opening Portal.

## Known limitations

- Authentication and account-only pages need validation against a real student
  account after each Portal deployment; no production credentials are used by
  automated tests.
- Pages requiring a course/year selection may need a WebForms postback before
  their result table is available. The adapter supports that protocol, but this
  release does not guess account-specific selection values.
- Portal is unofficial HTML integration. Layout changes are expected to fail
  closed until sanitized fixtures and centralized parsers are updated.

ISEP documents that Portal provides enrolment, exam registration, grades,
certificates, and payment references in its
[student welcome manual](https://www.isep.ipp.pt/files/isep_manual_acolhimento_25_26.pdf).

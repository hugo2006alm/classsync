# #124. Academic-device synchronization implementation and acceptance plan

**Status**: implementation plan; the isolated `academic` relay scope is the
first, transport-only change. Nothing here claims that real student data or
physical devices have been synchronized. Related roadmap items: #118, #125,
#126. Preserve the existing local-first Flutter/Worker/Drift architecture.

## Ownership inventory

| Data | Current storage/write path | Contract for v0.6 |
|---|---|---|
| Manual evaluations and grades | `AcademicCacheRecords`, manual source; `AcademicSyncService.addManualEvaluation/addManualGrade` | Account-owned; stable UUIDs, editable/deletable, offline sync. Never coerce unknown grades into zero or manual into verified official. |
| Lecture-generated tasks | Existing jobs v2 snapshot + manual lecture-task rows | Continue current wire contract while migrating typed user edits, completion and dismissal to academic overlays. Transcript supporting segments and summaries remain local. Ignore-by-recording continues to outrank stale derived tasks. |
| Manual subject mappings | `setMoodleCourseSubject` updates cached course and dependent rows | Store only explicit mapping from a provider-scoped verified identity to canonical Notion subject ID. Never send provider cache/course title, roster, or credentials. Verify mapping belongs to the currently configured provider identity before applying; imported records stay local. |
| User reminder preferences | `setEvaluationTypeReminder`, `setEvaluationReminder`, academic update preference; tuition reminders | Type defaults and explicit per-record timing choices sync as user intent, not OS schedules. Imported record keys need provider identity scoping and exact evidence before overlay apply; ambiguous keys stay unresolved. Per-device enablement, OS permissions, delivered/scheduled IDs, snoozes, and notification history stay local. |
| Imported Portal/Moodle/FUC content, formula/marks evidence, timetable/exam/finance/announcement caches | Academic sync service; source cache replacement, account epoch | Local-only. No API payload, grades imported from providers, institution identity metadata, notices, history, diagnostics, or cache freshness in the snapshot. An explicit formula confirmation is tied to exact source identity and formula fingerprint; do not turn it into an account-wide grade formula unless both match. |
| Keys, transcripts, prompts, content, local artifacts | Secure store and local DB | No new import/export of credentials or lecture evidence; existing encrypted config recovery unchanged. Device preferences and secure store remain local. |

## Incremental delivery

1. **124a. Transport**: allow `academic` independently of `jobs` and `config`,
   share the established authenticated, bounded, opaque revision endpoint. No
   D1 migration needed. Real-runtime D1 tests must show concurrent first writes,
   stale revisions, account boundaries, legacy-scope replacement and over-limit
   failures without altering the academic snapshot.
2. **124b. Typed domain, persistent state and migration**: strict versioned
   envelope with account/scope binding checked after decryption (use AES-GCM
   associated data with a separate academic protocol identifier; no change to
   legacy encryption), allowlisted record types and fields. Test unsupported
   schema, malformed/unknown values, duplicate keys, identity cross-checks,
   account mismatch, oversized payload, missing-field vs explicit-null and
   deterministic canonical byte encoding. Never accept arbitrary record maps.
   Add a Drift migration with user-owned rows and durable mutation versions,
   tombstones, conflict values, account owner, and protocol metadata. Regenerate
   Drift output via the project's tool; upgrade from v11 in a real local DB.
   Persist user edits and their causal metadata atomically. First migration seeds
   existing eligible manual records and never uploads cached provider data.
3. **124c. Actual service/actions**: explicit domain commands for create/edit/
   delete and overlays, including migration of lecture user edits and status.
   Sync asynchronously after local durable writes and with normal recovery;
   avoid concurrent local/account-switch operations with an identity guard.
   Read/validate/decrypt entire snapshot before applying any records, merge in
   one local transaction, compare canonical state, write with exact revision,
   retry bounded on HTTP 409 and re-read/merge (no blind force). A failed upload
   must leave local intent durable. New remote writes must not erase unrelated
   valid data, and missing fields/empty snapshots must not replace good data.
   Integrate reminder reconciliation after DB commit using stable local IDs:
   cancel/recreate only the same deterministic ID, respect per-device permission,
   don't request permission or send an immediate notification from a passive
   sync, and reconcile startup/retry idempotently.
4. **124d. Real supported native candidate**: run regression suite and builds
   on Windows/iOS/Android; with explicit QA authorization, a synthetic paired
   account on Windows and iPhone (never the production account) verifies create,
   edit, offline update, concurrent same/different fields, delete, reconnect,
   process kill/retry, local reminder behavior and account switching. Repeat on
   supported installed versions, and verify device isolation. #125 covers
   physical device lifecycle/widget validation; #126 backup/recovery/revocation.

## Conflict, downgrade and bounds invariants

Use causally versioned changes, not device wall-clock order. A stable device
writer identity and monotonic durable sequence identify mutations. Compare
per-record/field causal versions; disjoint edits commute. For concurrent edits
on the same semantic field, retain both values and surface a deterministic
conflict with an explicit resolution that causally supersedes both; no silent
last-clock-wins. Fields that jointly define an invariant (e.g. a grade/max or
start/end interval) resolve as a group. Deletion is a durable tombstone; a
concurrent or stale edit must not resurrect the deleted identity. Preserve
conflicting offline edit information for review, with restore as an explicit
new identity or causal resolution. Never infer deletion from a missing row.
Avoid tombstone expiry without an authenticated peer-acknowledgement protocol:
that belongs with #126 and cannot be inferred just from elapsed time.

Keep account-wide payloads bounded below the existing relay's 700 KiB encoded
ciphertext cap (e.g. 512 KiB plaintext UTF-8, leaving AES-GCM/base64 overhead),
with limits on record count, key/title/description lengths, field counts and
causal metadata. On overflow leave both local state and previous remote revision
intact and expose an actionable recovery/export path; do not `take(n)` and
replace the snapshot. Bound contention retries; slower or offline devices must
not defeat causal merge. A downgrade must continue to preserve remote academic
scope; old clients cannot publish academic edits to that scope. New clients
recognize unsupported versions or unavailable scope and fail closed (no fallback
into legacy jobs/config). Upgrading a legacy device must reconcile its existing
manual data as migration inputs, not overwrite remote state; tombstones still
win, and conflicting legacy values remain available for review. Explicitly test
recovering a restored older DB and sequence reuse; a newly minted writer
identity is required when a durable sequence cannot be safely resumed.

## #125/#126 coordination and acceptance limits

- Screens and widgets should consume the same canonical local database, after
  reconciliation; don't expose decrypted snapshot data through widgets or logs.
  iOS physical install/update/resume/offline/Keychain/App Group tests remain
  mandatory, not inferred from simulator or packaging CI.
- #126 backup must reuse the strict user-owned state codec and preserve causal
  history/tombstones, with integrity/authenticated encryption and explicit
  restore preview. Recovery code currently authorizes the shared account;
  disconnect is local and cannot revoke another device. Do not claim individual
  revocation until #126 establishes an authenticated independent-device model
  and tests stolen legacy credentials against both read and write. Do not change
  account identity, wipe data, alter Notion schema, or deploy as part of this
  isolated transport patch.
- Before each PR, record exact base, tree, tests, native CI, actual QA limits.
  Only close #124 after physical cross-device acceptance and no silent data loss.

## Implementation checkpoint: #124b domain/transport foundation

The small follow-on slice implements `AcademicSnapshot` for manual evaluations
and manual grades, plus `AccountSyncClient.readAcademicSnapshot` and
`writeAcademicSnapshot`. This is not a migration or user-facing feature yet.
Tests use synthetic data, exercise deterministic merge in all three-device
orders, independent groups, equal-value concurrency, explicit conflict
resolution, delete vs concurrent/stale updates, exact-null grades, strict
canonical JSON, bounds, and AES-GCM account/scope/revision binding via mocked
HTTP. The existing account/config/jobs regression suite must remain green.

Next: persist the immutable causal snapshot separately from existing imported
cache, with transactional projection and durable highest confirmed revision.
Validate ownership before applying or uploading, including during account
change; reject unexpected rollback rather than treating it as missing data.
Provide migration tests for existing manual records, preserving malformed legacy
entries as local-only review items rather than coercing or silently omitting
those values. Generate UUIDs for new manual records and a distinct writer per
safe local profile; preserve legacy manual identities and detect collisions
rather than reminting an identity already known remotely. The domain conflict
store is intentionally bounded; a restore must choose a new identity and
explicitly supply any missing groups. Do not copy previous deleted content back
from an older snapshot. Lecture edits, mappings and preferences are later typed
overlay kinds, gated on provider-specific identity and no evidence leakage.

## Implementation checkpoint: #124b durable state

An additive v12 Drift table now persists one account-bound typed snapshot,
writer UUID, mutation generation, highest observed remote revision and canonical
remote fingerprint. Initialization takes an explicit validated seed callback,
never auto-seeds at schema migration. Real SQLite tests cover legacy schema
preservation, atomic failed initialization, foreign owner/writer refusal, stale
concurrent generation, monotonic revisions, conflicting same-revision data,
restored writer detection, receipt after a newer local edit, and reopen of
clock/tombstone state. Generated Drift code was regenerated with the pinned
build_runner and formatted, not hand-edited. Existing old-version tests recreate
their actual old schemas by dropping the new table before setting user_version.

Next implementation slice: a strictly typed local manual evaluation/grade
migration and atomic projection adapter, plus a bounded retry orchestration that
uses the typed transport and prevents stale-account callbacks from applying.
The current checkpoint APIs are intentionally unused by production service
calls; they do not prove a real student account, native device or local
backup/downgrade path. Future restore/backup workflows must introduce a new
writer before edits whenever a prior sequence cannot be safely resumed.

Independent review also reproduced a canonical payload with speculative
unsupported top-level causal counters (a malformed writer could claim it saw an
unseen operation). The strict codec now requires the global clock to equal the
union of retained maximal mutation clocks and tombstones; red/green regression
and all existing vector-merge scenarios pass. This structural check does not
replace authenticated account-device identity or durable writer allocation.

## Implementation checkpoint: #124c manual data and guarded orchestration

The first integration slice uses `ManualAcademicSnapshotCodec`,
`ManualAcademicSnapshotRepository` and `ManualAcademicDeviceSyncService` with
no production caller. It maps only explicit user-authored evaluations/grades,
keeps unsupported legacy rows for review, projects atomically with the typed
checkpoint, rejects untracked legacy cache divergence or account change, and
retains conflicts outside ordinary grade/evaluation computation. Manual creation
now generates stable UUIDs. No provider cache, evidence or device preference is
added to the wire format. A transport privacy regression demonstrates HTTPS
validation and no redirects before sending the account bearer credential.

Two synthetic paired devices use separate real SQLite stores and real AES-GCM,
with a simulated HTTP relay using opaque snapshots and revisions. Coverage
includes create/edit/delete convergence, actual simultaneous CAS conflict,
concurrent user edit resolution, lost ACK without duplicate write, local edit
while upload is in flight, retry bound, stale session and old relay refusal.
These are not physical Windows/iPhone, real accounts, or a deployed Worker.

Remaining activation gates: visible conflict/migration-review actions, durable
reminder reconciliation independent of returned hints, manual CRUD in all UI
paths and offline-before-pairing behavior, lecture user task changes (not
transcript segments), supported provider-scoped user mappings and reminder
preferences, pairing/security/backup and physical platform QA. Preserve the
legacy device sync service until those are ready and test interruption at the
actual signed application's entry point before release.

## Implementation checkpoint: #124c gated manual workspace review

An internal provider (false by default, not a released setting) keeps all
new flows inactive in production. Its preview panel loads local data without
seeding, contacting the relay or deleting legacy credentials. Explicit
preparation leaves unsupported legacy records intact and presents their local
labels. No general repair or destructive cleanup is offered. A later
migration-recovery flow must support explicit, lossless field remediation.
Manual grade/evaluation create, edit and delete use exact owner/session,
writer identity and checkpoint generation, including hidden non-UI legacy
writers. The local view derives pending status from the canonical fingerprint
and confirmed revision on reopening, not an ephemeral receipt. The editor
preserves null marks separately from zero and unchanged date-time precision.

Conflicting groups show their actual variants, require a deliberate selection
per group, and cannot invent a mark. A concurrent delete allows explicitly
keeping the tombstone or creating a new identity using independently selected
surviving fields plus user-entered missing data; the old tombstone is retired
in the same SQLite transaction. Conflicted entries remain out of ordinary
grade/evaluation results until resolved. Session or generation errors clear
stale UI and permit a read-only reopen; no exception payloads are shown.
No implicit network action or OS notification permission request is triggered.

The preview is not a release candidate: reminder options are stored but
scheduling needs durable reconciliation; imported reminder defaults are
temporarily unavailable in review mode. Unpaired offline editing continues on
the existing production UI; a complete paired/unpaired lifecycle must migrate
or recover checkpoint safely, never toggle off around an existing checkpoint.
No overlay data, user account, native installation, release or production
deployment was used. Synthetic SQLite tests exercise the real controller and
legacy public service guard; Flutter widget tests cover deliberate choices,
deletion restore, local-only preparation, zero/null distinction, sanitized
failure and long conflict text at 320/390/1280 logical pixels. The full portable
suite and analyzer run before any later native CI and synthetic paired-device QA.

## Implementation checkpoint: #124c durable manual reminder reconciliation

A separate local-only reconciler derives desired notifications from *all*
persisted manual evaluation records, including tombstones and conflicts;
it does not depend on transient changed-key lists or network receipts. The
existing deterministic legacy numeric ID and navigation section are retained.
The new pending payload adds a canonical hash of key/title/UTC due instant,
so a restart can distinguish unchanged scheduled requests from legacy or
changed ones without a second OS request. Before cancellation and scheduling,
inspect native pending IDs and exact payload ownership; never overwrite another
request or guess from a missing payload. Distinct live records colliding at
the numeric ID defer rather than overwrite; a retired tombstone does not
permanently block a sole active record. A final fresh pending inventory is
required before reporting successful reconciliation. Missing/readback-failed
requests retry from the durable state, not wall-clock heuristics. For iOS
reserve the platform's 64-request capacity for other pending notifications,
then schedule the nearest eligible manual deadlines; test late arrivals
before scheduling. Local device notification disablement cancels only known
manual requests without changing the account-owned reminder choice.
No permission prompt, relay request, native OS use or live account is involved.

A synthetic native driver plus real SQLite verifies legacy upgrade, restart
idempotence, time/title change, delete/conflict cancellation, off/past,
local preference isolation, capacity and collisions, cancellation failures,
missing schedule readback, session change, and inventory changes before local
effects. The in-process account guard covers the OS effects (not an open DB
transaction) and rechecks durable writer/generation, session and preference
before/after effects. Native APIs do not expose an atomic compare-and-cancel
operation; background isolate overlap, OS pending payload fidelity, native
permission/deep-link behavior, account forget/restore and previous-owner
cleanup remain required activation tests. The reconciler has **no released
caller**. Integrate post-commit/startup/reconnect/preference triggers only
after those lifecycle safeguards and remaining typed overlays are ready.

## #124c overlay protocol: relay-before-client prerequisite

Academic snapshots may introduce a second strictly typed user-intent wire
version while legacy manual-only version 1 stays byte-compatible. Before any
v2 client is allowed to write, ship this academic-only relay guard: validate
safe revision bounds and allow only academic schema 1 or 2; reject a lower
schema even when the caller provides the exact current revision, returning
HTTP 412 without replacing the stored ciphertext. Preserve CAS handling for
concurrent revisions and the existing config/jobs scope behavior. The opaque
relay does not inspect plaintext, so it cannot validate an authorized peer's
semantic content; account/device authorization and authenticated client
decoding remain necessary.

Authenticated academic GET advertises capability via
`x-classsync-academic-max-schema: 2` without changing the existing v1 JSON
shape, including the absent snapshot's exact `{"revision":0}`. A v2 publisher
must use this capability bound to its exact HTTPS endpoint, account and observed
revision before sending v2. Old relays having the academic endpoint but not the
downgrade guard must never receive v2. A future version >2 requires a new
relay-first explicitly reviewed extension. Native CI and actual staging
capability readback are mandatory before any real activation. No deployment
is part of this source checkpoint.

Real isolated Worker/D1 regression: the old relay returned 200 when a v1 write
with the correct base revision attempted to overwrite stored v2 (red); the
guard returns 412, leaves the original v2 data intact, preserves 409 stale CAS,
rejects invalid/future schema or overflowing revision, and permits legacy
config/jobs schema changes unchanged. Full local runtime suite and TypeScript
check verified; only Wrangler dry-run was used.

## #124c overlay protocol: typed v2 client foundation

Keep the canonical v1 manual-only bytes, causal clocks and old fingerprints
exactly compatible. A snapshot only becomes v2 when an explicit user intent
exists. Its AES-GCM associated data and outer schema metadata bind the exact
version as well as scope, owner and revision. A v1-only peer refuses v2 rather
than treating it as empty data. The v2 writer requires a private typed
`AcademicSnapshotRead` capability object issued by the exact authenticated
HTTPS read; destination, account and observed revision must agree. A legacy
relay without the prerequisite monotonic guard cannot receive v2. HTTP 412
requires a version update, not a 409 retry. This is source-only and still
requires a verified relay-first staging rollout.

User intent is represented by a strict semantic discriminant, scoped opaque
target, explicit set/inherit mode, and bounded typed value. Supported kinds:
evaluation type reminder and provider update preferences, verified Moodle
course-to-subject mapping, verified imported evaluation reminder, and explicit
lecture title/description/deadline/completion or dismissal. Distinct fields
have deterministic singleton causal identities and commute; same-field
concurrent edits are retained, and resolution must choose an actual saved
alternative. Explicit off/null, zero, inherit, and missing remain distinct;
reset uses a causal inherit value, never a permanent singleton tombstone.
Opaque target handles use domain-separated HMAC of account, exact verified
provider origin/user/course/assignment or Portal edition/season/event, or
exact lecture job/task identity and the account key. Scoped edit commands
require a handle matched to their source domain, target, paired account and
key, as well as the durable writer/generation/session CAS. The handle is
local-only, not evidence that an unverified provider row exists. A rekey
must preserve or explicitly rebind target identities (#126); never rotate
a key around saved overlays without a recovery protocol.

The independent projections look up only a current verified local source
target, require locally available subject identity, refuse partial conflicting
lecture values and never revive ignored recordings. Generated lecture baseline
content/evidence stays local; the overlay includes only deliberate changes.
Existing jobs v2 continues its contract. The legacy preference candidate
adapter recognizes exact explicit manual reminder/update records only. It
does not infer an "off" choice from absent rows or migrate ambiguous
`userEdited` flags, generated titles/descriptions, automatic mapping flags,
transcript content or provider reminders. These need explicit migration
review and actual provider identity binding. Manual evaluation/grade
projection ignores intents so they cannot write imported rows, while causal
state and pending status retain them.

The typed repository has guarded local explicit commands but no production
caller; the internal manual preview does not apply or edit other intents yet.
Provider-scoped capture from authenticated Moodle/Portal calls, conflict/
migration review UI for intents, legacy jobs overlap and account lifecycle
still require integration. Native notification payload navigation now strips
only the exact versioned fingerprint suffix so the old record identity is
preserved. Tests use synthetic SQLite peers, actual AES-GCM, mock HTTP and
pure projections; no user account, private data, native notification action
or production endpoint. Full suite and native CI/physical QA remain gated.

## #124c verified Moodle context and global choice review

The internal preview now exposes global Portal/Moodle update preferences and
per-evaluation-type reminder defaults for explicit creation/edit, retained
conflict resolution, and opt-in migration of exact existing preferences. Legacy
notification keys `portalNotification` and `moodleAnnouncement` are recognized;
absence is not an implicit off choice. Source records remain intact. Migration
rechecks the original row inside the owner-bound transaction and refuses an
existing choice; legacy preference mutation paths reject a prepared checkpoint.
The preview remains disabled by default; displayed preferences do not yet change
source-alert or native reminder behavior.

Moodle's scoped handles are now captured only after authenticated site identity
and a successfully completed, saved enrollment/assignment feed agree. The
short-lived scope rechecks the credential, provider identity, database owner
and epoch, and exact saved source row; a partial, malformed, rejected or
cache-only feed cannot produce a handle. A refresh/reconnect invalidates the
prior scope. Its opaque account-keyed handle remains an in-memory capability;
no provider token or raw identity is serialized into the wire payload. Scoped
writes and conflict resolution require re-verification before and after the
local transaction's projection, and a mismatch rolls back the edit rather
than overwriting another account's data. Re-opening with cached data alone
requires a fresh verified source before scoped editing.

Synthetic HTTP/SQLite tests exercise the real synchronization entry, malformed
and incomplete provider responses, credential/owner/epoch change, transaction
rollback, and explicit migration/choice constraints. Widget tests cover narrow
mobile widths, deliberate conflict selection, a zero-minute reminder and the
opaque scoped count. This is source-only: Portal/lecture verified capture,
scoped review UI, projection to actual reminder/alert/lecture callers, native
permissions and lifecycle, backup/rekey and physical Windows/iOS QA remain. No
production sync, personal account use or native notification action was run.

## #124c verified Portal edition context

The existing display parser's loose student-number extraction is not identity
proof. The overlay scope instead accepts a unique provider `cuser` from a
successful authenticated personal student-record read, on the exact trusted
HTTPS own-student route explicitly linked by the dashboard without alternate
identity/query ambiguity. Only direct exact active-year enrollment edition
links and already validated official edition calendar cards can establish
individual exam targets; name-only/timetable aliases, unrelated origins,
unknown seasons and ambiguous copies cannot. No additional provider request
was introduced. A partial overall calendar may still prove the exact
individual edition receipt; it cannot prove the rest of the calendar or any
exam registration state. A moved event with a changed provider receipt stays
unapplied rather than being guessed onto a new date.

The scope is process-local, bound to the exact authenticated credential pair,
paired account key, database epoch and the current saved row. Both a replaced
password and same-proof duplicate calendar rows reject scoped mutation. The
old handle is revoked on refresh/reconnect/session failure, disposal or
explicit proof invalidation. The raw provider `cuser`, credential fingerprint,
and calendar evidence are never serialized to the account snapshot. Only the
opaque, account-keyed user intent can travel. Synthetic HTTP/SQLite exercises
the real Portal integration and academic sync, multiple seasons, alternate
student routes, forged evidence, credential change mid-transaction rollback,
and duplicate rows. Still no active UI projection, real portal account test,
actual native reminders or deployment.

## #124c verified lecture choices and atomic scoped edits

Lecture source identity uses the independently available exact local job/task
link. For Fireflies jobs the existing deterministic source UUID must agree with
the job's provider ID; manual imports must have their own canonical local UUID
and `manual:<id>` source. An available completed/duplicate job is required;
ignored, unfinished, unverified, leased or pending-replacement jobs cannot be
used to make or revive an overlay. A task's generated UUID must agree with its
source/action identity. If legacy edits changed title or deadline, an exact
original action in the existing local summary can confirm the UUID. Missing
or ambiguous evidence leaves the old task intact and unapplied, rather than
assuming that `userEdited` authored every field. The scope revalidates the
paired account/DB epoch, current task fingerprint and source before rendering
or committing a preview; a retained review cannot revive an ignored source.

Each deliberately selected title, description, deadline (including null) or
status is its own causal intent. Multiple fields from one deliberate edit
execute as a bounded atomic sequence inside the same guarded transaction:
each mutation preserves the database's exact one-writer-sequence invariant,
then a projection and a second source check complete before commit. No
relaxation of the writer guard; a duplicate, conflict, failed later choice,
or stale account/source rolls back the whole edit. Import-only writes refuse
any existing field. The source job, compatible legacy jobs-v2 task baseline,
and local evidence remain untouched. Existing jobs-v2 synchronization is
unchanged: new intent is a view, not a second publisher of generated evidence.
Legacy peers cannot interpret the v2 academic snapshot and must update rather
than overwriting it. Actual activation still needs a single UX entry for these
edits, durable lifecycle/rekey/backup and mixed-version native testing.

Synthetic two-device SQLite plus real AES-GCM/mock relay tests demonstrate
independent fields merging, explicit conflict selection, unchanged local job
and task evidence, no raw source IDs in the academic plaintext, null deadline,
rollback on stale owner, and refusal to revive an ignored job. A red regression
showed that applying two causal operations to the checkpoint in one sequence
step correctly failed; the new outer atomic sequence respects that guard and
passes. No personal data, native notification action or real relay was used.

## #124c recovered-writer lifecycle guard

An explicit, independently validated restore needs a fresh durable writer
before enabling offline edits. The isolated local recovery primitive
compare-and-swaps the exact owner-bound saved checkpoint, writer and
generation. It changes only the local writer and advances the generation;
the existing causal history, conflict values, tombstones, cache projection,
confirmed relay revision and fingerprint are retained. The next local edit
starts the new writer at sequence one. A stale selection or exhausted writer
limit refuses the change rather than trimming history. This does not detect
an arbitrary external rollback of both the DB and its trust state, validate a
backup file, rotate an account key, or enable any production restore flow.

A running preview sync pins both the exact paired session and the local
writer. It rechecks before each relay call and inside the guarded SQLite
receipt apply. An explicitly queued Sync now request stays bound to its
original writer. A previously started authorized request can still land
remotely; the stale callback cannot advance the recovered local watermark.
A fresh sync re-reads the existing authenticated revision without publishing
it again. Same-writer normal edits still survive and can be flushed.

Two red tests reproduce stale GET/PUT success on the prior implementation,
then verify refusal and normal retry with the fix. Further synthetic tests
cover an old queued action, a changed pairing, two on-disk SQLite backup
copies with concurrent offline changes and an advanced original writer,
and the saturated writer budget. The preview is still disabled. Native
lifecycle/reminder shutdown, backup validation and atomic installation,
uncertain external rollback, explicit purge/rekey/revocation, and
physical Windows/iPhone acceptance remain prerequisites.

## #124c preview network admission

The disabled workspace has no configured relay. Even if an internal review
build overrides the UI gate to inspect local records, a controller call cannot
fall back to the device's ordinary relay URL or the public production relay.
The preview can use an explicitly injected HTTPS validation endpoint and a
specific approved synthetic paired account only. The known production host
is refused regardless of path, port, letter case or DNS trailing dot. Do not
derive this capability from ordinary settings, a production recovery code or
an environment flag. The shipped provider does not instantiate it. A native
trial would still need an authorized isolated staging service, exact paired
synthetic credentials, capability verification and physical acceptance.

The local preview exposes no Sync now action and says that sync is unavailable.
Preparation and edits remain local even in the approved synthetic fixture;
a deliberate tap is required before authenticated HTTP. The regression
intercepts a request to the ordinary configured relay on the old behavior
without contacting it. The fixed version sends zero requests when unconfigured
or on another pairing, and exactly one mocked read to the approved fixture.
This is not a production feature flag or a deployment.

## #124c synthetic preview reminder lifecycle

The isolated workspace controller now accepts a separately injected,
account-bound reminder fixture. The shipped provider supplies no reminder
fixture and the workspace gate remains false. Ordinary local review cannot
touch the notification driver, even when its hidden UI is inspected.

An approved synthetic fixture reconciles from the durable checkpoint after
preparation, manual edits/deletes/restores, preference saves, and relay
receipts; even a failed network attempt may follow a committed remote merge,
so it checks the exact same saved writer rather than silently abandoning it.
Before any OS inventory, pin the session, writer and generation. A stale
generation/renewal does not schedule or cancel anything. Recheck preferences
and ownership after effects as before. If the driver fails, keep the already
saved records and show a reminder check pending instead of treating a
committed edit as lost. Reopening derives the retry from durable state.

A mounted synthetic preview retries on open, resume, device notification
preference changes and an explicit Check reminders action. These hooks do not
initiate network sync, request notification permission, or run for a different
pairing. The visible outcome checks pending requests only, never claims
delivery. The existing released screen/legacy data paths stay unchanged.
Tests exercise the real SQLite repository and a fake native adapter, phone
widget lifecycle and network outage with an in-process interceptor. This
still does not activate global/imported overlays or previous-owner/native
restore cleanup. Physical QA and lifecycle/backup coordination remain gated.

## #124c independent-review correction: pairing receipt linearization

The mocked receipt regression exposed a real local ordering gap: the final
secure-store owner check could capture the old device value, then an actual
AccountSyncClient join/disconnect persisted new credentials before the SQLite
receipt completed. The old callback still saw its captured old value. The
explicit preview is disabled and remains disabled.

Pairing secure-store reads and the commit phases of create, join and
disconnect now share AcademicAccountGuard with the academic repository.
Network registration/session validation runs outside that guard. A captured
local pairing tuple (including a durable generation marker) must still agree
when the HTTP result is committed. A later disconnect rotates the marker even
when already unpaired, so a delayed join cannot silently undo it. Preserve
the local owner. During pairing, deactivate the active account ID first,
verify the sequential credential writes, and publish the ID only after the
complete tuple is saved. An interrupted write leaves the profile unpaired,
not a valid mixed session; rejoin the same owner explicitly. Generation stays
in the device-local secure store, not academic snapshots or the relay.

Regression tests suspend the final in-transaction device credential read
after a real mocked accepted PUT, arrange the actual client join or
disconnect, and demonstrate three failures on the earlier tree. On the fix
the old receipt completes while its original pairing is still current, then
the credential transition occurs; stale calls afterward refuse the old
session. A delayed join response after disconnect is refused, and a partial
secure-store write retains ownership and can be safely retried.

This lock linearizes the foreground Dart isolate, not arbitrary concurrent
processes or independent native/background isolates. The durable generation
is useful for detecting overwritten transitions, but is not a cross-store
transaction with SQLite nor an independent-device revocation protocol. Do not
activate until native lifecycle, cross-isolate ordering and same-owner
restore/rekey/export acceptance have been established. No real account,
credential, endpoint, deployment, or notification operation was used.

## #124c independent-review correction and restored-copy rehearsal

An error intentionally clears stale UI state. If that happened after a
transient synchronization failure, foreground/resume must not require the
cleared state to determine reminder eligibility. Reopen local records first,
reverify the current synthetic fixture and paired session, and then check
native pending requests only when eligible. Do not retry Sync now or any
HTTP request automatically. An unpaired/replaced profile is not permission
to reuse the old fixture. This correction was reproduced by independent
review and a mock widget regression.

An already restored and independently verified synthetic SQLite copy can be
opened with an explicit same-owner checkpoint review capability. Before
adoption, no edits, network sync, or reminder effects are admitted, even
with a retained ready editor. Review must match the exact restored writer,
generation, full snapshot and confirmed relay watermark. A deliberate Adopt
restored copy action invokes the guarded writer renewal atomically and
keeps all causal state and local records; the first later offline edit
starts sequence one under the fresh writer. A reopened known isolated copy
recognizes the durable adopted writer only when the full restored history
and watermark are preserved. Missing, stale old-writer, incomplete or foreign
copies fail closed rather than preparing an empty workspace.

Tests copy a closed real synthetic SQLite file, inspect before adoption,
refuse retained old editor/sync commands, adopt once, edit and reopen the same
file. This is a local rehearsal for the already validated installed copy, not
an external backup validator, installer, re-key, revocation protocol or
proof of detecting arbitrary external rollback. Native previous-owner
notification cleanup and authenticated backup trust/installation remain #126
and cross-isolate/native QA prerequisites. The shipped provider supplies no
recovery capability, no reminder driver fixture, no synthetic relay, and the
preview remains disabled. No actual user account or device was accessed.

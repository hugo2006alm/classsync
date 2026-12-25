# ADR-005: Private account namespaces and encrypted device sync

## Status

Accepted

## Context

Several people may use one hosted relay, while each person owns a different
Fireflies account, Gemini key, and Notion workspace. One person may also use
several Windows and Android devices. Firebase Authentication for Flutter on
Windows remains beta and is not intended for production use.

## Decision

ClassSync uses platform-neutral, passwordless account pairing. The first device
creates a random account ID, relay authentication secret, and independent
256-bit encryption key. A recovery code contains all three values and is the
only way to join another device.

The Worker stores only the SHA-256 hash of the authentication secret. Client
configuration and bounded job metadata are encrypted with AES-256-GCM before
upload. The encryption key never appears in an API request by itself. D1 rows,
webhook events, acknowledgements, and processing claims are scoped by account.
Each account receives a distinct Fireflies webhook URL and a deterministic
32-character signing secret derived inside the Worker.

Full transcripts, prompts, generated summaries, and Notion page content remain
off the relay. Platform behavior such as Windows launch-at-login, Android
background execution, notifications, and local retention is not synchronized.

## Lecture task synchronization clarification

Lecture tasks are user-facing account state rather than device settings. The
jobs snapshot schema v2 therefore synchronizes a bounded set of task titles,
descriptions, due dates, subject references, and completion/dismissal state.
Task payloads remain opaque AES-256-GCM ciphertext in D1. Supporting transcript
segments are deliberately excluded, so transcript evidence stays local even
when the task is available on every paired device. Conflicts use the newest
task update timestamp, matching bounded job-metadata merge behavior.

When a recording is ignored, the client omits its derived tasks from the
merged snapshot and clears existing local copies. The merge resolves both
the local and incoming job IDs through the stable recording identity. This
prevents an older snapshot from restoring tasks removed by discard.

## Trade-offs

- No paid identity provider is required and Windows/Android share one flow.
- The recovery code is a high-value secret and must be kept in a password
  manager. There is intentionally no email recovery.
- Account identity is device-oriented, not a social profile. Invitations and
  shared workspaces would require a later authorization model.
- Snapshot writes use optimistic revisions; concurrent clients merge job
  metadata and retry on the next sync after a conflict.

## v0.3.9 recovery and delivery clarification

Welcome offers account recovery before API-key setup. Recovery reads and
validates a saved configuration without uploading defaults; finishing setup
preserves restored secrets. Joined account credentials authorize processing
without the account-creation bootstrap token. Account push retries use their
own durable delivery table and cannot fan out through legacy recipients.

## Configuration schema v3 clarification

Encrypted account configuration schema v3 adds every named Fireflies source,
Gemini and Notion credentials/settings, Moodle app token, and Portal
username/password. Moodle password is never retained after token exchange.
Portal needs its login to create new sessions, so no narrower credential is
available. Older snapshots remain valid and absent optional fields never erase
valid local credentials.

Device ID, FCM token, notification permission/preferences, platform background
settings, leases, caches, diagnostics, and bootstrap Device API token remain
device-local and outside configuration snapshots. Relay stores ciphertext,
nonce, schema number, revisions, and coordination metadata; encryption key
remains only in recovery code and devices.

## Academic scope (v0.6 transport preparation)

User-owned academic records will use a separate `academic` snapshot scope,
not extra properties in the v2 `jobs` payload. Older devices write complete
`jobs` and `config` snapshots; introducing fields there would let them silently
remove unfamiliar values. The existing `(account_id, scope)` D1 primary key and
optimistic revision checks already support the new isolation boundary without a
schema migration. Existing scopes and ciphertext limits are unchanged. The
Worker sees only the same opaque ciphertext, nonce, schema version, and
coordination metadata as before; no academic fields are parsed by the relay.

This addition is transport-only. It does not activate academic uploads, modify
accounts, or make local academic data recoverable yet; client serialization,
conflict handling, lifecycle and migrations need their own validation before
release. Deploy the compatible Worker before a client that requests the scope.
Older clients remain functional for legacy scopes. A client on an older Worker
must retain local changes and report the unavailable academic-sync capability;
it must not fall back to adding academic records to `jobs` or `config`.

### Typed academic protocol v1 (client foundation, not activated)

The first client slice models only manual evaluations and grades, with an
allowlisted canonical JSON envelope (account identity, `academic` scope, schema
version, causal clock and records). AES-GCM additional authenticated data is
canonical JSON for `["ClassSync", "academic", 1, accountId, intendedRevision]`.
The intended revision is exactly `baseRevision + 1`; ciphertext cannot be
moved to legacy scopes, another account using the same key, or a different
revision without authentication failure. Correctly authenticated older
revisions still require a persistent anti-rollback guard in the future sync
adapter. The typed HTTP methods preserve optimistic CAS and recognize an older
relay's unsupported scope; legacy callers cannot accidentally use the new scope.

Manual record identity is immutable. A version vector per semantic group keeps
concurrent values; schedule fields and grade/value/weight/minimum resolve as
atomic groups. Non-conflicting groups merge independently. The whole-record
projection is unavailable if any group is unresolved or the record is deleted.
Deletion retains a permanent clock, drops observed field values, and keeps only
concurrent values for review; a restore uses a new identity and may require
supplying missing fields explicitly. Missing records are never deletions.
Canonical decoding rejects unknown/missing fields, duplicate object/record
keys, mismatched identities and unsupported versions. Counts and byte size are
bounded, and failure leaves prior persisted state intact; there is no truncation.

The client foundation does **not** yet activate uploads: persist owner, writer
identity, sequence, highest confirmed relay revision and mutation state
atomically; give restored/migrated devices a fresh writer identity when their
prior sequence cannot be guaranteed. Add migration and materialization tests,
explicit conflict/delete/restore actions, provider-scoped user overlays and
reminder reconciliation before enabling service calls. #126 owns backup and
revocation; #125 owns native physical validation.

### Durable academic checkpoint (local schema v12, not activated)

The additive Drift v12 migration creates one empty, owner-bound academic
checkpoint table. No existing records, settings, credentials or provider
caches are changed, and migration cannot guess an owner or initiate uploads.
Explicit initialization by the future guarded service allocates a fresh random
writer UUID and atomically stores a caller-validated local migration seed. Retry
returns the existing checkpoint; another owner is rejected. The writer and
causal clock are committed together with every local edit, using a generation
compare-and-swap to reject stale actions. A mutation cannot jump the writer
counter, introduce foreign writer changes, or discard known data.

An authenticated remote read or confirmed upload merges into the latest saved
state, including pending local changes made while an HTTP operation was in
flight. The highest confirmed revision and SHA-256 of its canonical payload are
persisted atomically with the merge. Older revisions, a different payload at the
same revision, or a remote writer counter ahead of the persisted local writer
fail closed. Local plaintext checkpoint state contains only allowed user-authored
academic fields, under the existing OS-profile protection decision in ADR-004;
no credentials, imports or transcript content are introduced.

This is not yet a backup/restore or activation feature. The subsequent guarded
sync adapter must verify the live secure-store owner and commit the typed
checkpoint and UI materialization in the same transaction. An explicit restore
must mint a new writer when prior counter integrity is not guaranteed, *before*
allowing offline edits, not merely after a failed remote check. Do not downgrade
an already migrated SQLite profile as a rollback strategy; #126 and the release
QA must prove a safe backup/restore path first. Older clients on other devices
remain isolated through the separate relay scope.

### Manual record migration / projection and opt-in orchestration (not activated)

The manual codec accepts only manual evaluation/grade rows with consistent
local and payload identities and explicitly supported fields. Unsupported or
malformed legacy rows block the whole seed for local review; their original
rows remain intact. Imported Portal/Moodle/FUC records, lecture-task evidence,
provider provenance and all other record kinds are not serialized into the
academic snapshot. New manual evaluation/grade IDs are random UUIDs rather
than wall-clock IDs; legacy IDs are preserved. Nullable grade values remain
unknown and are never converted to zero.

The guarded repository validates local projection consistency before applying a
change. It commits typed checkpoint and cache projection in one nested Drift
transaction, and rolls both back for a cache identity collision, unexpected
legacy edit, or changed paired owner/session. Unresolved concurrent values and
tombstones remain in the durable checkpoint. Ordinary manual rows are withheld
from academic views/calculation while conflicted, with conflict metadata exposed
for explicit UI review. A conflict UI (and guarded routing of *all* applicable
manual actions) is a hard prerequisite for activation: never silently hide a
student's record. Imported and unsupported local rows are not changed.

The isolated orchestration service uses bounded optimistic CAS retries: fetch,
validate and merge, upload an exact candidate against the observed revision,
then reconcile the confirmed upload with the latest locally committed state.
It can resolve a lost acknowledgement by reading the same revision without
another write, and flushes pending edits made while an HTTP request was in
flight, within three attempts. Before network activity and during the atomic
apply, verify the specific paired owner/account/device/key/credential; never
apply a stale response after re-pair/disconnect. Requests require a configured
HTTPS URL without credentials/query/fragment and explicitly forbid redirects.
The already-authorized request itself cannot be recalled after it starts;
server-side revocation and new-device identity remain #126 requirements.

`changedEvaluationKeys` are local hints, not a notification transport. Before
activation reconcile deterministic local reminder IDs from durable current
state (including hidden/deleted rows) on startup, after sync attempts and after
failed/interrupted notification actions. Do not rely solely on a successful
sync's returned list or request OS permission during passive sync. The service
has no production caller; future UI/service wiring must handle conflicts,
manual records created offline before pairing, migration review, task and
provider-scoped mapping/reminder overlays, and physical-device validation.

### Academic writer adoption after explicit recovery (not activated)

A validated same-owner recovery must allocate a fresh local writer before
unlocking edits. The local guarded operation compare-and-swaps the saved
checkpoint, keeps the full causal state and highest confirmed relay revision,
and advances the local generation. Do not clear the old clock or infer a new
account identity. If the bounded writer set is exhausted, preserve the
checkpoint and stop; an eventual safe compaction protocol is not implied.

Academic sync pins the current writer and paired session across relay calls
and receipt apply. A post-recovery callback from an old writer cannot mutate
the adopted workspace; already-started remote writes may still succeed and
can be reconciled by a new read. Preview and production recovery remain
unwired. This does not replace authenticated backup/restore, revocation,
OS effect cleanup, or a mechanism to detect external profile rollback.

### Pairing commit ordering (local prerequisite, not preview activation)

A local pairing change must not interleave with an academic checkpoint
transaction that verifies its paired session. Use the same in-process
academic guard for the short secure-store transition; do not hold it across
the remote account creation/validation request. A device-local pairing
generation and exact private tuple reject delayed responses after another
transition. Remove the active account ID before saving the new tuple, and
publish it last after readback. Disconnect retains the local owner and
advances the generation. This does not revoke a remote device or provide an
atomic secure-store/SQLite transaction across native processes/isolate
boundaries. Those remain explicit pre-activation and recovery gates.


### User-visible local disconnect

Settings explicitly confirms the removal of local account access and the
decryption key. It keeps local academic records, source credentials, the
local owner binding, encrypted cloud snapshots, and all other devices intact.
Users should preserve the recovery code in a password manager before
disconnecting; there is no email recovery. This action is **not** account
deletion, remote revocation, or local-profile erasure. Confirmation is bound
in memory to the displayed pairing and its generation under the same process
guard. For a legacy profile without a durable owner, this confirmed action
pins the validated active owner and verifies readback before deleting account
access. A failed owner write stops deletion. If cleanup fails after removing
the active account marker, Settings
refreshes account state and allows explicit remaining-key cleanup for the
same owner only while unpaired. A changed pairing invalidates the approval
before credential deletion. Cross-isolate/native storage atomicity and
remote access revocation remain distinct gates and are not provided here.
An already-started remote operation can still finish; disconnect does not
retroactively revoke its credentials.
Explicit local disconnect also removes and verifies both obsolete legacy relay
credential fields. While any modern pairing marker is retained, relay session
admission must refuse incomplete or owner-mismatched state rather than
falling back to v2. Complete old v3 pairings without an owner/generation
marker remain supported; only genuinely never-paired profiles can select
legacy v2 access. Legacy enrollment revalidates the initial admission after
HTTP under the same guard before persisting its response. This prevents a
delayed local legacy credential from being written after a newer account
pairing, but is not a guarantee of remote revocation or cross-isolate safety.

### Dormant device-local transition journal (schema v13)

The additive v13 migration creates a singleton ordering marker, initially
idle at epoch zero, without inferring an account, changing settings, or
rewriting existing academic, provider or queue rows as part of this addition.
Fresh creation and the complete ordered forward migration, including any
previously defined historical changes, commit the schema, journal seed and
physical SQLite version together. A failed migration can retry from the
unchanged previous schema. Drift may repeat the already committed version
marker after the callback; a delayed current-version opener checks the
physical marker again within the transaction and does not replay the chain
or reset the journal. An existing journal is not reseeded when a migration
version update was interrupted; missing or malformed state or an unexpected
physical schema version is refused by the journal. This client also refuses to downgrade an unknown newer schema; older
binaries cannot be assumed to have that guard. It stores only an exact bounded
epoch, transition phase, kind and a non-secret operation UUID, not credentials,
owner identifiers, payloads, timestamps or remote results.

A reservation, start and completion each compare-and-swap the exact current
row and advance the epoch. Only an unstarted reservation can be canceled;
starting must be committed before any possible effect. Live instance-bound
handles cannot be reconstructed from reopened pending records. A started
record is never automatically cleared, expired, taken over or retried. A
matching handle establishes ordering only, not ownership or evidence that
an external operation completed. Nested transactions cannot return a durable
transition handle before their outer commit.

The journal has no runtime consumers and does not change the read-only local
admission probe or enable restoration, pairing, revocation or upload. Before
activation, every relevant credential, settings, job and academic write
boundary (including independent background processes) needs coordinated
participation, verified side effects and explicit interrupted-operation
recovery. Synthetic SQLite contention and migration tests are not proof of
atomic cross-store behavior, old-binary exclusion, native storage reliability
or remote revocation. No actual user database migration has been performed
as part of this engineering slice.

### Dormant local backup row construction

One already selected portable evaluation, grade, or local task can be
converted into a canonical manual row without pairing or creating a writer.
Evaluations and grades require an explicit unlinked choice; never bind a
portable subject hint or fall back from an explicit target mapping. Keep
manual identities, task status, nullable grade fields and the evaluation's
reminder preference. Do not copy imported evidence, infer registration,
mark a grade as official, or schedule a notification.

The current Drift indexes store whole seconds. A selected date that would
lose precision is refused, not rounded; its original portable value remains
intact. The caller supplies a separate whole-second UTC bookkeeping time;
it is not historical data or proof of ownership. This pure conversion is
not an apply operation or a write permit. No runtime path calls it. A future
transaction must recheck the selected values, eligible local ownership, review
freshness, all destination collisions, and capacity before any write.

### Legacy lecture task edit conflicts

The task editor carries the displayed revision and sends only modified fields.
A short local transaction re-reads the exact identity, checks the edited fields
(and the deadline index and status marker), and preserves disjoint current
changes and evidence. Canonical UTC deadlines must match the stored seconds
index exactly. Older timezone-less deadlines retain both their canonical wall
clock and compatible indexed instant across device timezone changes; the
original timezone cannot be inferred. Deleted or inconsistent rows and
conflicting edits require reopening the task; explicit acceptance of a
suggestion cannot keep unreviewed changed content. Canonical local-only task edits do not initiate
account sync, even after pairing. A committed derived-task edit retains the
existing sync callback. This is not a new account ownership check or a
cross-isolate/remote conflict protocol.

### Legacy evaluation reminder edit and effect ordering

The existing reminder choice mutates only `reminderMinutes` of the persisted
physical evaluation. Its in-memory presentation epoch is bound to the exact
physical row in the same SQLite read/watch snapshot, never to a reconstructed
copy. Verify this account epoch, displayed identity, raw appointment fields,
indexed start/end and prior reminder value in one guarded transaction.
Portal coalesced aliases can have different physical/display labels and end
representations; do not normalize them into a new row. Preserve unrelated
registration and provider metadata and the existing manual checkpoint guard.
The permission request follows the durable choice outside the guard. Before
cancel/schedule, recheck the account epoch, exact current appointment and
reminder intent under the guard. A temporary ticket per database instance
and row prevents superseded in-process choices (including the same final
value) from replaying native effects; it is not a durable generation or a
cross-process guarantee. Disposed or superseded effects return a typed
non-success, so an old coalesced UI action cannot continue to clear a successor
account's aliases. Every alias independently checks its original presentation
epoch. Disposed or refused actions cannot override a newer ticket. No account enrollment, recovery activation, scheduler identity/schema
migration, or provider change is implied.

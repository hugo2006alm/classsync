# Sync flow

`SyncCoordinator.run(reason)` performs the same sequence for every trigger:

1. Independently read relay events and poll Fireflies recovery window.
2. Persist/deduplicate jobs, then acknowledge relay event for this device.
3. Refresh Notion subjects when available; cached active subjects remain usable.
4. Atomically claim runnable or stale-processing row with SQLite lease.
5. Fetch/reuse transcript, then acquire D1 cross-device processing claim.
6. Classify, apply an exact local correction, or pause for manual class choice
   when AI identification is disabled.
7. Generate lecture-faithful structured notes in the teacher's order,
   persisting partial checkpoints. Teacher emphasis, important side details,
   Q&A, tasks, deadlines, examples, formulas, code, and uncertainties remain
   separate so synthesis cannot silently flatten them.
8. Pause for review when thresholds require it.
9. Reconcile Notion `Fireflies ID`, publish revision-marked owned chunks, and
   preserve all user/template blocks.
10. Complete D1 claim with Notion page ID and finish local job.

Retryable failures use exponential backoff with jitter and `Retry-After`.
Repeated foreground Gemini failures may offer a user-selected model without
canceling that schedule. Configuration failures stop until settings change.

The job detail screen permits choosing or changing any currently active Notion
subject. Changing a completed job invalidates its derived summary, refetches the
canonical Fireflies transcript when needed, and replaces the ClassSync-owned
content and relation on the same Notion page. User-authored blocks remain
untouched.

Device sync carries bounded job status metadata, subject, summary title, and
Notion page identity—not transcripts, classification evidence, or summary
content. A receiving device records a local “status synced from another device”
timeline event and labels missing content accordingly. Terminal remote status
also clears obsolete local retry errors.

## Initial publication and recovery invariants (v11 client database)

A local lease ID identifies a particular processing attempt, not a long-lived
coordinator. Manual import discovery, transcript and initial queued state commit
in one SQLite transaction. Post-await checkpoints verify ownership in the same
transaction as the write. A contended relay claim quietly defers for two minutes
without consuming an attempt or sending an error notification. A Notion write
renews local and (where configured) relay claims before each chunk/cleanup
operation and checks the captured connection and target database are unchanged.

Before the first Notion create request, the client records a durable local
publication-attempt journal scoped to the summaries data source. With a relay
session, it first atomically reserves a random operation ID in D1. Reservation
survives lease expiration and takeover; no transcript, summary or credential is
stored by the relay. The returned canonical page ID is persisted immediately.
Only a definite rejection (HTTP 400/401/403/404/429) permits clearing the
reservation and retrying creation. An uncertain timeout, transport failure,
5xx, or crash is lookup-only. Keep the original database mapping and use the
recording identity to reconcile. If no page ever becomes discoverable, the job
remains actionable rather than guessing that another POST is safe. Without
optional Notion identity metadata, automatic lookup after uncertain creation is
not possible: verify the original workspace rather than retrying creation.

A partial or changed Notion revision does not become the completion checkpoint
until all expected visible chunk markers are readable. The reader is read-only;
it never removes a revision on opening a page. Generated sections are owned by
ClassSync; user/template blocks outside owned containers are not removed.
Low-confidence work keeps its summary checkpoint, but does not publish or
create attributed lecture tasks before review. Optional notification failure
does not invalidate a durable successful or failed job.

## Controlled validation and rollout

1. Run mocked pipeline, Notion adapter, SQLite upgrade, and real local
   Worker/D1 tests. Pause old clients before testing coordinated publication.
2. On an authorized disposable test workspace, use a recording with explicit
   participant consent and synthetic course/subject data. Confirm webhook and
   polling discover one local job and one canonical Notion page.
3. Interrupt Windows before/after each durable boundary: discovery, transcript
   save, classification, each Gemini partial, intent, create response, each
   Notion chunk, relay completion and local completion. Reopen, verify same
   recording/page or lookup-only actionable state, no silent duplicate or loss.
   Simulate 429 (Retry-After), offline periods, lengthy recordings and concurrent
   iPhone/Windows attempts. Check original user/template notes are intact;
   confirm no success sound and an actionable exact-job review/failure alert.
4. Redact recording identity and content in reports. Real unattended Windows and
   physical mobile validation remain separate release gates.

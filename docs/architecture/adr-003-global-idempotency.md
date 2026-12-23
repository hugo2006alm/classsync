# ADR-003: D1 processing claims for global idempotency

## Status

Accepted

## Context

Windows and Android may process the same Fireflies transcript independently. Local deduplication cannot prevent cross-device duplicates.

## Decision

Relay issues hashed per-device credentials. Before Gemini or Notion work, a
device atomically acquires a time-bounded D1 claim keyed by Fireflies transcript
ID. Owner renews claim at long-stage checkpoints and completes it with final
Notion page ID. Another device defers, takes over expired claim, or reconciles
completed page ID. `Fireflies ID` query remains recovery check, not uniqueness
primitive.

## Trade-offs

- Positive: one publisher across Windows/Android plus recoverable ownership.
- Negative: global guarantee depends on relay availability/configuration.
- Mitigation: local SQLite lease still prevents same-device/process overlap;
  Notion metadata reconciles response loss. Manual imports stay device-local.

## v0.3.9 clarification: explicit reprocessing

A completed claim can reopen only when an authenticated device supplies the
existing canonical page ID in `x-classsync-reprocess-page-id`. Atomic ownership
excludes competing reprocessors; the page ID survives reopening. Ordinary
retries still reconcile completed claims. Remote completion precedes clearing
the local processing lease, so a failed completion remains recoverable. Local
workers claim only the jobs they can immediately process.

## v1 clarification: initial create intent and staged rollout

Notion page create is not a safely repeatable operation when the response is
lost. Both legacy and account-scoped processing claims gain an optional
`publication_intent` random UUID (migration 0009), no additional content.
Guarded clients advertise `x-classsync-publication-guard: 1`. Only the active
claim owner can reserve one initial create; an already-reserved intent cannot
authorize another create, even on a different device after claim expiry.
Release requires the exact operation ID and a live owner after explicit Notion
rejection. Old clients cannot acquire/complete an unresolved guarded intent.
They may still process records without a reservation and cannot protect
requests already sent by an older client; all devices must upgrade for the
new guarantee. A new client facing an old relay stops before initial creation.
Completed claims still reconcile the canonical page, and explicit reopening
continues using the existing canonical page checkpoint.

Deploy the additive D1 migration first and validate old row retention. Deploy
the compatible Worker; verify old/new client read/claim behavior in a test
account. Pause all old processors and upgrade every paired client before
enabling unattended coordinated publication. The local v10→v11 migration
conservatively journals interrupted older Notion publications with no page ID.
Back up local SQLite before migration. Roll forward if uncertain intents exist;
do not drop the D1 field or downgrade the Worker/client while reserved work
remains, since this would lose the safety checkpoint. Pause processing and
reconcile the workspace before any rollback. Keep the original DB backup;
never downgrade SQLite in place.

This design deliberately chooses no blind duplicate over automatic liveness
after an indeterminate create when Notion's identifier lookup cannot establish
the outcome. Standalone/poll-only operation has a local journal, not a global
claim. Optional Notion metadata is necessary for reliable recovery across
devices and after the existing completed-claim retention period. The controlled
workspace and real consented unattended recording remain release gates.

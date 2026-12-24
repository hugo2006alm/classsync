# Relay public-readiness checks (#128)

## Registration request admission (source-level)

The configured entrypoint source intercepts `POST /accounts` and
`POST /admin/invites` before the legacy route handler. Both accept at most 4 KiB
of body data, including chunked/undeclared-length requests. The body reader
stops at the first over-limit chunk and requests cancellation without making
the 413 response depend on teardown; a declared oversize is rejected before
reading. This also protects existing routes using the shared reader. Account creation applies this bound
before authorizing or consuming a one-time registration invite and before
writing D1. Admin invite issuance checks its existing admin credential then
bounds the body before parsing/creating an invite. Over-limit requests return
413 with a generic error. Normal account creation (no body), optional bounded
invite settings, and registration modes open/invite/token stay unchanged.

## Deployment and privacy gates still to verify

- The checked-in `wrangler.jsonc` chooses `open` registration. That is source
  configuration, **not** evidence of the current production setting or edge
  protection. A bounded body controls one request's memory, not request-rate
  abuse, account quotas, D1 spend or distributed abuse. Before public release,
  verify actual registration mode and edge/service request-rate restrictions,
  quota/spend alerts and operator recovery. Do not send test bursts to the
  live service or change its policy as part of this source-only review.
- Repository tests use synthetic credentials and an isolated Worker/D1 with
  all migrations. Deployment migration versions, secret handling, log access
  and retention must be assessed separately with authorized non-sensitive
  evidence. The absence of dashboard configuration in Git is not evidence
  that production lacks it.
- Account disconnect/device revocation is not whole-account deletion. Define
  explicit, confirmed account deletion, credential rotation and recovery
  semantics separately; do not delete data just to test a privacy workflow.
- ADR-004 documents the current unencrypted SQLite content/cache residual
  risk. OS secure storage protects credentials; OS device/account protection
  and full-disk encryption are recommended, not a claim of app DB encryption.
  A migration-safe cross-platform encryption/retention decision remains a
  separate release gate.

This slice neither deploys a Worker nor changes D1 migrations, registration
policy, production credentials or data. It is not complete #128 acceptance.

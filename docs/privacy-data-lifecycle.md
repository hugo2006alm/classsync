# ClassSync data lifecycle: engineering inventory and public-release gates

**Status:** source assessment for #128, coordinated with #126 and #132.
Not a public privacy policy, legal determination, or deployment attestation.
Baseline: signed main commit `afb56065cf19b6b19ab4a307eae418a98039ff58`
(tree `ab824761cc6316895a7a1a66ff12e386efdc9b94`).
External provider references checked 24 December 2026. No production account,
dashboard, credential, transcript, academic record, or live database was
consulted. The terms "implemented" and "not implemented" below describe this
source tree, not the current production deployment or an installed version.
Separate draft changes, including #146 and the local disconnect confirmation,
must not be treated as deployed.


### Source status addendum: code-only integration after the baseline

At signed main commit dd397d82ee489e8f19506f01fc772d6bc0cb184e
(tree c447fc083462c30068e192e98ac6cb4a50cb3839, merged #150), the
registration/invite body hardening from #146 is integrated in **source**:
the account and admin invite routes share a 4 KiB bounded body reader,
including chunked overflow handling and best-effort cancellation. Synthetic
Worker/D1 and raw HTTP transport tests passed, including Node22 CI. Actual
deployment, abuse controls and migration state remain unverified.

That same source adds an explicit Academic-only workspace. In that mode the
app gates lecture automation and relay account lookup/sync, preserves the
student's local records and permits optional read-only Portal/Moodle
connections. Manual local task records have no lecture identity. Existing
jobs sync serializes manual lecture-task rows when paired, so any future
enable/pair flow must explicitly retain local-only scope and deny automatic
upload of local tasks; module activation is a separate acceptance gate.

The combined **local disconnect candidate** accompanying this addendum
requires an explicit confirmation bound to the displayed pairing, retains
the owner before removing a legacy active marker, verifies deletion of
modern and obsolete legacy access, refreshes the account view after a
partial failure, and offers explicit retry for the remaining local keys.
Same-isolate guarded relay admission denies legacy fallback after an
incomplete modern pairing, retained owner or recorded pairing transition;
a late legacy enrollment response rechecks admission before writing local
access. Genuine never-paired legacy v2 and complete compatible older v3
remain supported. These statements describe the reviewed candidate source
and synthetic tests, not a deployed fix, native storage guarantee,
cross-process fence, invalidation of already-admitted network work, remote
revocation, cloud/account deletion or provider-token rotation. Recovery
codes and user-owned records must be preserved; full backup, lost-device
revocation and native lifecycle validation remain open (#125/#126).

## Ownership and trust boundaries

- A ClassSync profile is local to a user/device. The relay account pairs that
  person's devices via a recovery code; it is not an institutional login,
  social identity, shared multi-user workspace, or authorization to another
  person's records. Use a separate OS user/profile for different people.
- Institutional information originates with the authenticated ISEP student's
  Portal/Moodle account. ClassSync stores a local copy for the student's use;
  it does not own the original records or acquire permission to redistribute
  them. No registration/submission/grade modification is promised.
- Lecture automation is not local-only processing: configured user-owned
  Fireflies, Gemini, and Notion accounts are contacted directly by the client.
  A user must have the necessary permission to record/process third-party
  speech and configure provider connections. Access to an API key alone does
  not establish permission to use every recording or share its content.
- The relay coordinates work and private device sync. It stores authentication
  hashes, opaque encrypted snapshots, and operational metadata. The
  encryption key is generated on the client and is carried in the recovery
  code, not stored by the relay. The account authentication secret is sent to
  the relay to authenticate over HTTPS; encryption protects snapshot content
  at rest from a relay-only reader, not a compromised paired device or holder
  of the recovery code. IDs, timing, revisions and push metadata are **not**
  hidden by snapshot encryption.

See [private account ADR](architecture/adr-005-private-account-device-sync.md),
[local content ADR](architecture/adr-004-local-content-protection.md), and
[processing checkpoints](sync-flow.md).

## Data inventory

| Location / purpose | Data handled | Boundary and current lifecycle |
| --- | --- | --- |
| OS secure credential store | Named Fireflies API keys; Gemini key; Notion token; Portal username/password; Moodle app token; relay/bootstrap/paired credentials, owner and generation; optional GitHub release token | `flutter_secure_storage`; source does not prove native backup/Keychain/OS-reinstall behavior. Portal login is retained for later session creation; Moodle login password is exchanged for a token and is not retained as a separate Moodle password. The Portal password may already exist independently. |
| Local Drift SQLite (`classsync`, schema 12) | Settings, job IDs/titles/dates/URLs/status, transcript and summary/partial payloads, publication journal, correction hints, job event messages, cached subjects, academic records and their previous change payloads; typed academic checkpoint | Plain SQLite by design; OS profile protection, not app-level database encryption. Academic cache can include timetable, attendance, assessment, grade, enrollment, FUC, finance, announcement and task data. Do not equate imported cache with user-authored state or support metadata. |
| Encrypted relay `config` snapshot | Named Fireflies source configurations/API keys, Gemini key, Notion token, Moodle token and Portal username/password; display name, model/mapping preferences, automatic sync and retention preferences | Latest revision per account/scope; client encrypts with AES-256-GCM. Current payload **schema 4** includes `keepTranscripts`, `cleanCompletedPayloads`, `diagnosticsRetentionDays`, contrary to a broad earlier wording that all retention preferences are device-local. Relay account auth secret, encryption key, owner, pairing generation, device ID, sync revision markers, bootstrap/legacy relay credentials, GitHub release token, device notification/launch/background settings, caches and FCM token are not serialized into config. |
| Encrypted relay `jobs` snapshot | Recording/task identities, original recording title, Fireflies and Notion URLs/page ID, subject, state, confidence, summary title, attempt count/timestamps and free-form last error message; lecture tasks include description, subject, dates and completion/dismissal | AES-256-GCM; schema 2 caps the jobs and tasks arrays at 500 each, not every free-form field length; aggregate ciphertext limit applies. No intentional full transcript, prompt, summary body, supporting transcript segment or Notion page content; free-form metadata can still contain sensitive information. Receivers may have status without local content. |
| Typed `academic` checkpoint and relay scope | Manual evaluations/grades plus allowlisted user intent overlays; causal clocks and tombstones; no imported source cache or lecture evidence | Transport and local guarded protocol are present. Preview provider defaults to **false**; not an active cross-device backup/sync promise. Owner binding, conflict review, native lifecycle and restore gates in #124–126 remain. |
| Relay operational D1 tables | Account ID/auth hash/creation and revocation timestamps; webhook recording IDs and event/timestamps; per-device acknowledgements, leases, status, Notion page IDs, publication intent IDs; snapshot ciphertext/nonces/revisions/device metadata; last signed webhook activity; hashed invite codes and timestamps | Account scoping and optimistic revisions in application queries; legacy separate identities still exist. Hashing authentication material is not anonymization of associated operational records. Cloud backups and live configuration are not established by source. |
| Android FCM | Registration token (stored in D1), event ID, Fireflies transcript ID, event type and wake reason | Optional Android push delivery, no transcript body. Each message specifies 900 s TTL, separate from delivery rows and token retention. A successful FCM send is not proof of device receipt. iOS foreground/widget behavior remains a separate physical-device gate. |
| GitHub release check | Release metadata requests; optional user's GitHub token in secure storage | `release_update_service.dart` handles distribution, not academic data; verify actual token scope and that no student data enters release artifacts/logs. |
| OS notification/widget and clipboard surfaces | Local reminders, timetable/widget values, notifications and copied recovery code/diagnostic export when requested | These can be visible outside the main app. The user controls OS visibility and clipboard handling; validate actual iOS/Windows/Android behavior, lock-screen privacy and widget data clearing in #125/126. Do not treat copying a recovery code as encrypted backup. |

Source boundaries: [credential keys and storage](../apps/client/lib/core/security/secure_credential_store.dart),
[SQLite tables and cleanup](../apps/client/lib/core/database/classsync_database.dart),
[settings/defaults](../apps/client/lib/domain/settings/app_settings.dart),
[configuration and jobs payloads](../apps/client/lib/core/sync/device_sync_service.dart),
[account crypto and pairing](../apps/client/lib/core/integrations/relay/account_sync_client.dart),
[preview gate](../apps/client/lib/core/providers.dart),
[D1 account schema](../apps/relay/migrations/0005_account_sync.sql),
[push delivery schema](../apps/relay/migrations/0006_account_push_deliveries.sql),
[webhook activity](../apps/relay/migrations/0007_account_webhook_activity.sql),
[registration invites](../apps/relay/migrations/0008_registration_invites.sql),
[publication intent](../apps/relay/migrations/0009_publication_intent.sql),
[push payload](../apps/relay/src/firebase.ts), and
[release check](../apps/client/lib/core/updates/release_update_service.dart).

## External services: content and permission review

| Service | Actual client requests / data | User control / public acceptance |
| --- | --- | --- |
| Fireflies | Direct GraphQL access to configured meeting sources, transcript text, metadata and participants; user configures the copied account webhook URL and secret manually in Fireflies; provider signs webhook event (no automatic webhook registration) | User chooses authorized source and recordings. Provider manages its own audio/transcript copies and permissions; removing a local copy is not provider deletion. Review [provider privacy information](https://fireflies.ai/privacy-policy) and actual connected account/workspace rules. |
| Google Gemini | Classification can disclose meeting title/date/participants, candidate subject names, professors, timetable context, representative transcript sample. Summarization sends bounded lecture chunks and up to eight relevant FUC/lesson-summary context record payload excerpts (each capped at 2,500 UTF-16 code units plus optional ellipsis). An academic grounded question can send the user's question plus up to twelve selected title/source/kind/citation IDs and excerpts (excerpt builder uses up to 280 UTF-16 code units plus optional ellipses). | Content can contain identifiable academic facts, names, remarks, notes or financial amounts. Local-field allowlists and transcript bounds are not anonymization. Connection test validates key/model, not billing, provider retention, consent, or appropriateness of content. Review data minimization, explicit notice, permission and provider terms before public release; do not promise zero vendor retention or universally no-training. |
| Notion | Reads user-shared subject/summary resources, publishes/updates summary content with source identity and owned revision markers | The published copy belongs in the user's configured workspace. Reconcile one canonical page and preserve user/template blocks outside owned containers. Grant only the mapped resources and required read, insert, and update capabilities; review actual granted scope rather than relying solely on app mapping. Revoking the app token does not erase pages. See [connection capabilities](https://developers.notion.com/reference/capabilities). |
| ISEP Portal and Moodle | Login to known institutional endpoints, read-only authenticated page or web-service requests for own-student academic data; Moodle read-only POSTs keep token out of URL; Portal session uses stored login | No claim of institutional endorsement or public scraping permission. Confirm acceptable automated access, token scope, and user authority with institution before public launch. No provider writes, exam enrollment or assignment submission from ClassSync's current academic readers. |
| Cloudflare relay/D1 | Operational metadata and private ciphertext as above; authenticated requests and signed webhooks | Actual deployment settings, plan, data location, logging/redaction, backups, export destinations and abuse quotas require authorized read-only configuration verification. |
| Firebase Cloud Messaging | Android token and bounded wake message; OAuth service account used by relay | Check actual configured project and message/diagnostic permissions. [FCM lifespan](https://firebase.google.com/docs/cloud-messaging/customize-messages/setting-message-lifespan) explains TTL delivery window; [Firebase privacy](https://firebase.google.com/support/privacy) describes vendor processing. Neither establishes that the service stores no metadata. |

Code: [Fireflies client](../apps/client/lib/core/integrations/fireflies/fireflies_client.dart),
[Gemini client](../apps/client/lib/core/integrations/gemini/gemini_client.dart),
[academic grounded search](../apps/client/lib/core/academic/academic_research_service.dart),
[lecture course-context selection](../apps/client/lib/domain/sync/sync_coordinator_base.dart),
[Notion client](../apps/client/lib/core/integrations/notion/notion_client.dart),
[Portal client](../apps/client/lib/core/integrations/portal/isep_portal_client.dart),
[Moodle client](../apps/client/lib/core/integrations/moodle/moodle_client.dart),
[academic account replacement](../apps/client/lib/core/academic/academic_sync_service.dart).

### Product acceptance: Gemini availability is not permission

The [Gemini API Additional Terms of Service](https://aistudio.google.com/docs/terms)
(effective 23 March 2026, checked 24 December 2026) describe a developer service
for professional/business rather than consumer use. They restrict availability
of API clients to Paid Services in the EEA, Switzerland and UK, and set age/use
restrictions, including 18+ API use and restrictions on applications directed
towards or likely to be used by minors. Independently of that availability
restriction, the data-use sections distinguish unpaid services (with a general
warning not to submit sensitive, confidential or personal information) and paid
services, and apply the paid data-use terms regionally to EEA/CH/UK users,
including unpaid quota. Paid data-use treatment does not imply absence of
operational logging or retention, nor authorization for an otherwise restricted
application.

**Engineering implication, not a legal finding:** ClassSync is intended for
students, including a possible public audience in Portugal. Before public
distribution, review the intended audience/age eligibility, product use and
Gemini service tier/terms with the maintainer; obtain appropriate authority for
lecture recording, participant content and academic evidence, and ensure the
release cannot quietly rely on an unsuitable provider configuration. Do not
verify or change anyone's billing or permissions merely to satisfy this list.
The reviewed Academic-only mode (#143 draft at this baseline) remains a
distinct local mode and must not silently activate Gemini/lecture processing.
Do not make "all data stays local" claims for paired or lecture-enabled mode.

## Retention: implementation versus policy still needed

| Data | Actual source behavior | Open question / limitation |
| --- | --- | --- |
| Completed lecture transcript | `keepTranscripts=false` and `cleanCompletedPayloads=true` by default; successful coordinator path clears transcript when both conditions permit | Not all jobs are completed successfully. Does not delete original Fireflies recording/transcript or published Notion page. |
| Job event timeline, review/terminal/corrupt transcript and partial payloads | Default 14 days; `pruneDiagnostics` deletes old timeline entries, `pruneAbandonedPayloads` clears old transcript/partials in needs-review, terminal or corrupt jobs. Called near completion of a coordinator run | Not a wall-clock deletion guarantee when client is off, blocked or does not run cleanup. Other job metadata, summary body and correction hints are not covered by this prune. |
| Local content purge | Existing Settings confirmation calls `purgeStoredContent`: nulls stored transcript, summary and partial fields, removes embedded old summary from decodable replacement checkpoints | Preserves job metadata, academic records, settings, credentials and published Notion pages. Not full-profile, cloud or vendor erasure. No forensic deletion guarantee. |
| Imported academic data and change history | Changed Portal username or Moodle token triggers account-specific cache/history/cursor cleanup and imported-reminder cancellation. Verified Moodle announcement refresh retains latest 300; partial refresh preserves previous data | No universal TTL for all cached records/history established. No claim of OS backup removal or wiping academic state through transcript purge. |
| Legacy relay event rows | Daily cron deletes events older than 30 days only when all non-revoked legacy device identities have acknowledged them | May retain unacknowledged legacy events beyond 30 days. |
| Account relay events | Daily cron deletes rows older than 30 days regardless of per-device acknowledgement | Acknowledgement/delivery rows are linked through migration foreign keys; verify deployed migration versions and cascade behavior, not an assumption that all old metadata is gone. |
| Push registrations and revoked legacy identities | Relay deletes stale push registrations after 90 days; revoked legacy auth rows over 90 days only when no processing claim still references them; FCM UNREGISTERED removes affected registration | Active/updated registrations remain. Removing a push token is not account access revocation. |
| Completed claims (legacy and account) | 180 days after update; non-completed claim lease expiry is not a deletion policy | Persistent publication-intent coordination and interrupted jobs need explicit lifecycle design; avoid blindly expiring pending state and causing duplicate publication. |
| Account rows, latest snapshots by scope, account webhook activity, invitation rows | No age-based deletion for these tables in the current scheduled handler; invites have validity checks (used, revoked, expiry) and default validity of 24 h, bounded 1–168 h | Expiration of invite usability is not removal of its table row. Decide retention/account deletion, active-vs-abandoned policy, backups and recovery handling; do not promise indefinite service or automatic expiry. |

Evidence: [settings retention UI](../apps/client/lib/features/settings/settings_screen.dart),
[DB cleanup implementation](../apps/client/lib/core/database/classsync_database.dart),
[coordinator completion and cleanup](../apps/client/lib/domain/sync/sync_coordinator_base.dart),
[scheduled relay cleanup and account/device routes](../apps/relay/src/index.ts),
[invite validity](../apps/relay/src/entrypoint.ts),
[cron configuration](../apps/relay/wrangler.jsonc),
[Firebase delivery handling](../apps/relay/src/firebase.ts).

Raw SQLite removal is not guaranteed by logical deletion; SQLite's
[secure_delete and VACUUM documentation](https://www.sqlite.org/pragma.html#pragma_secure_delete)
explains why unused pages may hold previous data. Do not add a blanket VACUUM
or key erase during normal app use. Design a migration/restore-safe local
protection strategy including native database files, WAL/journal, OS backups,
secure credential storage, widget/scheduled effects and device loss. Test on
authorized disposable profiles rather than the student's real database.

## Disconnect, recovery, deletion: distinct actions

| Action | What is implemented in this tree | What is not provided |
| --- | --- | --- |
| Pair/rejoin with recovery code | Client verifies account session, guarded persistence of active ID/owner/auth secret/encryption key/device generation; restores available encrypted config and bounded jobs metadata on sync | No email recovery; recovery code is not an inventory or complete backup. Losing all copies of the key jeopardizes access to encrypted snapshots. No recovery guarantee for local-only academic/cache/transcript/summary/partial/job-history data. |
| Local disconnect (current source) | Local active account ID removed first; generation rotated and validated; local auth secret, encryption key, device ID and snapshot revision markers removed and verified; existing owner is retained | Does not delete cloud rows, institutional/provider keys, local academic/lecture data, or Notion pages. The pre-existing Settings control lacks explicit confirmation; separate reviewed change must be integrated and tested before claiming that improvement. Native failure and legacy missing-owner behavior need the proposed hardened confirmation/readback path. Already-started operations require separate lifecycle safety. |
| Android push unregister | Authenticated DELETE of owned registration token mapping in relay | Shared account authentication remains valid. |
| Legacy device revoke | Legacy DELETE /session revokes enrolled device credential and removes legacy push registrations | Not equivalent to revoking one modern paired account device. Modern account secret is shared, device ID is request identity not an independently revocable auth factor. |
| Full device/profile erase | No supported complete ClassSync user-profile erasure workflow established in this source; local content purge is narrower | Requires explicit confirmation, encrypted verified backup/restore where needed, stopped background effects, OS/native storage verification, and clear recovery tradeoff. |
| Cloud account deletion/lost device | No modern account deletion/rekey/revocation endpoint in the current route dispatch | Define independently authenticated device model or safe re-key protocol, deny old credentials before success, test stale requests and retention. Account schema has some cascade foreign keys; push registration `account_id` is an added text column, so a future deletion cannot assume complete cascade. Include all related rows, log/export/backup obligations and surviving other devices. Do not run ad hoc DELETE or restore against a shared D1 database. |
| Provider content/credentials | User may manage source connections and published content in their own provider accounts | ClassSync local disconnect/purge does not revoke external provider tokens or delete their independent copies. A leaked snapshot/recovery credential may require provider-side rotation and separate recovery planning. |

A related source gap is that the baseline relay session selector can fall back
to retained legacy credentials when the modern pairing is absent or partial,
without checking the retained owner. Secure-store deletion failure can
therefore leave legacy relay access even after local modern disconnection.
Verify cleanup and fail-closed session admission using synthetic interrupted
pairing/disconnect fixtures before promising local access removal. This is a
source/client lifecycle finding, not evidence about a real account.

Current baseline source and forward-looking design: [account crypto and pairing](../apps/client/lib/core/integrations/relay/account_sync_client.dart),
[device Settings](../apps/client/lib/features/settings/device_sync_settings.dart),
[client relay session selection](../apps/client/lib/core/integrations/relay/relay_client.dart),
[relay route/auth checks](../apps/relay/src/index.ts),
[account auth](../apps/relay/src/security.ts),
[private account ADR](architecture/adr-005-private-account-device-sync.md),
[academic sync QA](qa-v1-academic-device-sync-plan.md).

## Deployment evidence and release checklist

Repository-level evidence at this baseline:

- Wrangler points to a D1 binding, `ACCOUNT_REGISTRATION_MODE=open`, enables
  observability, and schedules `17 3 * * *`. The entrypoint accepts open,
  invite and token modes with fallback to token for invalid/absent mode.
  Authenticated resources use account-scoped queries; existing legacy routes
  are separate. Repository configuration does not prove the actual live mode,
  secret provisioning, running build, migration state, cron execution, or
  WAF/rate-limit controls.
- Legacy handler bounds streamed request bodies (64 KiB generally; snapshot
  path 700 KiB + 4 KiB framing) and snapshot ciphertext/nonce fields. The
  registration entrypoint in this baseline bypasses that shared reader;
  #146 draft hardens both account/invite bodies with bounded admission
  including chunked overflows and cancellation. Treat as pending integration
  until exact CI/review and deployment acceptance, not as already deployed.
- Source callsites log limited FCM failure summaries; error redaction is
  best-effort. The v2 diagnostic export allowlists bounded status/time/schema
  metadata instead of raw identifiers, titles, payloads, keys or exception
  strings; a matching SQLite marker is not a database integrity test.
  The local queue and OS logging can still contain private metadata.
  [Workers Logs](https://developers.cloudflare.com/workers/observability/logs/workers-logs/)
  describes invocation/request metadata and persistence. Enabled observability
  is not proof of redaction, location, appropriate retention or disabled
  exports. Even account/record IDs in route paths are sensitive metadata.

Required evidence before public stable release (#128, #126, #132):

- [ ] **Deployment verification:** authorize read-only inspection of actual
  Worker version, migrations, registration mode, cron, plan and
  [data location/jurisdiction](https://developers.cloudflare.com/d1/configuration/data-location/),
  plus [Time Travel/backup policy](https://developers.cloudflare.com/d1/reference/time-travel/).
  Retention windows depend on plan/configuration. Inventory external D1
  exports/restore rights, access roles, log retention/redaction/sampling and
  destinations using metadata only, not production personal rows or secret values.
  A point-in-time database restore can affect every tenant and reintroduce
  deleted records; use isolated synthetic restore checks and tenant-aware
  deletion/recovery design, never a shared production rollback as a user backup.
- [ ] **Abuse and tenant isolation:** verify edge/worker path-specific burst
  limits and quotas for registration, invite/admin, legacy enroll, webhooks,
  sync, push and claims using disposable local/staging fixtures; deny
  cross-account access and replay without mutating unrelated accounts. Review
  whether open registration is appropriate, prefer a deliberately chosen
  restrictive mode until tested. [Cloudflare rate-limiting bindings](https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/)
  and [WAF rules](https://developers.cloudflare.com/waf/rate-limiting-rules/)
  are possible controls, not evidence they are configured or exact global quotas.
- [ ] **Retention and deletion:** choose explicit lifetimes for orphan/abandoned
  rows, snapshots, invitations, claims and activity; preserve idempotency,
  active accounts and recoverability. Test table cascades, account deletion,
  stale device access denial, backup/restore resurrection prevention and
  provider-side retention distinctions. No forced data purge until identity,
  confirmation, backup and rollback safeguards have passed review.
- [ ] **Local protection:** decide migration-safe SQLite encryption or an
  explicitly approved residual-risk/OS protection stance. Test interrupted
  upgrades/recovery and cleanup across Windows/iPhone/Android including
  actual filesystem/Keychain behavior, background isolates, device loss and
  notifications/widgets. No raw plaintext profile dump as a support artifact.
- [ ] **Provider and audience review:** review actual integration scopes,
  credentials, student/participant permission, data minimization, distribution
  tier/audience restrictions, and vendor terms/retention. Keep academic-only
  mode independent; users must understand which optional integrations receive
  their content. This is a product/maintainer decision, not a compliance
  certification or a request to change live accounts.
- [ ] **User-facing clarity:** publish reviewed privacy/retention and recovery
  instructions for the chosen supported release, with owner/contact and
  deletion/recovery boundaries, honoring verified provider/production facts and
  applicable requirements. Explain clearly that local disconnect, local
  transcript purge, modern remote revocation, full profile erase, and provider
  deletion are different. Record redacted evidence (version/tree, synthetic
  scenario, result and limitation) before considering #128 complete.

This document changes no data, configuration, policy setting, credential or
release. No new public claim or production action follows from the checklist.

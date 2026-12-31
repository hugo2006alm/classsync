# ClassSync

Local-first university manager and unattended lecture pipeline for Flutter.
ClassSync discovers completed Fireflies transcripts, classifies and summarizes
them with Gemini, and publishes structured study notes to Notion.

![ClassSync icon](apps/client/assets/classsync_icon.png)

## Using the workspace

On a phone, Overview, Classes, Library and Academic stay in the bottom bar.
**More** opens the lecture queue and Settings; on desktop these destinations
remain in the rail, with Ctrl+1 through Ctrl+6 in their displayed order.
Search the Classes index by name, semester or status, including subjects from
older semesters. In Academic, **Back to this week** appears after browsing away
from the current timetable. Sync and retention rules are unchanged.

The main navigation, page headings and primary actions follow the system
language (English fallback and Portuguese from Portugal). Detailed screens and
provider content are not fully translated yet. See [localization](docs/localization.md).

## What is included

- Flutter client for Windows and Android; macOS receives compile coverage but
  remains preview-only. The [iOS SideStore preview](docs/ios.md) uses a
  macOS-built device IPA with foreground sync, local notifications, and a
  timetable widget on iOS 17 or later.
- Durable Drift/SQLite queue with retries, review states, local cache, manual
  transcript import, and per-job timelines.
- Multiple named Fireflies GraphQL connections with independent pagination,
  stable Fireflies account identity, plus signed Webhooks V2 ingestion.
- Optional Gemini class identification with a lightweight default model,
  manual class choice/correction, named model dropdowns, and long-transcript
  summarization.
- Notion schema validation, subject filtering, D1-backed global processing
  claims, and retry-safe ClassSync-owned page sections.
- Controlled regenerate, reclassify, and republish actions update the existing
  Notion page instead of creating a duplicate.
- **Sync** groups the lecture queue by what is ready to study, what needs
  review, what failed, and what is still in progress. Wide windows show the
  queue beside the selected lecture. Job details mark summaries and transcripts
  stored on the device, and a full-screen transcript reader works offline
  whenever the transcript is stored locally.
- Minimal Cloudflare Worker + D1 relay storing IDs and timestamps only.
- Private per-person account namespaces with AES-256-GCM device sync for keys,
  shared preferences, bounded lecture status metadata, and lecture tasks.
- In-app Notion Library grouped by academic semester, with readable summary
  pages and a direct Open in Notion action.
- Read-only ISEP Portal integration for enrolment, timetable, official exams,
  published grades, academic history, absences, and the school calendar, with
  fail-closed WebForms/JSON parsing. Ambiguous enrolment or history year scopes
  retain the last verified records instead of falling back to an older year.
  Grades imports weights and minimums from the
  enrolled course edition. Absences counts TP and PL independently from the
  personal timetable and shows how many absences remain before the limit.
- Moodle Web Services integration for enrolled courses, assignments, and
  announcements; ambiguous subject mappings stay reviewable.
- Focused offline Academic hub with a responsive weekly timetable: desktop and
  mobile default to the time-by-weekday table, with agenda available on demand,
  fixed 50-minute ISEP period rows, and explicit class, room, and teacher
  details. Longer classes occupy every period they span. Timetable, Tasks, and
  Evaluations stay directly accessible; Absences, School calendar, Grades &
  progress, and Finance live under the compact More menu.
- Overview prioritizes the next class when it starts within four days, including
  its time, room, class, lesson type, and teacher; routine sync/class counts stay
  compact while actionable sync failures remain prominent.
- Lecture action extraction with evidence, editable lifecycle state, and
  deadline calendar integration; regeneration preserves user decisions.
- Read-only Portal notices, official lesson summaries, exam-registration
  windows, enrolment/history, and ECTS progress with stable provenance and
  change detection.
- Read-only Portal tuition, fee, and complete upcoming instalment tracking with
  optional advance reminders and daily due-date reminders until Portal reports
  payment; full payment references are never stored.
- Windows tray, close-to-tray, periodic polling, autostart, notifications, and
  an Inno Setup installer definition.
  **Settings → Automation** has independent **Launch with Windows** and
  **Start minimized** switches. At Windows sign-in, choose the full window or
  the system tray; open the tray icon or shortcut to show the window. Both
  choices belong to this PC and are not synced to other devices. Existing
  installations keep their hidden-at-login behavior.
  The tray's **Pause/Resume automation** action applies only to the displayed
  completed workspace. If its automation flag or relevant workspace settings
  no longer match at click time, the menu refreshes without overwriting newer
  preferences. Local academic workspaces keep their academic refresh control.
- Android WorkManager background sync and user-controlled notifications.
- In-app update alerts on Windows and Android. ClassSync checks the latest
  published GitHub release at launch, downloads the matching installer or APK,
  verifies its SHA-256 release checksum, then starts the platform installer.
  Android requires system approval for sideloaded updates. **Settings → App
  updates & widget** also has a manual check. Public releases need no GitHub
  token. If GitHub rate limits checks on a device, an optional fine-grained
  token with **Contents: read** can be entered in the same Settings section.
  The token stays in OS secure storage on that device and is not sent through
  the ClassSync relay.
- Android next-class home-screen widget with time, room, class, lesson type,
  and teacher from the cached timetable. Add it through **Settings → App
  updates & widget** or the launcher widget picker. It advances to the next
  cached class every 30 minutes and refreshes when ClassSync updates its cache.
- Firebase Cloud Messaging fast-path using project
  `classsync-obl1vi0uzz`, with authenticated device registration.

## Architecture

```mermaid
flowchart LR
  F[Fireflies] -->|HMAC webhook metadata| R[Worker + D1]
  R -->|authenticated pending IDs| C[Flutter client]
  F -->|GraphQL transcripts| C
  C <--> D[(Drift / SQLite)]
  C -->|structured prompts| G[Gemini]
  C -->|subjects and summaries| N[Notion]
  C --> S[OS secure storage]
  P[ISEP Portal] --> C
  M[Moodle] --> C
```

Notion and Fireflies remain the content systems of record. The relay never sees
transcripts or summaries. Credentials stay in OS secure storage; SQLite holds
operational state and user preferences. See [architecture](docs/architecture.md)
and [sync flow](docs/sync-flow.md).

## Run the client

Prerequisites: current Flutter stable, Visual Studio Desktop C++ tools for
Windows, and Android Studio/SDK for Android. On Windows, enable Developer Mode so
Flutter can create plugin symlinks.

```powershell
cd apps/client
flutter pub get
flutter run -d windows
# or
flutter run -d android
```

Already have a ClassSync account? Choose **Use recovery code** on the welcome
screen before entering any API keys. Recovery restores the encrypted saved
configuration, then asks for this device's automation preferences. It requires
no bootstrap token and preserves the existing Fireflies webhook. The first
device must have finished setup and synced its configuration.

A recovery code is not a full backup. It cannot recover device-local manual
evaluations/grades, standalone tasks, academic imports/history, transcripts
or complete generated content. A subsequent successful device sync can recover
bounded lecture job/task metadata already saved to the account. In-app academic
backup and restore are not available yet; preserve your original app data.
Local disconnect is not lost-device revocation or account deletion. See the
[recovery and local data scope](docs/setup.md#restore-an-existing-account).

The first-run wizard links to the public
[ClassSync Notion template](https://checker-dryer-7e3.notion.site/ClassSync-Template-3d387b0ef0908153a466c7aa2f8f7332),
tests a named Fireflies source, Gemini, and Notion; discovers the shared
Notion data sources; asks before adding the optional `Fireflies ID` property;
uses the hosted production relay URL by default; creates or joins a private
device account with a display name; shows its unique Fireflies webhook
settings; and configures automation. More named Fireflies keys can be added for
permitted colleague recorders without sharing the ClassSync recovery code.
See the [step-by-step setup guide](docs/setup.md). No private Fireflies, Gemini,
Notion, relay, or
Firebase service-account credential is compiled into the app. FlutterFire's
Firebase API key is a public client identifier and should still be restricted
to expected apps/APIs in Google Cloud.

Required Notion data-source properties:

- **Lista de Cadeiras:** `Nome` (or `Name`), `Ano`, `Semestre`,
  `Status`; optional `Aliases`, `Professores`, `Horário`.
- **Histórico de Resumos:** `Nome`, `Data`, `Cadeira`; optional
  `Fireflies ID`, which helps reconciliation after interrupted publication.

ISEP Portal and Moodle are off by default for new accounts. Enable them in the
Academic setup step or later under **Settings → Connections**. The switch hides
imported sections and cached ISEP records while off; local Tasks and manual
Evaluations remain available. Existing installations keep their current ISEP
behavior after upgrading. Credentials stay in secure storage when the switch is
off, and enabling it resumes imports at the next sync.
One ISEP username/password connects Portal and Moodle; a separate Moodle login
remains available for external accounts. Portal credentials and the Moodle app
token stay in OS secure storage and travel between the owner's devices only
inside the encrypted account snapshot. Moodle obtains its token from the official
login endpoint and never stores the submitted password. Portal login
recognizes the actual sign-in form, including when the
authenticated dashboard contains account password controls. A local Windows
login diagnostic is documented in the Portal guide. Academic records remain in
the local offline cache and never pass through the relay. Automatic refresh uses
per-feature cache ages and reprioritizes pending Portal requests when the user
changes Academic section. See [ISEP Portal details](docs/isep-portal.md) and
[Moodle details](docs/moodle.md). Moodle reconciles verified course and assignment
identities without discarding deadlines on partial responses; news refresh and
its announcement alerts remain independent of assignment refresh. Submission
status checks ignore responses for the wrong student, assignment or attempt.

Upgrades automatically remove identifiable Portal form/menu records from the
academic cache after the first frame, including offline. Valid records and manual
tasks are preserved. **Refresh section** checks only the displayed page. Open
**Sources and freshness → Refresh all sources** to request all configured
sources. Local Tasks rereads the offline cache. Opening a week checks only that
week if it is missing or due; even a verified empty week is saved. Automatic
sync shows the saved copy first and attempts recovery on return to the app or
when connectivity returns. A transient read can retry once; rejected credentials
do not. The last confirmed time stays available even if a later request fails.
Full sync prefetches five weeks. History uses a dated completed curriculum
block to avoid duplicate ECTS. When no official attendance denominator exists,
opening or refreshing Absences can check all personal weeks in the official
semester, including when its teaching blocks are listed separately. Missing
per-type absence counts are not inferred from the aggregate.

## Deploy the relay

```powershell
pnpm install
cd apps/relay
pnpm exec wrangler login
pnpm exec wrangler d1 create classsync-relay
# Paste the returned database_id into wrangler.jsonc.
pnpm exec wrangler d1 migrations apply classsync-relay --remote
pnpm exec wrangler secret put FIREFLIES_WEBHOOK_SECRET
pnpm exec wrangler secret put DEVICE_API_TOKEN
pnpm deploy
```

The setup wizard creates an account-specific `https://<worker>/webhooks/fireflies/<account>`
endpoint and shows its 32-character signing secret. Register those values in
Fireflies Webhooks V2 for `meeting.transcribed`; Fireflies currently requires
this dashboard step and exposes no public saved-webhook configuration API.
Legacy single-user installs can
continue using `/webhooks/fireflies`. Full details are in
[Cloudflare setup](docs/cloudflare.md) and [Fireflies setup](docs/fireflies.md).

## Verify and package

```powershell
pnpm relay:check
cd apps/client
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter build windows --release
flutter build apk --release
```

After the Windows release build, compile
`packaging/windows/classsync.iss` with Inno Setup. CI performs checks without
real credentials and publishes a Windows installer artifact.

A numeric pre-v1 tag runs the existing preview release workflow: Android
signing configuration is required, Windows signing is optional only when both
signing values are absent, and the packaged Android, Windows and SideStore iOS
artifacts must be complete before checksums, provenance and publication.
Formal stable publication is held pending v1.0 acceptance and reviewed
promotion. See [release channels and integrity](docs/release-policy.md).

To build and optionally publish the APK and Windows installer entirely on a
Windows development machine, without GitHub Actions, run:

```powershell
.\tool\release-local.ps1
.\tool\release-local.ps1 -Publish -NotesFile .\release-notes.md
```

The legacy local publishing mode is limited to pre-v1 preview releases; it
requires Python 3 for the release policy, GitHub CLI authentication, the
existing Android signing configuration, and `[skip ci]` in the release commit.
It builds the Android/Windows artifacts, not the complete iOS distribution or
formal stable channel. Stable publication is refused before signing or
creating a tag.

Back up `apps/client/android/app/classsync-release.jks` in a password manager
that supports file attachments, together with its key alias, store password,
and key password. All four items are required to sign an installable update.
The local rotation helper additionally protects a recovery copy of the signing
metadata with Windows DPAPI under the current Windows account. Key rotation is
deliberately explicit because an APK signed by a different key cannot update an
existing installation:

```powershell
.\tool\rotate-android-signing.ps1 -ConfirmRotation -UpdateGitHubSecrets
```

## Privacy and failure behavior

- Logs and diagnostics redact tokens, Authorization headers, transcripts, and
  generated summaries.
- Automatic cleanup can remove completed transcript payloads while retaining
  audit metadata. This also applies when the relay confirms publication after
  an interruption or on another device. A saved Notion link is retained only
  for the same page.
- Relay loss falls back to overlap-window Fireflies polling.
- Ambiguous or manual-only classifications stop in **Needs review** before
  publishing or attributing tasks. A changed class or regenerated summary uses
  a verified replacement and archives the prior page, leaving one active
  canonical summary.
- Terminal and retryable failures are distinct. Successful transitions clear
  obsolete errors; repeated Gemini failures can offer a named alternative model
  while the durable retry schedule remains active.
- Generated Notion content lives in revision-marked ClassSync-owned containers.
  Retries reconcile the existing recording/page; an uncertain create remains
  lookup-only. The reader never mutates Notion. User/template blocks outside
  owned containers remain intact. Coordinated publication requires the current
  relay and upgraded paired clients; see [sync flow](docs/sync-flow.md).
- Transcript and summary checkpoints are plaintext inside OS-protected app data.
  Completed payloads are removed by default; abandoned content follows retention
  settings and can be purged manually.

See [background processing](docs/background-processing.md), integration guides
under [docs](docs), [Firebase setup](docs/firebase.md), and
[troubleshooting](docs/troubleshooting.md).

## Contributing

ClassSync is copyright 2026 Hugo Almeida and licensed under the [MIT license](LICENSE).
You may use and improve it while retaining the copyright and license notice in
copies or substantial portions. See [CONTRIBUTING.md](CONTRIBUTING.md) for pull
requests and [SECURITY.md](SECURITY.md) for private vulnerability reports.
Published releases can be checked in the app without a GitHub token.


### Replacing a published summary

**Change class** or **Regenerate summary** creates a replacement in the linked
Notion summaries database. ClassSync hides the old summary while doing this, but
does not archive it until the replacement has been published and verified. If
archiving fails, the new summary stays available and the recording offers
**Retry Notion archive**. If processing fails before creating a replacement,
**Restore previous summary** opens the earlier result again without changing Notion.
A Fireflies-backed recording can be read on demand without storing its transcript.

The **Tasks** view gives verified Moodle deadlines priority. AI lecture suggestions
and completed or dismissed actions are separate; **Keep task** moves a reviewed
suggestion into your task list.

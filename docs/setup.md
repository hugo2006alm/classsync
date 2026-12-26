# ClassSync first-run setup

## Updating without setting up again

Install a newer ClassSync build directly over the existing installation. The
local database, preferences, Notion mappings, and credentials in secure storage
remain in place because the Android package ID and Windows installer AppId stay
the same. Do not uninstall the app or clear its storage before updating. Android
also requires the update to use the same signing certificate as the installed
build.

For future updates, ClassSync checks public GitHub releases when the app opens;
no token is needed. If GitHub rate limits a device, **Settings → App updates &
widget → GitHub token (optional)** accepts a fine-grained token with only
**Contents: read** permission, stored in OS secure storage on that device.
An available
update appears as an alert; accepting it downloads the installer or APK,
verifies the release checksum, and starts installation. Android may ask you to
allow installs from ClassSync and always asks you to confirm the APK update.
Use **Check for updates** in the same Settings section for an immediate check.

For a new account, ClassSync opens a nine-step setup guide. The hosted relay is
open for account creation, so normal users only need a Fireflies API key, a
Gemini API key, and a Notion integration token. Custom/self-hosted relays may
instead require an invite code or registration token.

You do **not** need to enter Firebase credentials, a Firebase project ID,
Cloudflare account details, or the production relay URL in the app. ClassSync
generates your account-specific Fireflies signing secret during setup.

Treat API keys, ClassSync recovery codes, invite/registration codes, and webhook
signing secrets like passwords. Do not include them in screenshots or issue
reports.

## Start with a local academic workspace

On a fresh installation, choose **Academic workspace only** on Welcome to use
the timetable, manual evaluations/grades, and optional read-only ISEP Portal
and Moodle connections without a Fireflies, Gemini, Notion or ClassSync relay
account. Skip the academic connections if you do not want to connect them now;
they remain available in the local Settings screen. Create your own tasks
(with an optional subject, description and deadline), evaluations and grade
weights without a Notion subject or Portal registration. Subject names are
local labels rather than an external identity. Manual grades are labeled
provisional; local tasks can be completed and reopened. Academic search is
local and AI answers are unavailable. Academic reminders are opt-in. The
lecture queue, Library and account synchronization are not available in this
mode, including through old deep links.

The choice is local to this device: there is no account-backed backup or
cross-device restore for this workspace. It does not replace existing/partial
lecture setup or a previously paired account. A retained academic synchronization
checkpoint also blocks fresh local setup, even when its secure pairing is no
longer available. Use the existing full setup or recovery flow rather than
reinterpreting the preserved records. The explicit local-to-full upgrade path
and native mobile/background acceptance are follow-up work; do not clear app
data to switch modes. The local workspace still supports public app-update
checks.

## Restore an existing account

Choose **Use recovery code** on Welcome. Enter your own account recovery code;
for a self-hosted account, expand **Custom relay** and use its existing HTTPS
URL. Recovery does not require an invite or registration token. ClassSync
authenticates, decrypts the saved configuration, and restores Fireflies sources,
Gemini/Notion keys, Notion mappings, the academic-source preference, Moodle app token, and Portal credentials
when those fields exist in the encrypted snapshot.

If no complete configuration has been synced, finish setup and sync on the
first device, then retry. Recovery never replaces a missing remote snapshot
with the new device's blank defaults. Keep the recovery code private.

**A recovery code is not a full backup.** Initial recovery restores saved
configuration; a later successful device sync can also recover the encrypted
jobs snapshot, limited to 500 job metadata entries and 500 lecture-derived tasks.
Supporting transcript evidence, manual evaluations and grades, standalone tasks,
imported academic caches/history, device-specific notification/startup/background
settings, cached transcripts and full generated content remain local. Previously
published Notion pages remain in Notion. Keep the original app data; verifying
recovered configuration does not protect your local-only records. In-app
academic backup and restore are not available yet, including for a standalone
academic workspace.

**Account & device sync → Disconnect this device** removes local account access
and the decryption key, not local records, source credentials, cloud snapshots
or other devices' access. It does not delete the cloud account or revoke a
lost device. There is no email recovery; protect the recovery code in a
password manager. A separate **Storage & privacy → Purge stored lecture
content** removes local transcripts, partial AI work and summaries (including
saved old summary content in a pending replacement), while job metadata, academic records, account
access and published Notion pages remain. This is not a full local-profile or
cloud-account purge.

## Before opening ClassSync

1. In Fireflies, open **Settings → Personal → Developer settings** and copy the
   API key.
2. In Google AI Studio, create or copy a Gemini API key.
3. Duplicate the ClassSync Notion template into your workspace.
4. Create an internal Notion integration and copy its token.
5. Share the ClassSync template page/databases with that integration.
6. Only for a custom relay: obtain the invite or registration token its operator
   requires. Open relays need no code.

## The nine screens

1. **Welcome** lists the external credentials needed and offers recovery.
2. **Relay** defaults to `https://classsync-relay.classsync-relay.workers.dev`.
   ClassSync discovers whether the selected relay is `open`, `invite`, or
   `token`. A custom URL can be entered for self-hosting or staging.
3. **Account** records the owner's display name and creates one private account.
   Save the recovery code before continuing.
4. **Fireflies** validates the API key and stable Fireflies identity, enables
   polling, and shows the account Webhooks V2 URL/signing secret.
5. **Gemini** accepts the API key and tests the recommended model.
6. **Notion** discovers shared databases. Select `Lista de Cadeiras` and
   `Histórico de Resumos`.
7. **Academic** keeps ISEP Portal and Moodle off for new accounts unless you
   enable them. Local tasks and manual evaluations remain available. Moodle
   stores only the exchanged app token; its submitted password is discarded.
8. **Automation** controls notifications and platform background behaviour.
9. **Ready** reviews the verified connections before the first sync.

## After setup

First-run setup is not rerun because doing so could accidentally create a new
account or overwrite source configuration. The same controls remain available
under **Settings**:

- **Connections** manages Fireflies, Gemini, and Notion credentials. The
  **Use ISEP Portal and Moodle** switch controls imports and the combined
  **Moodle + ISEP** connection. Turning it off keeps cached ISEP data locally
  but hides imported sections, search results, and the next-class widget, and
  cancels imported reminders. Turning it on resumes imports at the next sync.
- **Notion workspace** shows the selected data-source mappings.
- **Account & device sync → Setup & relay** provides shortcuts back to those
  controls and exposes **Custom relay** directly.

Changing relay URL for an existing account uses that account's credentials; no
new registration token is needed.

## Notion database requirements

- `Lista de Cadeiras`: `Nome` (or `Name`), `Ano`, `Semestre`, and `Status`.
- `Histórico de Resumos`: `Nome`, `Data`, and `Cadeira`.
- Only subjects whose `Status` is `In progress` are classification candidates.

ClassSync can add an optional rich-text `Fireflies ID` property to
`Histórico de Resumos`. It does not rename or delete existing properties.

## Relay registration modes

The relay supports three account-registration policies:

- `open`: `POST /accounts` needs no bootstrap credential.
- `invite`: account creation needs a single-use `CSINV-...` code.
- `token`: account creation needs the relay's registration token.

The hosted ClassSync relay explicitly uses `open`. A self-hosted relay that does
not set `ACCOUNT_REGISTRATION_MODE` falls back to `token`, preserving the old
fail-closed `DEVICE_API_TOKEN` behaviour instead of becoming public after an
upgrade.

Invite codes are generated by the operator-only `/admin/invites` endpoint,
protected by `RELAY_ADMIN_TOKEN` (with the legacy device token as a compatibility
fallback). The relay stores only the invite-code hash and marks an invite used
atomically before creating an account.

`DEVICE_API_TOKEN` remains only for legacy device-enrolment endpoints and as the
backwards-compatible registration/admin fallback. It is not part of a recovery
code or encrypted account snapshot.

## Colleague recordings

A colleague does not need your ClassSync recovery code. Add each permitted
Fireflies account as a named source under **Settings → Connections → Fireflies**.
The webhook announces a transcript ID; the corresponding API key authorizes
ClassSync to fetch the transcript. Polling remains the recovery path for missed
webhooks and recordings announced only to another ClassSync account.

If the relay is temporarily unavailable, ClassSync still polls Fireflies with a
48-hour overlap so webhook loss does not lose lectures.

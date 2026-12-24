# Troubleshooting

## Relay unavailable

Verify authenticated `/session`, bootstrap token, Worker deployment, and D1
migrations. Fireflies polling continues while relay is down.

## Fireflies returns no meetings

Check API key, ownership, Webhooks V2 event, and overlap range. Webhooks are sent only for meetings owned by the account.

## Notion access denied

Share the ISEP page and both data sources with the Notion integration, then run discovery again.

## Gemini unavailable or a job appears stuck

Retryable Gemini failures retain their planned backoff. If the app is open on a
repeated failure, ClassSync can offer another named model; declining does not
cancel the scheduled retry. On Android, a manually started request can pause
while the app is backgrounded and resume when it is opened. After a processing
lease expires, use **Recover** on the job.

An old Gemini error must not remain on a completed job. Current releases clear
the stored error on progress/success and only render the red error panel for a
current failed state.

## A job looks different on another device

Cross-device sync intentionally transfers status metadata, selected class,
summary title, and the Notion link. It does not copy transcript text,
classification evidence, or generated summary content. The receiving device
therefore shows that the job completed elsewhere and directs the user to
Fireflies or Notion instead of claiming those local payloads were never created.
Lecture tasks do synchronize inside the encrypted account snapshot, excluding
their supporting transcript segment.

## A new Notion page fails on its first content append

ClassSync rechecks its generated-content marker and retries short-lived Notion
404, 409, network, and server failures inline. A persisted page remains the
checkpoint, so a later job retry never creates a second summary page.

## Windows plugin build fails with symlink error

Enable Windows Developer Mode, reopen the terminal, run `flutter clean`, then `flutter pub get`.

## Safe diagnostics

The Settings diagnostic export includes the actual SQLite schema version and expected application schema, bounded queue counts and job status, recognized error categories, and configuration-presence booleans. If the schema cannot be checked or the queue is unavailable, the report says so rather than assuming it is ready or empty.

Format v2 includes at most 100 jobs with export-local entry numbers, coarse source categories, status, attempts, and update times. It excludes credentials, URLs, persistent job/provider/source identifiers, titles, free-form error messages, transcripts, and summaries. Unrecognized error codes are reported as `unclassified`. More detailed errors remain in the local app; verify the export before sharing it with support. This report is not a data backup.

## Database schema diagnostics

Settings → Diagnostics compares SQLite's saved schema-version marker with the
version expected by this app. A match is **not** a database integrity check.
A mismatch or unavailable marker stays explicit; the redacted support export
uses the same read and preserves diagnostics v2 wire categories (`ready`
means only that the schema marker matches). The read does not modify or repair
the database. Do not remove or reset local data merely to clear this indicator.
Export redacted diagnostics for troubleshooting instead.

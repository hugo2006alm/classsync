# ClassSync 0.4.1: reliable revisions and a quieter study view

## Recording state and Notion

Schema v10 adds a local `summary_replacement_json` checkpoint for a linked recording.
Start in one transaction: retain the exact original page reference, class and existing
summary privately; remove its active link and summary; queue regeneration. Publishing
uses the existing job lease and configured account relay claim, the original Notion
data source, and a deterministic generation marker derived from the exact previous
page. A request that may have created a page is reconciled by its marker, not retried
blindly. The class relation and recording metadata must match before writing content.
The replacement’s active link and successful job state are persisted before attempting
access-checked, idempotent archiving of the original. Even matching page metadata
is insufficient without a ClassSync-owned content checkpoint. This uses Notion’s
[`is_archived` flag](https://developers.notion.com/reference/patch-page), not Trash.
A failed archive does not invalidate the new page. Neither the previous summary nor
the recovery journal goes into relay snapshots. Clearing local content includes its
private backup. In an ambiguous create, the old page remains intact while ClassSync
looks for the exact replacement; it will never create a second page to guess the outcome.
Existing summaries without the necessary recording metadata cannot be replaced safely.

Opening a non-retained Fireflies transcript is an explicit foreground read through
the recording’s linked account. It is not regenerated or re-saved. A manual import
with no saved transcript cannot be fetched from Fireflies.

## Academic and Gemini

Portal exam-calendar and registration checks have separate source receipts. A partial
timetable fallback cannot erase the verified calendar. Absence counts remain reported
values; a sufficiently recent, same-year, same-course denominator can be retained
and distinguished from any timetable estimate. An optional Moodle news error no
longer invalidates confirmed assignment dates. School sources are one compact
disclosure away; task suggestions do not take precedence over Moodle deadlines.

[Google documents](https://aistudio.google.com/docs/deprecations) that the saved
Gemini 3.7 Flash ID routes to 3.8. ClassSync canonicalizes that ID and, on capacity
errors, performs one short bounded retry; a distinct lower-cost Flash-Lite model
is tried only when the same key’s catalogue reports it, within the attempt budget.
Quota errors and long Retry-After delays go back to the durable queue rather than
switching models immediately. User-selected language, detail and classification
thresholds are unchanged. No accounts, billing plans or API keys change.

## Verification boundary

Fixtures use synthetic accounts and content. CI checks the SQLite upgrade, patch
request (archive only), interrupted/failed/retried publish, and existing platform
builds. Physical SideStore and live authenticated ISEP, Moodle, Notion and Gemini
are separate from fixture validation. To roll back the binary use the previous
release; keep a copy of the updated DB and note that an older binary does not
understand a pending replacement journal. Finish or resolve pending replacements
before a downgrade; rolling back the app does not undo actions already completed in Notion.

# Moodle ISEP integration

New accounts enable Moodle together with ISEP Portal during setup or later under
**Settings → Connections → Use ISEP Portal and Moodle**. Existing accounts keep
their previous enabled state during upgrade. Disabling this switch stops
automatic Moodle requests, hides imported records, and retains the app token
in secure storage for a later return.

ClassSync uses Moodle's official Web Services REST endpoint:

```text
https://moodle.isep.ipp.pt/webservice/rest/server.php
```

The REST endpoint and its `invalidtoken` response were verified on 2026-09-06.
ISEP documents one institutional password for Portal, Moodle, email, and Wi-Fi.
ClassSync therefore reuses the Portal login by default and offers a separate
Moodle account for external identities. It sends the password once, over HTTPS,
to Moodle's official `/login/token.php` endpoint with the
`moodle_mobile_app` service shortname. If ISEP enables that service, Moodle
returns a user-scoped Web Services token. ClassSync stores only that token in OS
secure storage and does not retain the password. Token may cross relay only
inside account's opaque AES-256-GCM configuration snapshot. Password never
does. Neither credential enters SQLite, logs, diagnostics, or relay plaintext.

## Read-only functions

- `core_webservice_get_site_info`: validate token and obtain user ID.
- `core_enrol_get_users_courses`: list enrolled courses.
- `mod_assign_get_assignments`: import assignment deadlines.
- `mod_assign_get_submission_status`: read the connected student's submission
  state when the token role permits it; otherwise status remains unknown.
- `mod_forum_get_forums_by_courses`: find course news forums.
- `mod_forum_get_forum_discussions`: import bounded recent news when the token
  advertises the modern function; use `mod_forum_get_forum_discussions_paginated`
  only for a service exposing the legacy function (or an older site-info
  response without a function list). An explicitly unavailable feature remains
  unverified instead of being treated as an empty result.
- `gradereport_user_get_grade_items`: optional student-scoped grade report,
  only when advertised by the site.

Sync is bounded to 100 enrolled courses, 300 dated assignments, 100 news
forums, 20 recent discussions per forum, and 300 announcements in a verified
bounded cache. Course IDs, assignment instance IDs and forum discussion IDs
(not post IDs or text names) are used as stable identities. Oversized or
malformed course lists cannot replace a saved enrollment list; partial
assignment batches and ambiguous IDs retain the other saved deadlines.
Responses are streamed with a 2 MiB ceiling. Read-only calls use same-host
form POST (without redirects), so tokens are not in URLs. Assignment lists
are fetched in batches of up to ten enrolled courses. Because the official
endpoint already returns each course's full assignment list, ClassSync
reconciles all verified dated assignments even when their modification
timestamp did not change. This handles new course enrollments, per-user due
date changes and removed/withdrawn deadlines. Only a complete, verified list
within the budget may replace those deadlines. Partial responses merge
verified rows without deleting the others. A visibility warning contradicting
a visible module in any batch suppresses that assignment and makes the
refresh partial; known deadlines are retained until unambiguous evidence.
A zero due date means no dated
deadline and is not converted into a fabricated date. Missing course-module
identity links to the course, not an invented assignment-module URL.

Forum discovery reads up to ten enrolled courses per request. A failed or
malformed batch leaves news verification partial while unaffected batches
can still recover notices; authentication, permission or rate-limit stops
do not trigger more discovery or discussion requests.
News pages are bounded recent windows, not complete forum history. The modern
read requests newest modified discussions; the legacy read uses its documented
modified sort. Every permitted forum is checked independently of the
assignment cursor so a previously inaccessible forum can recover recent
notices after deadlines refreshed. Verified discussions are merged by stable
discussion ID, editing an announcement does not make it a new notification,
and older saved news is retained within the verified 300-record retention
budget. The successful news-check watermark advances only on a verified news
refresh; it remains unchanged on permission/transport/malformed results.
New notices created since that independent watermark can alert once when
notification settings permit it. The initial import and older recovered
history stay quiet. A partial response retains prior news; it is not proof
that unseen discussions were deleted. A delay longer than the bounded recent
window can miss older articles; open the official forum for full history.
No access to authenticated Moodle web pages or private APIs is needed.

An expired/revoked token during optional reads stops further auth-dependent
reads, retains verified primary assignments, and requests reconnection without
asserting fresh access. A denial of a specific optional API (including HTTP
403 without a token-expiry result) does not by itself prove the token expired.
Scope permissions and malformed optional data must not erase the last known
valid mark or submission state. Submission hydration remains bounded to 12
near deadlines; other states may be unknown or last known. It does not infer a
submission from disabled submission controls or unsupported status strings.
Course-wide assignment metadata is not evidence of a user's submission.
This lookup requires the submission's student ID to match the connected user.
The assignment instance ID and latest-attempt flag are optional in Moodle;
if present, they must match the request and identify the latest attempt.
A contradictory response does not replace a saved submission state.
Group-only state that is not proven for the connected student remains outside
this dated-task hydration contract.

Reference contracts: Moodle official
[4.5 forum external functions](https://github.com/moodle/moodle/blob/MOODLE_405_STABLE/mod/forum/externallib.php),
[discussion ordering constants](https://github.com/moodle/moodle/blob/MOODLE_405_STABLE/mod/forum/classes/local/vaults/discussion_list.php),
[3.11 legacy forum API](https://github.com/moodle/moodle/blob/MOODLE_311_STABLE/mod/forum/externallib.php),
[4.5 assignment external functions](https://github.com/moodle/moodle/blob/MOODLE_405_STABLE/mod/assign/externallib.php)
and [3.11 grade report schema](https://github.com/moodle/moodle/blob/MOODLE_311_STABLE/grade/report/user/externallib.php).
These define the supported public contracts; actual ISEP role capabilities
still require authorized, read-only validation.

The enrolled-course list is committed as soon as Moodle returns it, before the
slower assignment-status and forum requests complete. Automatic Moodle refresh
runs when its 30-minute cache age expires in the relevant foreground view.
Manual section refresh bypasses the age check.

Course mapping uses exact normalized course names, short names, and Notion
aliases. One exact match is linked automatically. Zero or multiple matches stay
unmapped for review. The Moodle course chip opens an explicit subject picker,
and that choice is retained across refreshes and propagated to its deadlines
and announcements. ClassSync never silently merges ambiguous subjects.

Moodle assignments enter the same local evaluation model as Portal exams and
manual evaluations. News and assignment content remain local. Direct links
open on the trusted `isep.ipp.pt` host.

## Permissions

The Moodle administrator controls whether `moodle_mobile_app` can issue tokens
and which Web Service functions those tokens may use. If ISEP disables the
service, ClassSync reports that Moodle app access is unavailable. If one of the
functions above is not exposed to student tokens, that feature cannot
synchronize through the supported API. ClassSync does not scrape authenticated
Moodle pages and never retains the Moodle password.

### Assignment marks

If the mobile service advertises the read-only user grade report, ClassSync checks bounded recent/upcoming coursework. A published numeric mark goes on its existing assignment, using the course and assignment instance (plus module ID when available), never the displayed names. Recently graded and submitted tasks stay in a folded history; the assignment due date and the mark's original numeric scale are retained. A mark is renewed or withdrawn only by unambiguous course/account/primary item evidence; ambiguous duplicates, mismatching module IDs, stale grade items and malformed values cannot erase a previous mark. Explicit hidden items withdraw the cached numeric mark. A verified switch to an unsupported nonnumeric grading scale is not fabricated as a numeric assessment. Moodle marks are not merged with Portal assessments without an official identity link. Grade reads are optional, limited to eight gradebooks for recent/upcoming coursework; the deadline receipt is independent of whether every grade/submission could be read this time.

# Notion

ClassSync targets Notion API `2026-03-11` and its data-source model.

Expected semantic structure:

```text
ISEP
├─ Lista de Cadeiras
├─ Cadeiras Ativas
├─ Histórico de Resumos
└─ Cadernos
   ├─ 2º Ano - 2º Semestre
   └─ 3º Ano - 1º Semestre
```

Runtime setup searches accessible data sources and asks the user to confirm mappings. IDs are installation data, never source constants.

## New-user workspace

Recommended onboarding is a duplicate-able Notion template. Publish an empty
ClassSync parent page with **Duplicate as template** enabled. A new user
duplicates it into their own workspace, creates a Notion integration, shares
the copied parent page with that integration, then lets ClassSync discover the
two copied data sources.

Public template:

<https://checker-dryer-7e3.notion.site/ClassSync-Template-3d387b0ef0908153a466c7aa2f8f7332>

The app's Library queries `Histórico de Resumos`, resolves each `Cadeira`
relation against `Lista de Cadeiras`, and groups pages by academic year and
semester. Selecting a lecture reads its Notion blocks inside ClassSync; the
external Notion page remains one tap away.

Opening a class uses a separate relation-filtered query for only its 20 newest
Notion summaries, sorted by `Data` descending. This keeps completed classes
useful when their summaries were created on another device without downloading
the full history. Full page blocks are fetched only after a summary is opened.

ClassSync can later offer **Create workspace** instead. The user must first
grant an integration `insert content` access and select a parent page. The app
can then create the databases and properties under that page through Notion's
API. A token alone does not authorize access to arbitrary private pages.

`Lista de Cadeiras` is canonical. Only rows where `Status = In progress` are classifier candidates. `Histórico de Resumos` receives `Nome`, `Data`, `Cadeira`, and optionally additive ClassSync properties. Schema changes require explicit confirmation and never rename or remove properties.

Generated blocks live in revision-marked ClassSync-owned paragraph containers.
The marker is an invisible link used only as a resumable publication checkpoint;
the summary children stay visible in Notion instead of being hidden in collapsed
toggles. Opening a page is read-only. Explicit publication verifies the complete new
revision before cleaning older ClassSync-owned containers. Regeneration or a
class change uses the journalled replacement page, validates its recording
identity and content, then archives the previous page rather than trashing it.
User/template blocks outside ClassSync-owned sections remain untouched; the
archived previous page retains its original content.

A recording lookup only establishes absence from a complete Notion list with
no next page. A single reusable page must be live, belong to the configured
data source, and carry the exact Fireflies recording marker. Incomplete,
inconsistent, conflicting or unscoped results stop before creating or editing
a page; a temporary provider response is not evidence that a summary is missing.

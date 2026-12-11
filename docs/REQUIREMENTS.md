# Jungle (Research Library) requirements

Jungle (formerly ResearchLibrary) supports a local daily workflow for a researcher who owns the PDFs and notes. Finder, the catalog and Obsidian each retain a distinct role. The following behaviors define the maintained release.

## Directory organization

Registered research roots support per-root automatic, startup and manual reconciliation. Missing and changed files retain metadata. Stable IDs, verified bytes and explicit conflict decisions are required for filesystem movement. Virtual collection drops change membership. Type drops persist manual classification and preserve lookup consent rules. The application must keep UUID-linked notes and user-authored Markdown through physical reorganization.

A researcher can remove a registered Finder folder or subfolder from Collections and stop synchronizing its contents. Finder files, existing catalog records and linked notes must survive removal and reopening.

Adding a folder must immediately synchronize its PDFs and all visible subdirectories. Adding PDFs individually must retain their Finder paths and follow the selected originals without importing siblings. Every folder branch must support synchronization and removal from Jungle while preserving Finder files, catalog records, and linked notes.

## Documents and metadata

PDFs in a Slides directory or its descendants use a local title-and-speaker workflow. Discover new decks through existing folder and single-file imports. Show existing decks without a catalog conversion or duplicate records. Honor manual overrides, omit bibliographic lookup and review, and retain ordinary reading, folder, and search actions.

Researchers can filter CERN Document Server records across material types, classify an LHCb public note, and cite the note by institution and report number. A repository deposit alone supplies no journal publication status or lookup permission.

- Support indexed Finder directories, managed PDF imports and references without an attachment. Use a stable UUID per physical record and retain editable bibliographic fields, author order, collections, tags and reading state.
- Distinguish **Analysis notes**, **Slides** and **Reference materials**. Keep slide decks separate from Unclassified in rows, filters and counts, including older managed copies with an unresolved type in a Slides collection. Retain secondary types such as book, thesis, journal article and preprint. Keep internal identifiers, revision and local document dates optional. Public lookup requires its own permission.
- Prefer evidence from the printed title block. Preserve multiline text, Greek letters, scripts, charges and antiparticle notation. Recognize publication banners, draft placeholders, public report identifiers and internal note headers in context. Record the provenance of title candidates. Offer a labeled filename fallback and local correction for unresolved cases.
- Support editing a title in TeX with live preview, selecting printed PDF text, and comparing a selected region with on-device OCR. Protect confirmed values and stable associations on reimport, repair or metadata refresh.
- Display and edit abstracts as offline Markdown and TeX. Distinguish an untouched PDF extraction from a confirmed abstract when applying authorized metadata. Retain earlier personal summaries for read-only inspection. New research notes belong in the selected Obsidian vault.

## Search, reading and notes

- Index catalog fields and PDF pages locally and incrementally. Make a page result open the correct PDF page. Support manual one-page OCR and remember reading position.
- Support collapsible collection and Finder scopes and contextual type, reading, tag and check filters. Support user-confirmed material classification in individual and batch edits, sorting, multiple selection, context menus and keyboard shortcuts. The light and dark appearances, compact windows and long scientific titles are part of desktop acceptance.
- Support a selected vault, note destination and optional Finder-root mirror. Keep existing Markdown bodies, user templates and PDF paths. Use UUID-based return links and encoded note paths. Make duplicate, missing and conflicting note identities visible.
- Keep catalog and file work responsive with large text PDFs and thousands of records.

## Citations

- Allow a researcher to approve a reference as it stands and reopen the review later. Keep that decision on this Mac, preserve the original record and candidate evidence, suppress reminders and automatic matching, and keep citation validation and export checks in force.

- Discover authorized public records by DOI, arXiv, ISBN, INSPIRE record, public report identifier, supported URL, or title and creator. Compare titles, creators, identifiers, editions and dates. Use authoritative provider metadata for accepted citations.
- Automatically accept a sufficiently corroborated identity. Route ambiguous or conflicting references to **Needs review**. Distinguish in-progress work, failed lookups, missing authorization, internal documents and local title-quality concerns.
- Preserve existing verified BibTeX, stable citation keys and user edits. Where possible, retain original provider entries alongside normalized output. Export selections, collections, Finder directories or the library to a user-selected file, report skips and key collisions, and allow other valid references to export.
- Verify mathematical titles in the app, the saved BibTeX and external compilation. Record public benchmark discovery, acceptance, wrong identities, ambiguity and exported entries separately.

## Ownership, recovery and release

- Stage managed copies from read-only originals. Keep Finder paths and vaults independent. Reconcile renamed, moved, revised and missing files using filesystem identity and hashes. Ask about ambiguous changes. Never purge an indexed original or a user note as part of removing a record.
- Keep a durable production working catalog, verified backups and a rebuildable search index in local Application Support by default. Display the active path. Gate schema upgrades, maintain catalog identity across restarts, preserve recently deleted records and surface an unexpectedly empty catalog.
- Keep test/experimental preferences and runtime data independent of production. Use synthetic or public fixtures for development. Data inspection, exports, explicit public queries and production cutover must respect the user's choices.
- Build the production release as `Jungle.app` with universal `arm64 + x86_64` architectures, offline rendering resources, book-grove app icon, and both `researchlibrary://` (primary backward-compatible) and `jungle://` (alias) return-link schemes. Record tested hardware separately from verified binary slices. Package `Jungle.app`, `.pkg` installer, portable `.zip`, checksums (`SHA256SUMS`), release notes, user guide, and audit/verification reports.

[Implementation](ARCHITECTURE.md) · [v1.0.1 Audit & Release](V1.0.1-AUDIT-AND-RELEASE-REPORT.md) · [v1.0 Verification](V1.0-FINAL-REPORT.md)

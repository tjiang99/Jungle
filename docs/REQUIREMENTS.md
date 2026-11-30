# ResearchLibrary requirements

ResearchLibrary is an offline native macOS catalog. A researcher chooses independent locations for the catalog, Finder research roots and Obsidian notes.

## Catalog and review

- Support journal articles, preprints, analysis notes, theses, books, book chapters, conference proceedings, presentations, lecture notes, technical reports, other, unclassified and custom types. Preserve ordered authors, original BibTeX, identifiers and user edits.
- Show note ID, revision, document date, summary, source website, vault note and PDF for analysis notes. Publication fields are optional.
- Distinguish user-written summaries from extracted abstracts and labelled opening sections. Display extraction provenance and allow human confirmation at field level. Store unknown bibliographic fields as absent.
- Retain the v0.1 single-PDF review, editable references without attachments, three-column reader, search, sorting, collections, tags, reading state and relaunch persistence.

## Managed import

- Accept multiple files, folder recursion and Finder drops. Preview batch discoveries before copying, show progress and per-file outcomes, and allow cancellation and later human review.
- Copy sources read-only, deduplicate byte-identical snapshots atomically, and suggest DOI/arXiv matches. Different revisions retain separate records. Skip symbolic links, hidden files, packages and the destination library during discovery.
- Recover interrupted publications while protecting other live review sessions. Retain relative managed paths and transactional schema migrations.
- Produce local aggregate diagnostics with discovered, successful, failed, exact and potential matches, category/type counts, field coverage, unreviewed records, missing links, BibTeX availability and elapsed processing time.

## Bibliography and notes

- Copy, edit or generate single BibTeX entries from confirmed data. Preserve supplied keys and source entries. Validate structure and reject collisions before writing selected, collection or library exports. Collection/library exports include publications by default.
- Link or explicitly create individual Markdown files in a chosen vault. Keep relative paths and a vault identifier. Use configurable templates, exclusive note creation and the official Obsidian open URI.

## Privacy and validation

The user chooses the production directory. Recommend ~/Library/Application Support/ResearchLibrary/Library on this Mac. The user runs any import of ~/Documents/LHCb/CharmlessBdecay locally. Development uses synthetic fixtures and temporary libraries and vaults. Public bibliographic lookup requires an explicit user action and a confirmed public identifier. Internal identifiers, titles and documents stay local. Verify the release icon, local package, schema compatibility, desktop workflows and batch responsiveness on the available Mac.


## v0.3 acceptance

- Audit native interfaces at compact and wide sizes and in both appearances. Include the 731 × 557 review case, long multilingual values, visible actions and independent scroll areas.
- Provide single and multiple selection, context menus, collection removal, reversible library deletion, confirmed purge and managed PDF actions. Protect originals, remaining references and interrupted operations.
- Make folder import discoverable. Preview recursive results, optionally retain nested collections, identify duplicates before staging and preserve the review queue across launches.
- Suggest type-specific fields from evidence and preserve legacy data and field-level provenance. Verify against public research PDFs. Keep publication and arXiv submission dates independent.
- Back up catalogs before migrations. Provide a portable local release, an editable original icon, native screenshot evidence, test measurements and manual acceptance steps.


## Finder and Obsidian pilot

- Index Finder originals in place. Treat physical directories, virtual collections, tags and reading status independently.
- Preserve stable UUIDs, separate same-identifier revisions, keep missing records recoverable and require a decision on ambiguous copies. Never delete indexed originals or associated notes during catalog deletion.
- Use the same title extraction for every material type. Preserve printed scientific capitalization and notation. Display a review placeholder for unknown titles.
- Mirror a selected Finder hierarchy into a selected note subtree. Support configurable research and analysis templates, independent notes, multiline scientific titles, move reconciliation and bidirectional URI navigation.
- Keep production migration behind explicit approval of a verified, private dry-run manifest. Use synthetic or public fixtures for implementation tests.

## Corrective release 0.4.1

- Rank opening-page title candidates from spatial text, typography, on-device OCR and corroborating PDF attributes. Preserve scientific notation, print the unverified filename when necessary, and expose candidate evidence.
- Keep local PDF versions, type proposals and public publication status distinct. Preserve individual field confirmation.
- Support explicit public provider lookup, authoritative and locally generated BibTeX, validation, cancellable batch previews and recoverable field-level repair for existing managed and indexed records.
- Diagnose active storage and Obsidian note routing on the user's Mac. Preserve the pilot folder and require explicit approval for production migration.

## Corrective release 0.4.2

- Reopening a known library requires its existing database and expected identity. Explicit backups include committed SQLite transactions and verified managed PDF bytes. Restores create independent working folders.
- Treat analysis notes and reference materials as primary workflows. Preserve existing secondary types, optional fields, reading state and note associations. Store lookup permission independently and disclose the actual query before a search.
- Keep date and document ID outside title ranking. Support local PDF text selection and selected-region OCR with an editable confirmation step. Preserve the display title independently of the source bibliographic title and filename.
- Discover public candidates by DOI, arXiv, ISBN, publication URL or title and authors. Compare editions and contributor disagreements, retain provider responses, and validate exported BibTeX with a typesetter.
- Connect an existing vault and corresponding Finder folder explicitly. Preview a single note destination, expand local variables and preserve edited note prose on repeat operations.
- Store Abstract and My summary independently as Markdown/TeX. Render them offline in light and dark windows. Preserve unsupported expressions and prevent remote preview requests.

## Experimental citation redesign 0.4.3-gemini

- Treat local PDF metadata extraction as preliminary evidence and discover verified public records starting from DOI, modern/legacy arXiv, ISBN-10/ISBN-13, INSPIRE ID, mixed-case public report number, publication URL, or title plus authors/collaboration without requiring a DOI.
- Search across INSPIRE-HEP, Crossref, DataCite, arXiv, and Open Library with evidence-based candidate scoring that distinguishes exact, likely, ambiguous, and unresolved results without blindly accepting irrelevant hits.
- Normalize provider BibTeX formatting hazards while retaining untouched raw provider responses and provenance; never silently overwrite user-edited BibTeX; resolve citation-key collisions cleanly.
- Surface clear citation statuses (`Ready`, `Not required`, `Identification required`, `Multiple matches`, `Incomplete metadata`, `Invalid BibTeX`, `No provider record`, `Network or provider failure`) with actionable next steps, resilient library/collection export across all reference materials, and cancellable batch lookup with explicit public-lookup consent.

## Automatic bibliographic matching & acceptance 0.4.4-gemini

- Automatically discover, compare against PDF evidence, and apply verified metadata and BibTeX for authorized public Reference materials on import (single or batch) and via convenient batch actions for a selection, folder, or library, without requiring per-record confirmation for reliable matches.
- Enforce evidence-based automatic acceptance: accept exact DOI, modern/legacy arXiv, edition-specific ISBN, public report number, or unique strongly corroborated title/author matches with valid complete BibTeX and zero contradictions; route conflicting identifiers, cited-reference DOI mismatches, indistinguishable book editions, author/title disagreements, or insufficient local evidence to **Needs review** with a specific reason.
- Simplify the citation interface to six clear states (`Verified / Ready`, `Matching`, `Needs review`, `Lookup failed`, `Public lookup not authorized`, `Not required`), excluding in-flight `Matching` documents from **Needs review**, and presenting Local PDF Evidence side-by-side with proposed online candidates for user decisions.
- Never send Analysis notes externally, never assume Reference materials are public without explicit authorization, allow batch authorization of known public references in one operation, and preserve user-confirmed titles, existing valid citations, citation keys, UUIDs, and Obsidian notes.
- Isolate test and experimental pre-release preferences from production `v0.4.2`, guard against silent replacement of populated catalogs with empty ones, confirm bulk soft-deletion (`>= 3` items), surface an explicit recovery action when all records are in Recently Deleted, and export private local per-record citation acceptance reports (Markdown + JSON).

## v1.0 candidate acceptance

Recognize formal, draft and placeholder internal-note cover evidence locally, keep formulas in multiline titles and protect confirmed metadata. Isolate potentially private materials from every public matching route. Retain deterministic citation discovery, provider BibTeX and explicit decisions on conflicting records.

Find titles, authors, abstracts, summaries, tags, identifiers and PDF text locally. Return a matching page, support selective page OCR and remember a reading location. Keep separate records for versions and physical copies, and present the evidence for related works. Export eligible items from a directory. A verified permanent copy must preserve UUIDs and managed hashes through relaunch. Release and test builds must use independent storage and link registrations. The milestone reports record acceptance evidence and outstanding researcher decisions.

## Final scientific-text refinement (v1.0-rc2)

- Separate title-block identification, mathematical reconstruction, and display rendering. Reject journal citation banners (`PHYSICAL REVIEW D 102, 112012 (2020)`, etc.), dates, report numbers, and degraded ASCII attributes as titles while extracting their publication metadata and classifying published papers as `Journal article`.
- Reconstruct particle physics notation (Greek letters, subscripts, superscripts, charges, antiparticle bars, decay arrows, resonances, calligraphic branching fractions, and square roots) accurately from PDFKit glyph geometry or on-device OCR without silently substituting scientifically different symbols.
- Store structured mathematical titles in canonical inline TeX (`$...$`), preserve MathML/JATS/HTML provider titles and LaTeX abstracts without destructive tag stripping, render titles natively across every UI surface without per-row WebViews, and render Markdown plus inline, display, and `\begin{equation*}`/`\begin{align*}` math offline in the **Abstract** view.
- Provide an improved **Use as Title** and **Edit Metadata** workflow with editable TeX source, live rendered preview, invalid-TeX warnings that preserve editable source, side-by-side PDF-text vs. local OCR region comparison, extracted/provider title candidates, and reset/restore controls without altering PDF filenames, UUIDs, citation keys, or Obsidian note links.
- Remove **My summary** from the normal reading, editing, navigation, and new-note workflows while non-destructively preserving any legacy `summary` data in SQLite (surfaced read-only in **Metadata** only when non-empty, never auto-migrated into Obsidian).
- Support search by ordinary particle names (`Lambda_b`, `eta_c`), Unicode symbols, and TeX commands; preserve BibTeX syntax, citation keys, and multi-provider matching accuracy (`38/38` discovery, `37/38` auto-accept, `0` wrong auto-accepts); and provide non-destructive batch repair for existing scientific titles.

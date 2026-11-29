# ResearchLibrary requirements

ResearchLibrary is an offline native macOS catalog. A researcher chooses three independent locations for application source, imported copies and Obsidian notes.

## Catalog and review

- Support publications, analysis notes and other materials. Retain optional subtypes such as theses, presentations, technical reports and books. Preserve ordered authors, original BibTeX, identifiers and user edits.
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

The designated production folder is ~/Documents/LHCb/ResearchLibrary. The user runs any import of ~/Documents/LHCb/CharmlessBdecay locally. Development uses synthetic fixtures and temporary libraries and vaults. ResearchLibrary performs no online lookup or AI processing. Future external processing requires explicit authorization. Verify the release icon, local package, schema compatibility, desktop workflows and batch responsiveness on the available Mac.

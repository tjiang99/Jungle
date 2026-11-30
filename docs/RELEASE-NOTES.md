# ResearchLibrary release notes

## 1.0 · 30 November 2026

ResearchLibrary brings Finder PDFs, a local research catalog and Obsidian notes into one workflow. The production app uses `researchlibrary://` return links and defaults to `~/Library/Application Support/ResearchLibrary/Library/` for a new permanent catalog.

- **Scientific reading.** Read multiline titles with Greek letters, charges and scripts, compare local PDF text with OCR, and correct the TeX source with live preview. Title extraction distinguishes a reduced footnote after prose from a mathematical exponent. A new PDF abstract stays available for review. An authorized match can supply the provider’s mathematical abstract until the researcher confirms or edits the wording. Abstracts render Markdown and mathematical expressions offline. Earlier personal summaries remain available in Metadata for records that contain them.
- **Identification and citations.** Internal analysis notes stay local and bypass citation review. Authorized public references use INSPIRE-HEP, Crossref, DataCite, arXiv, Open Library and DOI resolution. Compare ambiguous works or editions, inspect provenance, copy BibTeX and export valid references in batches.
- **Finder, search and notes.** Index directories in place, find words on a PDF page, reopen the matching page and compare related versions. Link a paper to one Markdown note or mirror directories into an explicitly configured Obsidian subtree. Stock note templates carry the abstract and document links. Archived personal text stays in the catalog unless a custom template explicitly includes it.
- **Recovery.** Create verified snapshots, restore a new permanent working copy and identify temporary, missing and all-soft-deleted catalogs. Research PDFs and notes retain independent ownership.

The universal app targets macOS 14 and later. It is locally ad-hoc signed. Open the extracted app and choose **Open or Create Permanent Library** for a fresh catalog. For a previous installation, make a verified backup and use **Restore as New Working Library** to inspect a separate copy. After launching a production copy, check the active return-link handler in Library Health. Both production versions use the same bundle identifier. The source checkout includes the full instructions in `docs/USER-GUIDE.md` and the measured release gates in `docs/V1.0-FINAL-REPORT.md`.

## Earlier releases

| Version | Main changes |
| --- | --- |
| 1.0-rc2 | Gemini refined PDF glyph geometry, publication banner detection, scientific provider metadata and native title editing. |
| 1.0-rc | Codex integrated, tested and packaged the identification, retrieval and recovery milestones. |
| 0.6 and 0.5 | Version relationships, directory exports, safer reconciliation and permanent storage. Page-level FTS5 search, incremental indexing and reader navigation. |
| 0.4.5 | Improved internal-note classification, complete titles, public-lookup privacy and non-destructive repair. |
| 0.4.4 and 0.4.3 | Gemini introduced automatic evidence-based citation matching, duplicate-key handling, provider provenance and catalog integrity checks. |
| 0.4.2 through 0.4 | Guarded recovery, improved titles/citations and bidirectional Obsidian navigation built on Finder indexing and stable document identity. |
| 0.3 through 0.1 | Managed copies, local metadata, PDF reading, batch import, review, nested collections and reversible removal. |

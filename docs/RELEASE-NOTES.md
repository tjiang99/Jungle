# Jungle (Research Library) release notes

## 1.0.8 · 11 December 2026

**Slides** now has its own category. Existing decks in Slides folders and unresolved managed copies in Slides collections appear under **Type → Slides**. Quit Jungle with **⌘Q** and reopen it after installing the update.

Right-click an unpublished thesis and choose **Approve As Is** to clear its review reminder and pause automatic matching on this Mac. The PDF, library record and citation remain unchanged. Choose **Reopen Review** when you want to check again.

## 1.0.7 · 11 December 2026

PDFs in folders named **Slides** now show just the title and speakers as document information. Jungle reads the first slide locally. Use **Type → Slides** to find decks. Previously synced PDFs use the new view automatically, and manually assigned types take precedence.

## 1.0.6 · 2 December 2026

Use **Repository → CERN Document Server** to find CDS records. Jungle recognizes LHCb public-note covers and generates report citations with the CERN report number. In **Citation → Edit BibTeX…**, saving a corrected report entry confirms that entry and clears the corresponding citation review. [Example CERN record](https://cds.cern.ch/record/2042173)

## 1.0.5 · 2 December 2026

**Add Folder…** starts syncing the selected Finder directory and its subfolders. **Add PDF Files…** follows each selected original at its Finder path. **Individual Files** shows sources outside your added folders. Every collection branch offers **Sync Now** and **Remove Folder from Jungle**. Removing a branch preserves its Finder files, materials and linked notes.

## 1.0.4 · 2 December 2026

Right-click a Finder folder in **Collections** and choose **Remove Folder from Jungle** to stop syncing it and its subfolders. Its Finder files stay in place. Existing materials and their Obsidian links remain available in **All Materials**. Choose **Register Folder…** and select the same folder to resume.

## 1.0.3 · 1 December 2026

**Collections** now brings Finder folders and virtual collections together. Registered folders synchronize as PDFs arrive or change. Right-click a folder to control auto-sync or run **Sync Now**. **Library health** reports the last successful scan and outstanding conflicts.

Move one or several PDFs by dropping them on a folder or choosing **References → Move To…**. Dropping onto a virtual collection adds membership. Expand **Drop to classify** to set a material type. Interrupted physical moves can resume after reopening. Linked Obsidian notes keep their paths and Jungle refreshes their managed PDF links.

Quit Jungle and run the 1.0.3 installer to update in place. The bundle retains both URL schemes, the Book Foliage icon and the schema-v4 catalog.

## 1.0.2 · 1 December 2026

The five-leaf Book Foliage icon appears in Jungle’s app bundle. Browse nested collections and Finder folders from the sidebar, then filter the current scope by material type, reading status, tag or library check. Use **Change Material Type** on one or several records. An analysis note keeps its optional citation and requires explicit permission before public lookup if reclassified.

Quit Jungle and run the new package to update the app at `/Applications/Jungle.app`. This release uses the existing schema v4 catalog and supports both `researchlibrary://` and `jungle://` return links.

## 1.0.1 · 30 November 2026

**Jungle** (Research Library) is the rebranded, independently audited maintenance and distribution release of ResearchLibrary 1.0. It introduces the new **Jungle** identity and custom book-grove icon, adds a simple macOS `.pkg` installer alongside the portable ZIP, hardens network/permission/concurrency behavior, and preserves 100% compatibility with existing ResearchLibrary catalogs, preferences, backups, and `researchlibrary://` Obsidian return links.

- **Rebranding & icon.** Shipped as **Jungle.app** with an original minimalist blue book-grove icon (`assets/branding/jungle-icon.svg`) and GitLab README logo (`assets/branding/jungle-logo.svg`). Menus, windows, About dialog (`Credits.rtf`), welcome screen, and user documentation now carry the **Jungle — Research Library** identity.
- **Full backward compatibility.** Retains the stable internal bundle identifier (`org.researchlibrary.ResearchLibrary`), preference domain, schema v4 SQLite format, and default catalog storage (`~/Library/Application Support/ResearchLibrary/Library/`) so existing libraries reopen seamlessly without migration or data loss. Existing `researchlibrary://` return links keep working alongside the new `jungle://` alias.
- **Audit fixes & hardening.** Enforces HTTPS on initial provider requests and explicit provider root-domain allowlists for HTTP redirects; restores pre-release preference suite isolation; writes private review/acceptance exports with owner-only (`0600`) permissions; resolves main-actor-to-utility thread-priority inversions in FTS5 indexing and single-page OCR; abbreviates home-directory paths (`~/…`) in the sidebar; and generalizes temporary-library detection in Library Health diagnostics.
- **Distributable macOS release.** `build/Jungle-1.0.1/` includes universal `Jungle.app` (`arm64 + x86_64`, macOS 14+), a script-free `/Applications` installer (`Jungle-1.0.1-macOS.pkg`), portable archive (`Jungle-1.0.1-macOS.zip`), `SHA256SUMS`, and these release notes. Built with hardened ad-hoc signing (no Apple Developer ID notarization).

See `docs/USER-GUIDE.md` for everyday instructions and `docs/V1.0.1-AUDIT-AND-RELEASE-REPORT.md` for the complete independent audit, cleanup inventory, and verification evidence.

## 1.0 · 30 November 2026

ResearchLibrary brings Finder PDFs, a local research catalog and Obsidian notes into one workflow. The production app uses `researchlibrary://` return links and defaults to `~/Library/Application Support/ResearchLibrary/Library/` for a new permanent catalog.

- **Scientific reading.** Read multiline titles with Greek letters, charges and scripts, compare local PDF text with OCR, and correct the TeX source with live preview. Title extraction distinguishes a reduced footnote after prose from a mathematical exponent. A new PDF abstract stays available for review. An authorized match can supply the provider’s mathematical abstract until the researcher confirms or edits the wording. Abstracts render Markdown and mathematical expressions offline. Earlier personal summaries remain available in Metadata for records that contain them.
- **Identification and citations.** Internal analysis notes stay local and bypass citation review. Authorized public references use INSPIRE-HEP, Crossref, DataCite, arXiv, Open Library and DOI resolution. Compare ambiguous works or editions, inspect provenance, copy BibTeX and export valid references in batches.
- **Finder, search and notes.** Index directories in place, find words on a PDF page, reopen the matching page and compare related versions. Link a paper to one Markdown note or mirror directories into an explicitly configured Obsidian subtree. Stock note templates carry the abstract and document links. Archived personal text stays in the catalog unless a custom template explicitly includes it.
- **Recovery.** Create verified snapshots, restore a new permanent working copy and identify temporary, missing and all-soft-deleted catalogs. Research PDFs and notes retain independent ownership.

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

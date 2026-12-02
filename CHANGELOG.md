# Changelog

All notable releases of **Jungle** (formerly **ResearchLibrary**) are documented in this file.

## 1.0.5 · 2 December 2026

Unified folder import and synchronization, added Finder bookmarks for individually selected PDFs, and added recursive removal to virtual collections and individual-file branches.

## 1.0.4 · 2 December 2026

Added **Remove Folder from Jungle** for Finder folders and subfolders. Existing materials keep their identities and links when syncing stops or resumes.

## [1.0.3] — 2026-12-01

- Added per-root FSEvents monitoring, incremental scans, download settling, startup recovery and sync controls.
- Unified physical and virtual navigation under Collections and added batch drag, Move To and classification destinations.
- Added journaled, hash-verified PDF movement and coordinated refresh of existing Obsidian links.

## [1.0.2] — 2026-12-01

- Added collapsible collection and Finder navigation, contextual filters and scoped counts.
- Added inspector, context-menu and batch material type editing, including custom types. Manual choices persist through repair and reopening.
- Updated the application icon and README wordmark to the five blue leaves of the Book Foliage design.

## [1.0.1] — 2026-11-30

### Added
- **Rebranding to Jungle (Research Library):** Renamed application bundle to `Jungle.app`, updated window titles, menus, welcome screen, About dialog (`Credits.rtf`), error copy, documentation, and packaging while preserving full backward compatibility with existing `ResearchLibrary` catalogs, preferences, backups, and `researchlibrary://` Obsidian return links.
- **New `jungle://` URL scheme alias:** Registered alongside `researchlibrary://` so existing notes require zero rewriting while both schemes open matching records.
- **Original Jungle branding & icon:** Vector icon (`assets/branding/jungle-icon.svg`) and GitLab README lockup (`assets/branding/jungle-logo.svg`) depicting a minimalist blue grove of upright, tilted, and partially opened books, compiled across all macOS icon sizes (`16×16` through `1024×1024`).
- **Distributable macOS `.pkg` installer:** Simple, script-free `/Applications/Jungle.app` installer packaged alongside `Jungle.app`, `Jungle-1.0.1-macOS.zip`, `SHA256SUMS`, and `RELEASE-NOTES.md`.
- **GitLab publication documentation:** Added `CONTRIBUTING.md`, `SECURITY.md`, `CHANGELOG.md`, and `THIRD_PARTY_NOTICES.md`.

### Security, Reliability & UX Fixes (Independent Audit)
- Hardened `PublicCatalog` to enforce `https` on initial requests and replaced naive 2-label suffix comparison in `CatalogRedirects` with explicit provider root-domain and DOI-host allowlist matching.
- Restored pre-release preference suite isolation in `Workspace.preferences` when `CFBundleShortVersionString` contains `-`.
- Set owner-only (`0600`) file permissions on private diagnostic, review, and citation acceptance report exports.
- Eliminated main-actor-to-utility thread-priority inversions in background FTS5 indexing (`TextSearch.swift`) and user-triggered single-page OCR (`MaterialDetail.swift`).
- Abbreviated home-directory paths (`~/…`) in the sidebar's active library indicator for cleaner narrow-column display and screenshot privacy.
- Generalized temporary-library detection in `ConnectionTest.swift` via `LibraryLocation.requiresExplicitSelection`, dynamic version header in citation acceptance reports, and removed obsolete `scripts/package-rc.zsh` and replaced the legacy icon source.

## [1.0] — 2026-11-30

- Final production release under the **ResearchLibrary** name (`v1.0` annotated tag at `6c54c32`).
- Complete scientific title extraction, PDFKit glyph-position script recovery, journal-banner classification, structured MathML/HTML-to-TeX provider normalization, unified native `ScientificTitle` rendering, offline KaTeX abstract preview, upgraded **Use as Title** / **Edit Metadata** workflows, removal of **My summary** with non-destructive SQLite preservation, multi-provider automatic citation matching (`38/38` discovery, `37/38` auto-accept, `0` wrong, `37/37` BibTeX entries compiled via Tectonic with `0` warnings), FTS5 full-text page search, related-version comparison, bidirectional Obsidian links, and verified backup/restore recovery.

## [1.0-rc2] — 2026-11-30

- Scientific-text refinement milestone: fixed journal-header misclassification, PDFKit newline index drift in script reconstruction, destructive MathML stripping, standalone `\begin{equation*}`/`\begin{align*}` offline rendering, particle-name search, clean Obsidian Unicode filenames, and non-destructive removal of **My summary**.

## [1.0-rc] — 2026-11-30

- Integrated automatic citation matching with local document identification, FTS5 page search, related-version comparison, directory export, and permanent-library recovery.

## [0.4.3 – 0.4.4] — 2026-11-30

- Independent citation subsystem redesign (INSPIRE-HEP, Crossref, DataCite, arXiv, Open Library), evidence-based automatic matching (`AutoMatchEngine`), six-state citation UI, side-by-side Needs Review panel, and catalog-integrity safeguards.

## [0.1 – 0.4.2] — 2026-11-29

- Initial native macOS catalog, PDF reader, schema v1–v4 migrations, Finder in-place indexing, Obsidian note mirroring and return links, guarded backup/restore, and offline Markdown/KaTeX rendering.

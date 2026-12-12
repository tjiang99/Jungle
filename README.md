<p align="center">
  <img src="assets/branding/jungle-logo.svg" alt="Jungle — Research Library" width="380">
</p>

<p align="center">
  <strong>Native macOS research library for reading PDFs, verifying scientific citations, and linking papers to Obsidian notes.</strong>
</p>

---

**Jungle** (*Research Library*, formerly **ResearchLibrary**) keeps three components cleanly separated while connecting them in one native workflow:

- **Finder** owns your physical PDF files.
- **Jungle** maintains an offline local SQLite catalog of document identities, scientific metadata, reading progress, full-text search indexes, and verified BibTeX citations.
- **Obsidian** owns your personal Markdown research notes, linked back to Jungle records by stable UUIDs.

All reading, searching, OCR, and mathematical rendering operate completely offline on your Mac. Public bibliographic lookup is strictly opt-in per reference.

---

## Features

- **Organize from Collections.** Choose **Add Folder** to sync a directory and its descendants. Add an individual PDF to follow its original Finder path under **Individual Files**. Right-click a branch to sync it or remove it from Jungle. Drag a selection onto a folder to move the PDFs, onto a virtual collection to add membership, or onto **Drop to classify** to set the material type.

- **Scientific title extraction & native math rendering:** Reconstructs multiline physics and scientific titles (Greek letters, superscripts, subscripts, particle charges, antiparticle bars, decay arrows) directly from PDF glyph geometry and on-device OCR; rejects journal citation banners (PRD, PRL, JHEP, PLB, EPJC, etc.) as titles while classifying published articles automatically; renders inline TeX natively across every list row and inspector with zero per-row WebViews.
- **Offline Markdown & KaTeX abstracts:** Preserves structured MathML/TeX metadata from providers and renders Markdown, inline math, display equations, and standalone `\begin{equation*}`/`\begin{align*}` blocks completely offline via bundled `KaTeX 0.16.22` and `markdown-it 14.1.1`.
- **Upgraded title correction:** Select text in the PDF reader (**Use as Title**) or drag a region for side-by-side PDF-text vs. on-device Vision OCR comparison, edit canonical inline TeX with live preview and syntax diagnostics, and preserve manual corrections across rescans, refreshes, and relaunches.
- **Evidence-based automatic citation matching:** Optional multi-provider discovery across INSPIRE-HEP, Crossref, DataCite, arXiv, Open Library, and DOI resolution. Automatically accepts corroborated matches with valid BibTeX, routes ambiguous or conflicting editions to **Needs review** with side-by-side local vs. online evidence, and exports clean `.bib` files for selections, collections, Finder directories, or the whole library.
- **CERN Document Server.** Filter across CDS records and cite an LHCb public note by its CERN report number. [Worked citation](docs/USER-GUIDE.md#cern-document-server-records)
- **Slides.** Use **Type → Slides** to find decks from Slides folders. Jungle extracts the title and speakers locally and skips citation review.
- **Unpublished work.** Right-click a reference and choose **Approve As Is** to pause reminders and automatic matching on this Mac. Choose **Reopen Review** when the work becomes available. The library record stays unchanged.
- **Confidential analysis-note privacy:** Recognizes internal analysis notes (`LHCb-ANA-*`, `LHCb-INT-*`, draft placeholders) and keeps them strictly local and excluded from external lookup and citation review.
- **Finder reconciliation & full-text search:** Index Finder directories in place or retain SHA-256-verified managed copies; reconcile moved, renamed, or revised PDFs; compare related versions; and search metadata, particle names (`Lambda_b`, `eta_c`), Unicode, TeX, and PDF pages locally via SQLite FTS5 (**⇧⌘F**).
- **Bidirectional Obsidian integration:** Create or link Markdown notes with YAML identity metadata (`library_id`) and UUID-based return links (`researchlibrary://` and `jungle://`) that survive file renames and moves.
- **Safe backup & recovery:** Consistent SQLite online backups verified with `integrity_check` and SHA-256 PDF checks, non-destructive schema upgrades, bulk-trash confirmation, and recovery guidance for missing or empty catalogs.

---

## Screenshots

*(All screenshots captured from live macOS desktop tests using synthetic or public fixtures.)*

| Collections | Classifying two selected materials |
| :---: | :---: |
| ![Folder and virtual collection navigation](docs/screenshots/v1.0.3/collections-light.png) | ![Two PDFs classified as analysis notes](docs/screenshots/v1.0.3/classification-drop.png) |

| Welcome & Branding | Scientific PDF & Rendered Math Title |
| :---: | :---: |
| ![Jungle welcome window](docs/screenshots/v1.0.1/jungle-welcome.png) | ![Scientific PDF reader and rendered math title](docs/screenshots/v1.0.1/jungle-scientific-pdf.png) |

| Offline Mathematical Abstract (Light) | Compact Dark Mode & Title Editor |
| :---: | :---: |
| ![Offline KaTeX abstract in light mode](docs/screenshots/v1.0.1/jungle-abstract-light.png) | ![Offline KaTeX abstract in compact dark mode](docs/screenshots/v1.0.1/jungle-abstract-dark.png) |

| Manual Inline TeX Editor with Live Preview | Local Full-Text Page Search |
| :---: | :---: |
| ![Title editor with live TeX preview](docs/screenshots/v1.0.1/jungle-title-editor.png) | ![Full-text page search](docs/screenshots/v1.0.1/jungle-page-search.png) |

---

## Installation (macOS 14+)

Jungle ships as a universal macOS binary (`arm64` Apple Silicon + `x86_64` Intel) targeting macOS 14.0 and later.

### Option 1: macOS Installer Package (`.pkg`)

1. Verify checksums inside the release directory:
   ```sh
   shasum -a 256 -c SHA256SUMS
   ```
2. Open **`Jungle-1.0.8-macOS.pkg`** to install **`Jungle.app`** into `/Applications`.
   - The installer contains no privileged scripts or background services and never deletes existing `ResearchLibrary.app` installations, catalogs, PDFs, or Obsidian vaults.

### Option 2: Portable ZIP Archive (`.zip`)

1. Verify `SHA256SUMS` and extract **`Jungle-1.0.8-macOS.zip`** into `/Applications` or a dedicated local folder.
2. Launch **`Jungle.app`**.

### Updating an installed Jungle app

Quit Jungle and run the newer Jungle installer. Each version replaces the app at `/Applications/Jungle.app`. Your catalog, preferences, Finder folders and Obsidian notes have separate locations. Open **Jungle → About Jungle** to check the installed version.

### Upgrading from ResearchLibrary v1.0

Jungle preserves full backward compatibility with ResearchLibrary's internal bundle ID (`org.researchlibrary.ResearchLibrary`), preferences, schema v4 SQLite catalog (`~/Library/Application Support/ResearchLibrary/Library/`), recovery snapshots, and `researchlibrary://` return links (while also supporting the `jungle://` alias). Back up your catalog first (**File → Back Up or Restore Library… → Back Up Now**), then open **Jungle.app** — existing libraries reopen directly with all UUIDs, metadata, citations, archived legacy summaries, and Obsidian links intact. See [docs/USER-GUIDE.md](docs/USER-GUIDE.md#move-an-existing-library-to-jungle) for full migration and rollback steps.

---

## Privacy Model

- **Offline first:** PDFs, metadata, OCR, full-text indexes, and KaTeX previews run strictly on-device.
- **Explicit public authorization:** External HTTPS requests to public bibliographic providers occur only for Reference materials explicitly authorized by the user. PDF bytes and notes are never uploaded.
- **Hardened transport & rendering:** Ephemeral `URLSession` (no cookies/credentials), strict HTTPS + allowlisted provider redirects, XXE-disabled XML/MathML parsing, non-persistent `WKWebView` with strict local CSP (`default-src 'none'`), and owner-only (`0600`) private report exports.

See [SECURITY.md](SECURITY.md) for full security and privacy details.

---

## Build, Test & Package from Source

### Get the source

Use a version of Git that supports SHA-256 repositories.

```sh
git clone https://github.com/tjiang99/Jungle.git
cd Jungle
```

### Requirements

- macOS 14.0 or later on Apple Silicon or Intel Mac
- Xcode 16+ (tested with Xcode 27.2 / macOS SDK 27.2) with Command Line Tools
- Optional: `tectonic` or a TeX/BibTeX installation for external bibliography typesetting checks

### Build & Test

Development builds and tests use the isolated Debug identity (`org.researchlibrary.ResearchLibrary.candidate.qa`, schemes `researchlibrary-qa://` and `jungle-qa://`) and disposable synthetic catalogs:

```sh
# Build Debug app
xcodebuild build -scheme ResearchLibrary -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .build

# Run unit & integration test suite
xcodebuild test -scheme ResearchLibrary -destination 'platform=macOS' \
  -derivedDataPath .build -parallel-testing-enabled NO \
  -only-testing:ResearchLibraryTests

# Run native desktop UI tests (requires logged-in macOS desktop with Accessibility/Automation access)
swift scripts/capture-test-windows.swift -only-testing:ResearchLibraryUITests
```

### Package a Universal Release (`.app`, `.zip`, `.pkg`)

From a clean committed revision:

```sh
zsh scripts/package-release.zsh
```

Outputs `Jungle.app`, `Jungle-1.0.8-macOS.pkg`, `Jungle-1.0.8-macOS.zip`, `SHA256SUMS`, and `RELEASE-NOTES.md` in `build/Jungle-1.0.8/`. Set `DEVELOPER_ID_APP` and `DEVELOPER_ID_INSTALLER` in the environment if signing with Apple Developer ID certificates.

*(Note: macOS CI builds and native UI tests require a macOS runner with Xcode installed.)*

---

## Known Limitations

- **Signing & notarization:** Local releases use hardened ad-hoc code signing (`Sign to Run Locally`) and an unsigned `.pkg` installer because Apple Developer ID signing and notarization credentials are not configured in this local environment. On another Mac, macOS Gatekeeper will require explicit user confirmation unless re-signed and notarized with a Developer ID.
- **Hardware coverage:** Both `arm64` and `x86_64` binary slices are built and verified (Intel slice exercised via Rosetta 2 on Apple Silicon); testing on native Intel hardware and a full VoiceOver accessibility pass remain manual checks.
- **Broken PUA math fonts on private PDFs:** Public papers with broken Type 1 math font encodings recover automatically via DOI/arXiv/INSPIRE metadata; confidential internal PDFs without a public record rely on the built-in manual inline-TeX editor and PDF-vs-OCR region comparison.

---

## Documentation & Attribution

- [Everyday User Guide](docs/USER-GUIDE.md)
- [Architecture](docs/ARCHITECTURE.md) · [Requirements](docs/REQUIREMENTS.md) · [Roadmap](docs/ROADMAP.md)
- [Changelog](CHANGELOG.md) · [Release Notes](docs/RELEASE-NOTES.md)
- [Verification notes](docs/acceptance/v1.0.8.md)
- [Contributing](CONTRIBUTING.md) · [Security & Privacy](SECURITY.md) · [Third-Party Notices](THIRD_PARTY_NOTICES.md)

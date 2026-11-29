# ResearchLibrary

A standalone local macOS catalog for publications, analysis notes and other research materials. The library folder contains library.sqlite, managed PDF copies in PDFs/, and Exports/ and Backups/ directories. The source checkout and Obsidian vault stay separate.

## Build and launch

The deployment target is macOS 14. Development and testing used Xcode 27.2 on Apple silicon running macOS 27.2.1.

~~~sh
xcodebuild -scheme ResearchLibrary -configuration Release -derivedDataPath .build build
open .build/Build/Products/Release/ResearchLibrary.app
~~~

The packaged release is in build/ResearchLibrary-0.2/ResearchLibrary.app, with a ZIP beside the versioned folder. Copy the app to Applications if desired. The app runs independently of Xcode and Codex.

## First local pilot

1. Launch the release into a fresh, local temporary library using the command below. File → New Temporary Library does the same inside the app. This leaves the remembered production library choice intact.
2. Click Import Folder, choose ~/Documents/LHCb/CharmlessBdecay in the native panel, then inspect the discovery preview. All document processing happens locally after you click Import for Review. You can cancel while processing. Already committed references remain available.
3. Read Import Results and expand Diagnostic details. Save Report writes an aggregate JSON file to the destination you choose. The per-file list shows failures and possible matches locally. File → Last Import Results reopens the most recent completed batch during the session.
4. Choose Review imported materials. Inspect the PDF, click Edit, and check the category, identifiers, revision, dates and source text attribution. Use Review to confirm individual fields, or Confirm All and Save after reviewing the entire record. The next pending item is selected. Your short summary is independent of the PDF’s extracted abstract or overview.
5. To keep a temporary library beyond OS cleanup, quit the app and copy its entire folder to a durable, approved location. Use Choose Library Folder to open that copy. Choose a permanent library deliberately before starting production imports.

~~~sh
open -n build/ResearchLibrary-0.2/ResearchLibrary.app --args --temporary-library
~~~

**Confidentiality on this Mac.** The requested ~/Documents/LHCb/ResearchLibrary folder exists. Finder’s iCloud Documents flag was enabled and the Documents directory matched iCloud Drive’s Documents directory by filesystem identity. Files placed there can sync through macOS, including the catalog and imported PDFs. For confidential LHCb materials, use the temporary library for the pilot and choose an approved unsynchronized location for durable storage unless cloud storage is authorized. The app’s offline operation is independent of OS-level sync. [Apple’s Desktop and Documents sync guidance](https://support.apple.com/en-us/109344)

## Everyday use

- Import PDF supports a single file or multiple selection. Drop files or folders onto the window for a batch preview.
- Use the sidebar to filter by category, review queue, reading state, collection or tag. Search and sort in the center column. Command-click or Shift-click to select multiple references for export.
- Use References or the export toolbar menu to export selected records, the current collection’s publications, or all publications. Explicit selection also includes non-publications. The citation editor accepts handwritten BibTeX and can generate an entry from saved, confirmed fields. The Citation inspector copies a single entry.
- Select Obsidian Vault and Edit Note Template are under References. The Note menu on each record links a chosen Markdown file or explicitly creates one. Clicking a linked note opens Obsidian. The default template includes the title, user summary and a link to the managed PDF.
- Quit all copies of the app and copy the entire library folder before upgrading or making a manual backup. Opening v1 migrates the catalog transactionally to v2. The v0.1 app cannot open a v2 library.

## Tests and design

~~~sh
xcodebuild test -scheme ResearchLibrary -destination 'platform=macOS' -derivedDataPath .build -parallel-testing-enabled NO
~~~

Tests generate PDFs and temporary catalogs, and use a synthetic vault. Native UI tests require a logged-in desktop and Xcode automation access. Add -only-testing:ResearchLibraryTests to run core, performance and hosted-view tests alone.

ResearchLibrary/Core contains storage, discovery, extraction, diagnostics, BibTeX and vault operations. ResearchLibrary/UI contains the catalog, inspector, editors and batch queue. Design/AppIcon.svg is the editable icon source and ResearchLibrary/Assets.xcassets contains its macOS renditions.

[Requirements](docs/REQUIREMENTS.md) · [Architecture and migration](docs/ARCHITECTURE.md) · [Roadmap](docs/ROADMAP.md) · [v0.1 report](docs/V0.1-REPORT.md) · [v0.2 report](docs/V0.2-REPORT.md)

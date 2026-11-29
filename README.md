# ResearchLibrary

ResearchLibrary is a standalone macOS catalog for research PDFs and references. Import copies into a library you choose, organize one document in multiple collections, review its metadata and read its PDF locally.

## Launch v0.3

Open **build/ResearchLibrary-0.3/ResearchLibrary.app**, or unzip **build/ResearchLibrary-0.3-macOS.zip** and open the app. For a disposable first run, use the command below from this checkout.

~~~sh
open -n build/ResearchLibrary-0.3/ResearchLibrary.app --args --temporary-library
~~~

For durable storage, choose **File → Choose Library Folder**. A suitable local destination is **~/Library/Application Support/ResearchLibrary/Library**. Create an empty folder there using the picker. On this Mac, Documents is synchronized through iCloud. The previously selected ~/Documents/LHCb/ResearchLibrary remains available through the picker.

Quit other copies before upgrading a library. Make a complete copy of its folder for backup. Opening v1 or v2 asks for confirmation. **Back Up and Upgrade** creates a verified, versioned SQLite snapshot in Backups before migration to v3. This snapshot contains catalog data. The PDFs directory contains the attachments. See the [migration and recovery notes](docs/ARCHITECTURE.md).

## Import and review

1. Choose **Import PDF Files** for a single review or a multiple-file batch. **Import Directory** discovers PDFs recursively. You can also drop files and directories onto the library window.
2. In the preview, check the count and folder names. Select **Preserve folders as nested collections** to keep the selected directory and its subfolders. **Import for Review** starts the queue. Cancel stops new work after the current cooperative cancellation point.
3. Results list imports, exact duplicates, possible identifier matches and failures. Expand diagnostic details or save the local aggregate report. To continue an interrupted batch, select its source again. Existing exact copies are recognized before staging.
4. Open **Needs review**, select a record and click **Edit**. Choose fields from the menu. Wide reviews show the opening text beside the form. Compact reviews have a Fields / Opening pages switcher. Save individual confirmations under **Review**, or use **Confirm All and Save**. The editable short summary and extracted abstract have separate fields.

## Catalog and reader

- Use Command-click or Shift-click for multiple selection. Right-click a catalog row or use **References**. **Move to Recently Deleted** (⌘⌫) preserves the record and managed PDF. Open **Recently Deleted** to restore (⇧⌘R) or permanently delete a selection after confirmation.
- In a collection, **Remove from This Collection** removes membership in that path and its descendants. Other memberships remain available. Use the collection outline to navigate nested names.
- Right-click one active reference to reveal its managed PDF in Finder, open it in the default app, copy BibTeX or copy a saved website link.
- Use the sidebar, search (⌘F), sort control and filter menu. The filter menu combines material type, reading status, collection and tag. The editor supports the built-in material types and a custom name.
- Read in the PDF inspector and resume at the saved page. Drag the split dividers to adjust the columns. Use Metadata to read complete values and inspect field sources.
- **Fetch Metadata** is available for eligible public materials with a confirmed arXiv ID or DOI. Open the Metadata inspector or the References menu, inspect the identifier and click **Look Up Identifier**. INSPIRE supplies the record and BibTeX. A DOI missing from INSPIRE can fall back to Crossref. Choose individual changes in the preview. Conflicting values and an existing citation key require explicit selection. Local importing, editing and reading work offline.
- The existing References export and Obsidian actions remain available. Choose a vault explicitly before linking or creating Markdown. Templates apply only to newly created notes.

## Build and test

Requires Xcode with the macOS SDK. The release targets macOS 14 and later.

~~~sh
xcodebuild -scheme ResearchLibrary -configuration Release -derivedDataPath .build build
xcodebuild test -scheme ResearchLibrary -destination 'platform=macOS' -derivedDataPath .build -parallel-testing-enabled NO
~~~

The normal suite uses synthetic temporary libraries. The real-PDF and live-public-provider tests are opt-in. Native UI tests require a logged-in desktop with automation access. The [verification report](docs/V0.3-REPORT.md) includes the public fixture names, release measurements, screenshots, limitations and manual acceptance procedure.

[Requirements](docs/REQUIREMENTS.md) · [Architecture](docs/ARCHITECTURE.md) · [Roadmap](docs/ROADMAP.md) · [v0.2 report](docs/V0.2-REPORT.md) · [v0.1 report](docs/V0.1-REPORT.md)

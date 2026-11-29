# ResearchLibrary

ResearchLibrary is a standalone macOS catalog for research PDFs and references. Index Finder PDFs in place or retain managed copies. Each indexed document has a stable identity and can link to an editable Obsidian note.

## Launch v0.4.1

Open **build/ResearchLibrary-0.4.1/ResearchLibrary.app**, or unzip **build/ResearchLibrary-0.4.1-macOS.zip** and open the app. For a disposable first run, use the command below from this checkout.

~~~sh
open -n build/ResearchLibrary-0.4.1/ResearchLibrary.app --args --temporary-library
~~~

For durable storage, choose **File → Choose Library Folder**. A suitable local destination is **~/Library/Application Support/ResearchLibrary/Library**. Create an empty folder there using the picker. On this Mac, Documents is synchronized through iCloud. The previously selected ~/Documents/LHCb/ResearchLibrary remains available through the picker.

Quit other copies before upgrading a library. Make a complete copy of its folder for backup. Opening v1, v2 or v3 asks for confirmation. **Back Up and Upgrade** creates a verified, versioned SQLite snapshot in Backups before migration to v4. This snapshot contains catalog data. The PDFs directory contains the attachments. See the [migration and recovery notes](docs/ARCHITECTURE.md).

## Repair an existing library

1. Quit all copies of ResearchLibrary and copy the entire existing catalog folder, including its PDFs, to a durable local folder. Keep that backup. Open the working catalog in v0.4.1 through **File → Choose Library Folder**. A temporary validation folder can disappear during macOS cleanup. **Library Health → Test Obsidian Connection** shows the active database and bundle paths.
2. Open **All Materials**, select the records and use **References → Repair Selected Records → Re-extract Metadata**. Review the saved and proposed values. Expand **Title candidates** to see page and source. Click **Apply Selected Changes**. An interrupted preview can be repeated. A stale record cancels the whole apply transaction. **Re-extract Title** and **Reclassify Material Type** limit the preview to those fields. Use **Edit → Reference → Title candidates** to choose another candidate.
3. For a public record choose **Metadata → Fetch Metadata** or **Citation → Fetch BibTeX**. Inspect the exact identifier or title and author before clicking **Look Up Identifier**. Review conflicts individually. For a selection use **Repair Selected Records → Fetch Missing BibTeX** and confirm the displayed public lookup values. When offline, use **Generate BibTeX**. **Edit**, **Copy**, and **Export BibTeX** are available from Citation or References. Internal analysis notes can keep citation fields empty.
4. Managed PDFs can link directly to Obsidian. Choose **Select Obsidian Vault** and select the folder containing `.obsidian`. Use **Note → Link Existing Note** to adopt a note or **Create Note from Template** for a new one. Linking adds an identity and a return URI to the existing YAML. The health test checks note paths, permissions and both URL handlers. **Use This App for Return Links** asks macOS to route that scheme to the running bundle.
5. For the CharmlessBdecay pilot, retain the existing Finder folder and leave automatic creation off. Review the case-level results and recovery locations in the [v0.4.1 report](docs/V0.4.1-REPORT.md). Production vault migration requires separate approval.

## Finder and Obsidian

1. Select the Finder Directories toolbar menu and choose **Register Research Directory**. ResearchLibrary indexes the PDFs already there. The sidebar mirrors the physical hierarchy. Browse the root or a subdirectory, then use **Import PDF Files**, **Import Directory** or a Finder drop. For external sources, confirm a destination inside a registered root.
2. Open **Library Health** from that menu. Choose **Configure Notes Folder**, select a vault, then a research subtree within it. The automatic-creation checkbox applies when configuring the directory. In manual mode, select an indexed record and use **Note → Create Mirrored Note**. The two templates in the subtree's Templates folder can be edited in Obsidian.
3. Open the note from the document inspector. New notes contain a ResearchLibrary link and a local PDF link. The catalog UUID and document UUID make the record link independent of file names. After editing catalog metadata, **Note → Update Managed Properties** refreshes the designated YAML properties. Refreshing keeps the original heading and body. A direct file URL in the body records the location at creation. After a Finder move, the record link and updated pdf_uri property lead to the current file.
4. Rename a disposable PDF or note, then choose **Rescan Research Directories**. Startup also reconciles registered directories. Health shows missing files, note problems, duplicate groups and identity conflicts. For a changed PDF, choose whether to retain a separate version. **Relink Missing PDF** accepts matching bytes within a registered root. Removing an indexed record leaves its Finder PDF and Markdown note intact.
5. Existing managed-copy records retain their ownership. To opt in individually, register the original's Finder directory and choose **Switch to Indexed Original** on the managed record. The app verifies identical bytes, retains its UUID and keeps the managed recovery copy. A purge can remove that managed copy under the existing cleanup policy.

The [Stage A plan](docs/V0.4-PLAN.md) records the pilot inventory, private backup location and approval boundary. The [v0.4 report](docs/V0.4-REPORT.md) describes validation and open limits.

## Managed-copy import and review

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
- Public lookups use INSPIRE first. Confirmed record IDs, version-normalized arXiv IDs, DOIs, report numbers and title plus author are supported. Exact matches can supply a provider citation independently of local title or authors.
- The existing References export and Obsidian actions remain available. Choose a vault explicitly before linking or creating Markdown. Templates apply only to newly created notes.

## Build and test

Requires Xcode with the macOS SDK. The release targets macOS 14 and later.

~~~sh
xcodebuild -scheme ResearchLibrary -configuration Release -derivedDataPath .build build
xcodebuild test -scheme ResearchLibrary -destination 'platform=macOS' -derivedDataPath .build -parallel-testing-enabled NO
~~~

The normal suite uses synthetic temporary libraries. The public-PDF and live-provider tests are opt-in. Native UI tests require a logged-in desktop with automation access. See the [v0.4.1 verification report](docs/V0.4.1-REPORT.md) for the benchmark, screenshots, installed-Obsidian regression, and existing-library repair procedure. The [v0.3 report](docs/V0.3-REPORT.md) also records the earlier public fixtures and measurements.

[Requirements](docs/REQUIREMENTS.md) · [Architecture](docs/ARCHITECTURE.md) · [Roadmap](docs/ROADMAP.md) · [v0.2 report](docs/V0.2-REPORT.md) · [v0.1 report](docs/V0.1-REPORT.md)

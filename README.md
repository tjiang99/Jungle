# ResearchLibrary

ResearchLibrary is a standalone macOS catalog for research PDFs and references. Index Finder PDFs in place or retain managed copies. Each indexed document has a stable identity and can link to an editable Obsidian note.

## Install the v1.0-rc2 release candidate

Open **build/ResearchLibrary-1.0-rc2/ResearchLibrary.app** or extract **build/ResearchLibrary-1.0-rc2-macOS.zip** into a separate folder. The universal build targets macOS 14 and later. This locally signed candidate has its own preferences, Application Support directory and `researchlibrary-rc` note links. For local acceptance, keep the existing application installed.

Choose **Open or Create Permanent Library** on the welcome screen for an independent working catalog in `~/Library/Application Support/org.researchlibrary.ResearchLibrary.candidate/Library`. The sidebar always shows the active path. **Save as Permanent Library** copies a temporary session into Application Support with its UUIDs and verified managed PDFs. If that destination already holds a library, the app gives the new copy a distinct name.

## Daily workflow

1. Register a Finder directory to read PDFs in place, or import a PDF as a managed copy. Use **References → Identify and Repair Current View** to check existing records and repair legacy scientific titles or classifications non-destructively. The optional **Check Author Lines** action compares English cover lines using this Mac’s name recognizer and displays its evidence for local inspection. Analysis notes use the PDF, optional abstract and linked Obsidian note. A local title-quality flag opens a separate task from citation review.
2. For a public reference, choose **Authorize & Auto-Match**. Verified MathML/TeX titles and structured LaTeX abstracts are preserved and rendered natively without per-row WebViews. Check **Needs review** for genuine bibliographic decisions. Right-click a record to compare **Related Versions** or **Verify Selected Citations**. The export menu supports selected entries, collections, Finder directories and the library.
3. Press **⇧⌘F** to search document text, metadata, particle names (`Lambda_b`, `eta_c`), Unicode symbols, or TeX notation locally. Choose a result to open its page or metadata. **⌘F** searches the selected PDF, and **⌘L** focuses the catalog filter. Click the page counter for a page number or outline. The reader's actions menu includes one-page OCR for a scan, and **Use as Title** supports script-restored PDF selections, side-by-side PDF-text vs. OCR region comparison, inline TeX editing, and live rendered previews. Use **Note** to open or explicitly create an Obsidian note (personal summaries belong in Obsidian; any legacy `summary` saved by earlier versions remains intact in SQLite and appears read-only under **Metadata** only if non-empty).
4. Back up through **File → Back Up or Restore Library**. Reopen a verified snapshot through **Restore as New Working Library**. Indexed Finder files and user-authored Markdown live in their original folders and need their own backups.

## Production acceptance and migration

Keep the stable and Gemini branches available. In the candidate, use **Restore from Backup → Choose Backup Folder** to select the earlier snapshot, then **Restore as New Working Library**. This reads the snapshot into a separate candidate folder. Compare counts, UUIDs, citations, notes and PDFs there. Open the private pilot report locally, inspect the three flagged titles, and authorize only the references you can disclose. A missing note can be linked to an existing file or deliberately recreated with **Note → Create Note**. Startup checks existing note identities. Explicit rescans can create notes when automatic creation was selected for a mapping.

After you approve the candidate, back up the active catalog and vault separately, review subsequent changes on both branches, and merge locally. A production build can then adopt the production bundle ID, a permanent working directory such as `~/Library/Application Support/ResearchLibrary/Library`, and the stable return-link scheme. Switch that handler only after testing the new build on a restored copy. Until that cutover, existing production links continue to open the currently registered app. Keep the previous app and a verified snapshot for rollback.

See the [v1.0-rc2 final refinement & audit report](docs/V1.0-RC2-REPORT.md) and the earlier [v1.0-rc acceptance report](docs/V1.0-REPORT.md) for full results and limits.

## Working with an existing library

1. Use **File → Back Up or Restore Library → Back Up Now** to save a verified catalog and its managed PDFs. Choose a listed backup and **Restore as New Working Library** to open a durable copy. Finder originals and vault notes belong to their respective folders.
2. The sidebar groups records into **Analysis notes** and **Reference materials**. **Edit → Reference → Workflow** changes the group. The secondary material type remains editable. Analysis notes can have a title, PDF, summary and note with all citation fields empty.
3. To fix a title, use **Metadata → Repair Selected Records → Re-extract Metadata** and inspect the proposed fields. In the PDF reader, select text and choose **Use as Title → Use Selected Text as Title**. For a scan, choose **Recognize Title Region**, drag over one page, check the text, then choose **Use as Title**.
4. Choose **Find Reference Online** and enter a public identifier, publication URL or title and authors. Compare years, editions and ISBNs, select a match, then choose **Apply Selected**. For a group of public records, select the rows and use **References → Allow Online Lookup for Selection**. **Citation → Generate BibTeX** creates a local entry from confirmed fields. The Citation view also supports copying, editing and export.
5. Choose **Connect Obsidian** in the toolbar. Select the existing vault, Finder PDF root, note destination relative to the vault, and template. Check the resolved filename, choose **Test Connection**, then **Save Connection**. Use **Note → Create Note**, **Link Existing Note**, **Open Linked Note** or **Reveal Note in Finder**. **File → Rescan Library** verifies attachments, corresponding Finder files and note identities.
6. **Abstract** renders the document's Markdown and TeX offline (including `\begin{equation*}`/`\begin{align*}` display environments). **Edit Abstract…** offers editable source and live rendered preview. **File → Export Library Review** writes a private record-by-record JSON report.

The pilot results, recovery limits and verification details are in the [v0.4.2 report](docs/V0.4.2-REPORT.md).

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
4. Choose **Review imported materials**, select a record and click **Edit**. Choose fields from the menu. Wide reviews show the opening text beside the form. Compact reviews have a Fields / Opening pages switcher. Save individual confirmations under **Review**, or use **Confirm All and Save**. The editable short summary and extracted abstract have separate fields.

## Catalog and reader

- Use Command-click or Shift-click for multiple selection. Right-click a catalog row or use **References**. **Move to Recently Deleted** (⌘⌫) preserves the record and managed PDF. Open **Recently Deleted** to restore (⇧⌘R) or permanently delete a selection after confirmation.
- In a collection, **Remove from This Collection** removes membership in that path and its descendants. Other memberships remain available. Use the collection outline to navigate nested names.
- Right-click one active reference to reveal its managed PDF in Finder, open it in the default app, copy BibTeX or copy a saved website link.
- Use the sidebar, catalog filter (⌘L), sort control and filter menu. The filter menu combines material type, reading status, collection and tag. The editor supports the built-in material types and a custom name.
- Read in the PDF inspector and resume at the saved page. Drag the split dividers to adjust the columns. Use Metadata to read complete values and inspect field sources.
- Search Crossref by title and authors or ISBN to compare editions. Exact HEP identifiers also support INSPIRE. Selecting a match retrieves its metadata and available provider BibTeX. The preview shows the source and any conflicting author names before you apply it.
- The existing References export and Obsidian actions remain available. Choose a vault explicitly before linking or creating Markdown. Templates apply only to newly created notes.

## Build and test

Requires Xcode with the macOS SDK. The release targets macOS 14 and later. Run `scripts/package-rc.zsh` in a fresh release checkout to produce and verify the universal ZIP.

~~~sh
xcodebuild -scheme ResearchLibrary -configuration Release -derivedDataPath .build build
xcodebuild test -scheme ResearchLibrary -destination 'platform=macOS' -derivedDataPath .build -parallel-testing-enabled NO
~~~

The normal suite uses synthetic temporary libraries. The public-PDF and live-provider tests are opt-in. Native UI tests require a logged-in desktop with automation access. The [v1.0 verification report](docs/V1.0-REPORT.md) records the current candidate. The [v0.4.1 report](docs/V0.4.1-REPORT.md) describes the earlier benchmark and repair corpus. The [v0.3 report](docs/V0.3-REPORT.md) also records the earlier public fixtures and measurements.

[Requirements](docs/REQUIREMENTS.md) · [Architecture](docs/ARCHITECTURE.md) · [Roadmap](docs/ROADMAP.md) · [v0.2 report](docs/V0.2-REPORT.md) · [v0.1 report](docs/V0.1-REPORT.md)

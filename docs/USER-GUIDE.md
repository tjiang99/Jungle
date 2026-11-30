# ResearchLibrary user guide

## Choose a permanent library

On first launch, **Open or Create Permanent Library** opens the standard local catalog at `~/Library/Application Support/ResearchLibrary/Library/`. **Choose Library Folder…** lets you select the folder containing an existing `library.sqlite`. The sidebar shows the active path. If a remembered folder is temporary or belongs to acceptance testing, choose a permanent catalog or explicitly reopen the scratch folder. Keep the catalog, search cache and recovery snapshots on a local disk. Your Finder research directory and Obsidian vault can remain in their current locations.

**Use a Temporary Library** creates a scratch session. To keep it, use **Save as Permanent Library** on the sidebar while the session is open. The app copies the database and verified managed PDFs to a fresh permanent destination. If a folder already occupies the default destination, the new copy receives a distinct name.

## Add PDFs and reconcile Finder changes

- **Index a research directory.** Choose **File → Register Research Directory…**. Select the folder that already contains your PDFs. Its physical subdirectories appear in the sidebar. A nested directory view includes its descendants. Use virtual collections and tags to group reading across directories.
- **Import a new PDF or directory.** Choose **File → Import PDF Files…** or **Import Directory…**, or drop files into the app. In a catalog with registered directories, pick a destination inside a root for incoming files. PDFs already inside a root are indexed in place. In a catalog without registered roots, ResearchLibrary stages and verifies a managed copy. A single import opens **Review PDF**. Multiple managed imports show a preview with **Import for Review**.
- **After moving or replacing files in Finder**, choose **File → Rescan Research Directories**. The app checks path, filesystem identity and bytes. Open **File → Library Health…** for missing files, duplicate groups or a changed PDF that needs a decision. **Locate Directory…** reconnects a moved root. **Relink Missing PDF…** locates matching bytes. **Related Versions…** on the record explains links between editions or revisions.
- **Remove a record from the catalog** with **Move to Recently Deleted**. Choose **Recently Deleted → Restore to Library** to bring it back. Permanent purge can remove managed PDF bytes when the last record referencing them is purged. Indexed Finder originals and Markdown notes are independently owned.

## Identify, read and correct a document

Use **Edit → Reference → Workflow** in the record inspector to select **Analysis notes** or **Reference materials**. Internal drafts, including placeholder LHCb identifiers on a title page, can use a PDF, title, optional abstract and note. Public references can also carry DOI, arXiv, ISBN, publisher and citation data. The material type is a separate field. The filter menu's **Library checks** can show **Check local title**, **Missing PDF**, **No linked note**, **Potentially private** or **Awaiting public lookup permission**.

A new reference imported from a PDF keeps its extracted abstract available for review. In **Review**, check **Abstract** to confirm the printed wording or edit the abstract yourself. An authorized match can supply the provider’s mathematical abstract while the PDF extraction is still unconfirmed.

The **Abstract** tab displays Markdown and mathematical TeX offline. **Edit Abstract…** or **Add Abstract…** opens the source editor. Earlier personal summaries are readable in **Metadata → Legacy saved summary (read-only)** when present. Write new research commentary in the linked Obsidian note.

For a title broken across lines or missing a charge, compare the printed PDF with the saved source.

1. In the reader, select the printed title and use **Use as Title → Use Selected Text as Title…**. For a scan, choose **Recognize Title Region…**, drag over the title and compare the PDF text and on-device OCR.
2. Edit the title and check the live preview. Inline TeX accepts expressions such as `$\Lambda_b^0 \to \eta_c(1S)pK^-$`. Pay particular attention to superscripts, subscripts and antiparticle bars. Use the source and printed PDF to resolve a warning or an unsupported expression.
3. Choose **Use as Title**. You can also use **Edit**, change the title, then choose **Save Changes**. When available, **Restore Provider Title** and **Reset to Extracted Title** supply alternative sources. A saved manual title stays with the record through a rescan.
4. To check several older records, select their directory or filtered view and use **References → Identify and Repair Current View…**. This local action makes a verified backup before applying reliable changes. **Inspect record** opens an outstanding decision. **Export Local Report…** includes the selected records' private evidence. The optional **Check Author Lines** action compares English byline evidence locally.

**⌘L** focuses the catalog filter. **⇧⌘F** searches titles, authors, identifiers, abstracts, tags and indexed PDF pages. It supports Unicode and searchable particle-name variants such as `Lambda_b` and `eta_c`. Select a page result to navigate there. **⌘F** restricts the search to the selected PDF. A page scanned as an image can be indexed on demand through **PDF actions → Recognize This Page for Search**. **Go to Page or Contents…**, zoom, fit, copy and **Reveal PDF in Finder** are available in the reader.

## Match a reference and export BibTeX

Enable **Authorize public lookup & auto-match after saving** in the import editor only for material cleared for public lookup. For an existing reference, use **Citation → Authorize & Auto-Match**, or right-click the record for the same action. A group can be processed using **References → Authorize & Auto-Match Current View…**. Check the selection before granting permission. Internal and potentially confidential covers are checked locally. Recognized analysis notes stay out of **Needs review**.

Reliable matches apply automatically. If two editions or works remain plausible, **Needs review** shows local PDF evidence and proposed online candidates. Compare authors, year, identifiers, edition and title. Choose **Accept**, **Compare & Choose Alternative…**, **Reject Proposals** or **Enter BibTeX Manually…** as appropriate. For a public record without an identifier, **Find Online…** accepts a title and author or collaboration. Use **Retry Auto-Match** after a provider failure.

- Select **Citation → Copy BibTeX** for one entry. **Provider sources and provenance** exposes available evidence, including original provider BibTeX. **Generate BibTeX…** prepares an entry from confirmed local metadata.
- Right-click selected references and choose **Verify Selected Citations…**, or use **References → Verify Citations in Current View…**. Online rechecks apply only to references with saved public permission.
- The **References** menu includes **Export Selected References…**, **Export Collection Publications…**, **Export Directory References…** and **Export Library Publications…**. Collection and directory commands depend on the sidebar selection. Choose a new `.bib` file for a LaTeX project. The export can include valid entries when another reference needs work. Review reported skips or duplicate keys disambiguated in the exported file.

## Connect Obsidian

For one shared destination, choose **File → Connect Obsidian…**. Select **Existing vault** (the folder containing `.obsidian`), **Finder PDF root**, and **Note destination relative to vault**. For example, enter `Papers/Detector` for that subfolder of your vault. Select a template, inspect **Resolved note path**, click **Test Connection**, then **Save Connection**.

Choose **Note → Create Note** to write a new Markdown file, or **Link Existing Note…** to associate an existing file with the record. Linking adds the catalog identity and return link to the note. **Open Linked Note** opens it in Obsidian. Follow **Open in ResearchLibrary** in Markdown to return to the same record. Obsidian may request confirmation on first use.

For notes that should mirror a registered Finder directory, use **File → Library Health… → Configure Notes Folder…** on that root. Choose the vault and the matching research subtree. The app installs two templates in its `Templates` folder. This mapping supports **Create Mirrored Note** and **Update Managed Properties**. With an explicit global connection, **Note** uses that connection for manual creation. The root's automatic-creation setting applies when configuring the mapping and on intentional scans. Opening a restored catalog checks existing associations. A missing note or duplicate document UUID can be reviewed in **Library Health…**.

## Back up and restore

Use **File → Back Up or Restore Library… → Back Up Now** and wait for **Backup verified.** A backup contains the SQLite catalog and managed PDF files verified by SHA-256. Indexed Finder PDFs and Obsidian notes need separate backups. Store an additional copy of the complete verified snapshot folder on a backup disk if needed.

Select a listed backup or use **Choose Backup Folder…** to select a complete external snapshot. Choose **Restore as New Working Library**. The app opens the new copy under `~/Library/Application Support/ResearchLibrary/Libraries/`. Check the **Active library** path, document count, a linked note and a PDF before continuing. When an expected path is missing or the active list unexpectedly reads zero, check the volume, selected catalog and **Recently Deleted** before creating another catalog.

## Move an existing library to v1.0

1. In the previous app, note the active catalog path, make a verified backup, then quit it. Preserve its app bundle, the backup folder, Finder originals and a separate vault backup.
2. Keep the v1.0 bundle in a distinct folder. For a first inspection without reopening an earlier catalog, start its executable with `--temporary-library`. For example, from the final release folder, run `./ResearchLibrary.app/Contents/MacOS/ResearchLibrary --temporary-library`.
3. From that scratch session, open **File → Back Up or Restore Library… → Choose Backup Folder…**. Select the verified snapshot and use **Restore as New Working Library**. Compare counts, titles, PDFs, citations, reading states and selected notes on that permanent copy. Older schemas present **Back Up and Upgrade** before migration. Review any uncertain title locally and clear individual public references for online lookup only when appropriate.
4. macOS can select a newly launched copy as the URL handler because both production versions share a bundle ID. After opening either version, check **File → Library Health… → Test Obsidian Connection** to see which copy currently receives return links. When you accept the working copy, choose **Use This App for Return Links…** from the version you want if the reported handler points elsewhere. Test a note's return link. Existing production `researchlibrary://open` links can identify a record with or without a catalog parameter. Candidate or QA links that use a dedicated scheme continue to belong to those builds.
5. For rollback, quit v1.0, open the preserved earlier app, and restore the pre-cutover snapshot into a separate working folder or explicitly reopen the original catalog. Recheck the active path and production URL handler. Preserve any newer working copy so that later edits can be reconciled.

# Jungle (Research Library) user guide

## Choose a permanent library

On first launch, **Open or Create Permanent Library** opens the standard local catalog at `~/Library/Application Support/ResearchLibrary/Library/` (retained for seamless compatibility with earlier ResearchLibrary catalogs and backups). **Choose Library Folder…** lets you select the folder containing an existing `library.sqlite`. The sidebar shows the active path (`~/…`). If a remembered folder is temporary or belongs to acceptance testing, choose a permanent catalog or explicitly reopen the scratch folder. Keep the catalog, search cache and recovery snapshots on a local disk. Your Finder research directory and Obsidian vault can remain in their current locations.

**Use a Temporary Library** creates a scratch session. To keep it, use **Save as Permanent Library** on the sidebar while the session is open. The app copies the database and verified managed PDFs to a fresh permanent destination. If a folder already occupies the default destination, the new copy receives a distinct name.

## Add PDFs and reconcile Finder changes

- **Add a Finder folder.** Choose **Add Folder…** in Collections or the File menu, or drop the folder on the library window. Its subfolders appear immediately. Jungle watches the directory for new PDFs, moves and revisions. Right-click a folder or subfolder for **Sync Now**.
- **Add one or several PDFs.** Choose **File → Add PDF Files…**. Save the single-file review or confirm the multi-file preview. Jungle opens the original PDFs in place. **Collections → Individual Files** shows their Finder paths when their folders are outside the collection. Other PDFs alongside them stay outside the catalog. A saved file bookmark follows same-volume Finder moves and renames. Add the enclosing folder later to sync its other PDFs too.
- **Remove a whole folder.** Right-click a branch under **Collections** and choose **Remove Folder from Jungle**. The branch and its descendants disappear. Finder files stay where they are, and the materials remain in **All Materials**. On a virtual collection, the command removes its nested memberships. On an Individual Files branch it stops following the selected files in that branch. Choose **Add Folder…** or **Add PDF Files…** to resume following the originals.
- **Older imported copies.** If the catalog saved only filenames and collection names, use **Sync Now** on that collection and select its original Finder folder once. Jungle checks filenames and SHA-256 digests before connecting matching materials. You can also use **Follow Original PDF…** on one older managed material.
- **Check a missing or changed PDF.** Open **File → Library Health…** to review access problems, duplicate files or changes to a PDF’s contents. **Locate Directory…** reconnects a moved folder, and **Relink Missing PDF…** lets you select a file with matching bytes.
- **Remove a record from the catalog** with **Move to Recently Deleted**. Choose **Recently Deleted → Restore to Library** to bring it back. Permanent purge can remove managed PDF bytes when the last record referencing them is purged. Indexed Finder originals and Markdown notes are independently owned.

### Slides

Jungle treats PDF decks in a Finder folder named **Slides** and its subfolders as slides. The name is case-insensitive. Use **Type → Slides** to see them together. For a deck elsewhere, select it and choose **Change Material Type → Slides**.

After an update, quit Jungle with **⌘Q** and reopen it from Applications. Jungle groups existing decks under **Slides** automatically. Older managed copies with an unresolved type can also use their saved **Slides** collection path. Manual classifications take precedence.

Jungle reads the first slide for the title and speakers, using local text recognition when needed. It shows the filename if the title is unclear and leaves an unknown speaker blank. Choose **Edit** for optional corrections. Slides skip citation matching, abstracts, bibliography exports and metadata review. Finder syncing and PDF search still work.

Existing synced PDFs appear in this view on opening the catalog. Jungle keeps manual classifications and confirmed titles and authors. You can choose a different material type to override the folder rule.

## Organize materials from Collections

Select a row, Command-click additional rows, or Shift-click a range. Dropping the selection on a **folder** relocates its PDFs in Finder. Dropping on a **stack** adds the selected records to that virtual collection. To undo a membership, open the collection, right-click the selection and choose **Remove from This Collection**. **References → Move To…** (⌥⌘M) and the context menu offer a keyboard-accessible destination picker.

Expand **Drop to classify** and drag the selection to a material type. Setting **Analysis note** removes it from citation review. The inspector and the **Change Material Type** menu also support manual and custom types.

A physical move keeps the linked note at its existing vault path. Jungle updates its managed PDF properties and the standard generated PDF link. A custom Markdown link, an ambiguous identity or a missing vault can require attention in **Library health**. If a folder is disconnected during a move, reconnect it and use **Sync Now**. A conflicting filename prevents that move.

## Identify, read and correct a document

Select the material type in the inspector, or right-click one or more records and choose **Change Material Type**. Choosing **Analysis note** keeps existing citations and removes the requirement for public lookup. Changing its type again requires separate permission for public lookup. Select a folder or virtual group under **Collections**, then narrow the results by type, reading status, tag or check. **Reset Filters** clears the contextual filters.

A new reference imported from a PDF keeps its extracted abstract available for review. In **Review**, check **Abstract** to confirm the printed wording or edit the abstract yourself. An authorized match can supply the provider’s mathematical abstract while the PDF extraction is still unconfirmed.

The **Abstract** tab displays Markdown and mathematical TeX offline. **Edit Abstract…** or **Add Abstract…** opens the source editor. Earlier personal summaries are readable in **Metadata → Legacy saved summary (read-only)** when present. Write new research commentary in the linked Obsidian note.

For a title broken across lines or missing a charge, compare the printed PDF with the saved source.

1. In the reader, select the printed title and use **Use as Title → Use Selected Text as Title…**. For a scan, choose **Recognize Title Region…**, drag over the title and compare the PDF text and on-device OCR.
2. Edit the title and check the live preview. Inline TeX accepts expressions such as `$\Lambda_b^0 \to \eta_c(1S)pK^-$`. Pay particular attention to superscripts, subscripts and antiparticle bars. Use the source and printed PDF to resolve a warning or an unsupported expression.
3. Choose **Use as Title**. You can also use **Edit**, change the title, then choose **Save Changes**. When available, **Restore Provider Title** and **Reset to Extracted Title** supply alternative sources. A saved manual title stays with the record through a rescan.
4. To check several older records, select their directory or filtered view and use **References → Identify and Repair Current View…**. This local action makes a verified backup before applying reliable changes. **Inspect record** opens an outstanding decision. **Export Local Report…** includes the selected records' private evidence. The optional **Check Author Lines** action compares English byline evidence locally.

**⌘L** focuses the catalog filter. **⇧⌘F** searches titles, authors, identifiers, abstracts, tags and indexed PDF pages. It supports Unicode and searchable particle-name variants such as `Lambda_b` and `eta_c`. Select a page result to navigate there. **⌘F** restricts the search to the selected PDF. A page scanned as an image can be indexed on demand through **PDF actions → Recognize This Page for Search**. **Go to Page or Contents…**, zoom, fit, copy and **Reveal PDF in Finder** are available in the reader.

## Match a reference and export BibTeX

### CERN Document Server records

Use **Repository → CERN Document Server** above the material list to find CDS records across all material types. Jungle recognizes a CDS link saved in **Original URL**, **CDS record URL**, or a confirmed BibTeX `url` field. To add a link alongside a publisher URL, open **Edit Metadata → Publication → CDS record URL**. Analysis notes have the same field under **Reference**.

For **A tool for γ/π⁰ separation at high energies**, choose **Metadata → Change… → LHCb public note**. Open **Citation → Edit BibTeX…**, paste the complete entry and click **Save Changes**. The report number is **LHCb-PUB-2015-016**, issued by CERN in 2015. The citation can reach **Verified / Ready** with the journal and DOI fields empty. The entry uses the author order in reference 16 of Robinson and the CDS link cited in reference 164 of the CERN thesis linked below. [BibTeX entry](examples/LHCb-PUB-2015-016.bib) · [CDS record](https://cds.cern.ch/record/2042173) · [Author list](https://doi.org/10.1103/PhysRevD.105.L031903) · [Report details in CERN's repository](https://repository.cern/records/034yx-nt191/files/CERN-THESIS-2020-188.pdf#page=179)

For other CDS records, choose the type on the cover or record, such as **Thesis**, **Preprint**, **Technical report**, or **Journal article**. Leave **Publication status** blank when journal publication is unknown. Enter **Unpublished** when the document explicitly says so, or record the journal details when a published version is verified. The repository also hosts restricted material. [CERN resource types](https://repository.cern/docs/faq/)

### Online matching and export

For an unpublished thesis or another reference you want to keep unchanged, right-click the row and choose **Approve As Is**. You can also click the **Needs review** badge and choose **Approve As Is**. The row leaves the review queue, and Jungle pauses automatic matching. Your PDF, metadata, citation and proposed matches stay intact. The citation remains unverified.

Jungle remembers this choice on this Mac. To resume checks when the work becomes available, right-click the reference in **All Materials** and choose **Reopen Review**. New bibliographic evidence or a different PDF also triggers a fresh assessment.

Enable **Authorize public lookup & auto-match after saving** in the import editor only for material cleared for public lookup. For an existing reference, use **Citation → Authorize & Auto-Match**, or right-click the record for the same action. A group can be processed using **References → Authorize & Auto-Match Current View…**. Check the selection before granting permission. Internal and potentially confidential covers are checked locally. Recognized analysis notes stay out of **Needs review**.

Reliable matches apply automatically. If two editions or works remain plausible, **Needs review** shows local PDF evidence and proposed online candidates. Compare authors, year, identifiers, edition and title. Choose **Accept**, **Compare & Choose Alternative…**, **Reject Proposals** or **Enter BibTeX Manually…** as appropriate. For a public record without an identifier, **Find Online…** accepts a title and author or collaboration. Use **Retry Auto-Match** after a provider failure.

- Select **Citation → Copy BibTeX** for one entry. **Provider sources and provenance** exposes available evidence, including original provider BibTeX. **Generate BibTeX…** prepares an entry from confirmed local metadata.
- Right-click selected references and choose **Verify Selected Citations…**, or use **References → Verify Citations in Current View…**. Online rechecks apply only to references with saved public permission.
- The **References** menu includes **Export Selected References…**, **Export Collection Publications…**, **Export Directory References…** and **Export Library Publications…**. Collection and directory commands depend on the sidebar selection. Choose a new `.bib` file for a LaTeX project. The export can include valid entries when another reference needs work. Review reported skips or duplicate keys disambiguated in the exported file.

## Connect Obsidian

For one shared destination, choose **File → Connect Obsidian…**. Select **Existing vault** (the folder containing `.obsidian`), **Finder PDF root**, and **Note destination relative to vault**. For example, enter `Papers/Detector` for that subfolder of your vault. Select a template, inspect **Resolved note path**, click **Test Connection**, then **Save Connection**.

Choose **Note → Create Note** to write a new Markdown file, or **Link Existing Note…** to associate an existing file with the record. Linking adds the catalog identity and return link to the note. **Open Linked Note** opens it in Obsidian. Follow **Open in Jungle** (or existing **Open in ResearchLibrary** links) in Markdown to return to the same record. Both `researchlibrary://` and `jungle://` return links are supported. Obsidian may request confirmation on first use.

For notes that should mirror a registered Finder directory, use **File → Library Health… → Configure Notes Folder…** on that root. Choose the vault and the matching research subtree. The app installs two templates in its `Templates` folder. This mapping supports **Create Mirrored Note** and **Update Managed Properties**. With an explicit global connection, **Note** uses that connection for manual creation. The root's automatic-creation setting applies when configuring the mapping and on intentional scans. Opening a restored catalog checks existing associations. A missing note or duplicate document UUID can be reviewed in **Library Health…**.

## Back up and restore

Use **File → Back Up or Restore Library… → Back Up Now** and wait for **Backup verified.** A backup contains the SQLite catalog and managed PDF files verified by SHA-256. Indexed Finder PDFs and Obsidian notes need separate backups. Store an additional copy of the complete verified snapshot folder on a backup disk if needed.

Select a listed backup or use **Choose Backup Folder…** to select a complete external snapshot. Choose **Restore as New Working Library**. The app opens the new copy under `~/Library/Application Support/ResearchLibrary/Libraries/`. Check the **Active library** path, document count, a linked note and a PDF before continuing. When an expected path is missing or the active list unexpectedly reads zero, check the volume, selected catalog and **Recently Deleted** before creating another catalog.

## Move an existing library to Jungle

1. In your existing catalog, note the active library path, create a verified backup (**File → Back Up or Restore Library… → Back Up Now**), then quit the previous app. Keep your verified snapshot, Finder PDFs, and an independent backup of your Obsidian vault.
2. Install **Jungle.app** via `Jungle-1.0.8-macOS.pkg` (into `/Applications`) or extract `Jungle-1.0.8-macOS.zip` into a dedicated folder. For a first scratch inspection without reopening your remembered catalog, launch `./Jungle.app/Contents/MacOS/Jungle --temporary-library`.
3. Because Jungle preserves the internal ResearchLibrary catalog format (schema v4), preference domain, and Application Support folder, launching **Jungle.app** normally reopens your existing permanent library without losing records, metadata, citation keys, reading states, or note associations. You can also test on a separate copy first using **File → Back Up or Restore Library… → Choose Backup Folder… → Restore as New Working Library**.
4. Check **File → Library Health… → Test Obsidian Connection** to verify the active handlers for `researchlibrary://` and `jungle://`. If another build is still registered, choose **Use This App for Return Links…** in Jungle. Existing `researchlibrary://open` notes continue working without rewriting any Markdown files.
5. **Rollback:** Quit Jungle, open your retained previous app (or check out the `v1.0` Git tag and rebuild), restore the pre-cutover snapshot into a separate working folder or reopen the pre-cutover catalog, and recheck the return-link handler in Library Health.

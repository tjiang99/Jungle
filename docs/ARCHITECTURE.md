# Architecture

SwiftUI owns the catalog, inspector and review state. AppKit supplies the file panels. PDFKit, CryptoKit and the system SQLite library support offline extraction, hashing and persistence. The app has no third-party runtime dependencies.

## Schema history

The application ID is 0x524C4942. A BEGIN IMMEDIATE transaction checks the file identity and user_version before opening the catalog. A v1 database receives two nullable lookup columns, doi_key and arxiv_key, and their non-unique indexes. The migration decodes each old metadata document to populate the indexes and sets user_version to 2 last. A failure rolls back the entire migration. Existing JSON, record IDs, revisions, timestamps, review flags and PDF paths are preserved. Unknown or newer schemas produce an error.

The app asks for explicit upgrade consent when opening an older library, including a remembered library on launch. The refusal path checks the schema under the same writer lock and leaves the old version intact. Schema v3 adds a soft-deletion flag and a durable pending_pdf_removal table. Existing metadata JSON stays byte-identical. A SQLite online backup uses an independent reader while the migrating connection holds a writer reservation. The destination passes integrity_check and preserves the original user_version before its temporary filename is replaced. DDL and version changes share one transaction. On rollback, the prior catalog and completed backup remain usable. For recovery, quit all instances, copy the whole library to a separate local folder, and restore a snapshot as library.sqlite in that copy with compatible managed PDFs. Use a fresh copy without stale WAL, SHM or journal sidecars.

Catalog actions compare revision and deletion state for each selected record. An outdated selection rolls back the whole operation. Soft-deleted records preserve their PDF, review state, identifiers and memberships. Purge queues the hash and removes the record within one transaction. A second writer transaction verifies that no row references the path or hash, checks that the target is a regular file with the expected bytes and unlinks it. Clearing the cleanup entry happens last. Startup retries, including the case where unlink succeeded before the process quit. A replacement file or permissions error surfaces in the UI and leaves the cleanup entry for retry. The import source path is never used for deletion. Database snapshots can contain older catalog metadata until the owner removes the backup.

The existing JSON representation supports category, note ID, revision, document date, abstract/overview, editable summary, vault ID and relative note path. Fields can be absent. Legacy records derive their category from their existing subtype or bibliographic evidence. An explicit category overrides inference. New records can carry a set of pending field names. An absent set in an old reviewed record means its prior review stands. Origins and confirmation are independent. Changes to reading status or note links preserve outstanding reviews.

## Indexed storage in v4

The additive migration creates a stable catalog UUID, a table of registered roots, per-document indexed locations, unresolved scan issues, exact-copy exclusions and catalog settings. Managed relative paths and hashes remain in materials. An explicitly converted record may also retain its managed copy. The purge journal can address only the managed PDFs directory. Purging an indexed row remembers its last relative path and hash so an immediate rescan respects the removal.

Root bookmarks and filesystem identities help locate moved directories. A user can explicitly locate a replacement root with matching known files. Each indexed document stores the root ID, relative path, SHA-256, device, inode, birth time and change stamp. A complete scan detects missing files in a SQLite writer transaction. Unchanged files avoid repeated PDFKit work. A unique same-root move with unchanged bytes and filesystem identity retains the UUID. Equal content at another path, related identifiers or changed bytes produces a review decision. Cross-root moves and copies on another volume can be relinked explicitly. Incomplete directory enumeration preserves the previous snapshot. External copies stage on the destination volume, then publish through an exclusive hard link. An interrupted published copy can be indexed by rescanning.

## Note ownership and navigation

Each root can map to a distinct research subtree inside a selected vault. Templates install with exclusive file creation. The renderer substitutes {{properties}}, {{title}} and {{links}} in a single pass. It serializes strings and author lists as JSON-compatible YAML 1.2 values. Rendering requires an intact YAML identity. Filenames preserve Unicode, replace unsafe characters and have a bounded byte length. A colliding linked document gets a UUID suffix. An unclaimed matching title is a link candidate.

A note's library_id identifies its document. ResearchLibrary locates moved notes by this property without moving them itself. An interrupted creation can be recovered by UUID on the next scan. Explicit adoption stamps identity and the return URI while retaining the existing front matter and prose. Managed-property refreshes operate between exact YAML comment markers, coordinate file writes, compare source bytes and preserve the body. A damaged managed block or duplicate identity requires review. Obsidian handles its own internal links. [Obsidian link handling](https://help.obsidian.md/links)

The app declares researchlibrary in CFBundleURLTypes. Incoming open URLs require a UUID, can include a known catalog UUID, and are held until the catalog loads. Obsidian opens a percent-encoded absolute note path. [Apple URL scheme documentation](https://developer.apple.com/documentation/xcode/defining-a-custom-url-scheme-for-your-app) · [Obsidian URI](https://help.obsidian.md/uri)

## Files and interruption recovery

A store actor performs SQLite and file work outside the main actor. A draft opens a unique, mode-0600 staging file with an exclusive advisory lock. It streams and hashes a source snapshot in 1 MiB chunks. PDFKit inspects that copy. Within a SQLite writer transaction, the store rechecks the hash and publishes a same-volume hard link to the staged inode. The staging name and lock survive through commit. A failed transaction removes its new link. Successful commits leave a relative PDFs/<hash>.pdf reference.

On opening the library, a writer transaction tries nonblocking locks on app-named staging files. Live reviews remain untouched. For an abandoned multiply linked file, recovery checks its hash, inode, device and database reference before removing an uncommitted managed link. It removes the abandoned staging name after reconciliation. A pre-existing published file can be adopted only if its hash matches. This design requires a local filesystem with working hard links, advisory locks and SQLite locking. Quit v0.1 before upgrading a library.

## Import and extraction

A source fingerprint is checked before allocating a staging file. New content is hashed again while copying, and the captured bytes determine the final identity. The extra source read protects the saved snapshot if the source changes. Optional nested collection paths are built relative to each selected directory's parent. Importing duplicate bytes can add a membership to the existing reference. Sidebar nodes aggregate descendant memberships and count each record once.

Single-file import presents review before commit. Multi-selection, folder selection and drops share the discovery and batch model. Discovery walks directories off the main actor and deduplicates overlapping input paths. The preview shows local paths. Processing retains one active PDF draft at a time. Committed batch records start in Needs review. Cancellation stops new work and preserves committed rows. A synchronous PDFKit operation must return before its cancellation check can run.

PDFExtraction handles embedded attributes, up to three opening pages and first-page identifiers. FrontPageMetadata evaluates document headings, prominent line typography, labelled dates, note headers and bounded abstract/summary/overview sections. Bibliography boundaries restrict extraction. Unlabelled arbitrary URLs and file timestamps are insufficient evidence for a document website or publication year. Opening text stays in memory except for separately identified excerpt fields. PDFView opens its own managed document.

The unique byte hash is independent of non-unique bibliographic matches. DOI comparison normalizes common resolver forms and case. arXiv comparison also drops version suffixes. Both operate locally. The application never merges records automatically.

## Integrations and diagnostics

BibTeX retains supplied entries as text. The parser accepts a single ordinary entry, nested brace groups, quoted values, concatenation and bare tokens. Export checks key agreement, syntax and collisions before creating output. Generated entries omit unconfirmed fields. A miscellaneous entry can represent incomplete metadata.

Vault selection is per library on this Mac. Preferences map vault identifiers to chosen directories. The record stores its vault identifier and relative Markdown path. Note creation expands a template once and uses exclusive creation. Opening emits a percent-encoded absolute-path URI so same-named vaults can be distinguished. If linking fails after explicit file creation, the app preserves the new note and offers linking as the recovery path. [Obsidian URI reference](https://help.obsidian.md/Extending+Obsidian/Obsidian+URI)

Diagnostics serialize counts and processing time. Per-file paths, errors, titles and extracted prose belong to the local session UI and are excluded from the JSON report. Field counts use successes in the batch as their denominator. Last Import Results remains available during the same library session. Save Report creates a durable copy at the chosen location.


## Classification and public records

MaterialType maps legacy subtype spellings at read time. UI changes to a type update its category. A custom type stays in the metadata document. Collection membership, tags, reading state, publication date and arXiv version submission date are independent fields. Pending imported records can reopen the bounded opening-text preview from the managed PDF.

PublicIdentifier rejects analysis notes and note IDs, requires an eligible type and confirmed identifier, normalizes its syntax and exposes only the identifier to the network layer. A user opens the preview and explicitly initiates a lookup. The ephemeral HTTPS session accepts same-host redirects. The provider must echo the exact bibliographic identifier. INSPIRE supplies metadata and BibTeX for arXiv and DOI routes. A missing DOI record can use the Crossref works and BibTeX transformation endpoints. An unmatched record, invalid response or transport failure leaves the saved record intact. Citation retrieval can fail independently of metadata.

CatalogProposal compares fields before saving. Empty fields are preselected. Replacing a local value requires a checked row. The supplied citation and its key are applied together. The store checks the original record revision and saves provider provenance and confirmation. PDF metadata, user edits and provider results retain distinct origins. [INSPIRE REST API](https://github.com/inspirehep/rest-api-doc) · [Crossref content negotiation](https://www.crossref.org/documentation/retrieve-metadata/content-negotiation/)


## Corrective release 0.4.1

Opening-page analysis uses PDFKit line selections, font runs, bounding boxes and reading order. It regroups split baselines, distinguishes reduced scientific scripts by their glyph positions and suppresses identifiers, program filenames, placeholders, bylines and institutional or degree headings. Up to six opening pages supply ranked candidates. Missing or unreliable text can trigger local Apple Vision recognition on up to three bounded 1,600-pixel renders. The review preview retains its three-page text limit. Candidate text, page and provenance are optional metadata. A missing title retains the original filename in the interface with a verification label. Classification separates structured publication evidence from the stored PDF version.

The database stays at schema v4. New provenance is encoded alongside v0.4-compatible origin values. All network access follows an explicit preview of public query values. The provider client checks identifier echoes and search cardinality, normalizes title and ordered-name evidence, and fetches INSPIRE BibTeX by numeric literature record. DOI fallbacks use Crossref, DataCite and DOI negotiation. The arXiv fallback checks an Atom entry before fetching its citation. A bounded one-hour memory cache and per-host request pacing serve individual and batch operations. [INSPIRE REST API](https://github.com/inspirehep/rest-api-doc) · [Crossref negotiation](https://www.crossref.org/documentation/retrieve-metadata/content-negotiation/) · [DataCite negotiation](https://support.datacite.org/docs/datacite-content-resolver) · [arXiv API](https://info.arxiv.org/help/api/user-manual.html)

Repair computes proposals off the main actor. Hash checks protect the source snapshot. Preview cancellation retains completed rows in the open sheet. An explicit apply checks revisions and writes selected fields in one SQLite transaction. Existing record identities, attachments, note paths, organization and reading state stay with each record. Catalog writes validate changed citation keys against other active records under the writer lock. Review reasons depend on the material type and field confirmation. A user can explicitly accept unknown fields.

Managed-copy notes now include stable return links. Vault-relative path checks walk real parent-directory identities and reject symlinks. Opening can recover a moved note by UUID. The native connection test reports the running bundle and catalog, storage ownership, note mappings, default handlers, accessible files, duplicate note identities and missing templates. It reads local state and never creates a test note in a selected production vault. [Obsidian URI](https://obsidian.md/help/uri)

## Corrective release 0.4.2

Schema v4 remains readable by the v0.4 line. The metadata JSON adds optional workflow, public lookup permission and raw provider evidence, plus a source bibliographic title. Legacy type and category remain intact when the primary workflow changes. Optimistic revision checks protect repairs and explicit permission changes.

A remembered pathname carries a catalog identity. Reopen and URI navigation require an existing database. Backup reserves the writer and runs SQLite’s online backup API on a second connection. It verifies integrity and copies the managed files named by the snapshot, including trashed records that still own files. SHA-256 verification precedes publication of the completed directory. Restore reads the backup and opens a new working folder. Indexed files and Obsidian notes remain externally owned.

The title extractor rejects standalone document dates and IDs before grouping lines by typography. Internal header evidence can supply the date, ID and workflow separately. Selected-region recognition renders a bounded copy of one PDFKit page for Vision. All metadata changes use the existing record and revision. Confirming a display title leaves attachment selection and note paths independent.

Interactive discovery uses Crossref bibliographic and ISBN queries, exact identifier services, and DOI negotiation. Book comparisons retain the publisher deposit, original provider BibTeX and secondary INSPIRE record where available. The classic BibTeX parser locates fields when adding a verified edition and normalizing a month macro. Provider selection and local citation generation have distinct provenance.

The per-catalog Obsidian configuration stores an existing vault, a Finder PDF root, a relative destination and a template. Managed imports can link to a Finder original after filename and hash agree. Note creation uses a UUID inventory and exclusive file creation. The explicit rescan of paired folders counts matching bytes without changing storage ownership. A present UUID resolves a moved note while preserving its content.

A bundled WebKit page renders Markdown with markdown-it 14.1.1 and math with KaTeX 0.16.22. Swift passes source as a JavaScript argument. The renderer disables HTML and remote images, uses untrusted TeX mode, and preserves unsupported source visibly. A content security policy restricts resource loading to packaged scripts, styling and fonts. The source remains in SQLite and supplies templates directly.

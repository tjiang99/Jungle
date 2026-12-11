# Jungle (Research Library) architecture

Jungle (formerly ResearchLibrary) is a native macOS app built with SwiftUI, AppKit, PDFKit, Vision, CryptoKit and the system SQLite library. The main-actor `Workspace` owns the current selection, editors and cancellable UI tasks. `LibraryStore` serializes catalog mutations in an actor. A per-record revision protects updates against a stale editor, batch or provider response.

The sidebar selects a catalog, collection, Finder or maintenance scope. Contextual filters operate on the records inside that scope. Material type changes are stored with manual provenance and preserve optional citations.

## Directory synchronization and PDF movement

One FSEvents stream watches enabled physical roots. The main actor coalesces paths for 1.7 seconds. The catalog actor scans the changed paths and covered subtrees transactionally. Automatic indexing requires two stable observations, a PDF end marker and matching file stamps around SHA-256 and extraction. Startup, event loss, periodic reconciliation and manual Sync Now repair missed events. An unavailable directory retains its records. Purging an indexed file records its identity and digest so a later rename stays excluded.

The existing schema-v4 settings table stores per-root synchronization controls and versioned move intents. Before filesystem changes, a move records both relative paths, the verified source identity and digest, and the destination directory identity. Same-volume publication uses an exclusive rename or a managed-file hard link. Across volumes a private staging file is copied and verified before exclusive publication and source cleanup. Reserved paths are excluded from indexing until the catalog location commits. Replay revalidates identities. Conflicts appear in Library health. Notes stay at their UUID-linked locations. Coordinated Markdown edits update the managed block and an exact generated link, and flag remaining custom stale links.

Internal drags carry the current catalog, workspace-session token and stable IDs. Physical moves, collection membership and existing manual classification actions have separate destinations.

Folder removal stores relative paths per root in the versioned schema-v4 catalog setting `sync.removedFolders.v1.<root ID>`. The empty path detaches the root. Scans prune excluded subtrees, and detached records retain their file identity, cached text and saved note links. Registering the same folder clears its exclusion.

A folder added through the picker or a drop becomes a watched source in the same operation. The versioned file source ID `file.v1.<UUID>` identifies an individual PDF in the schema-v4 source table. Its bookmark and verified file identity follow same-volume moves. FSEvents observes its containing directory but dispatches only selected file paths. A selected file inside a folder keeps a per-document `pickedFile.v1` bookmark. Adding an enclosing folder adopts matching indexed records by location, identity and digest. More specifically selected directory sources own their subtree during reconciliation.

Virtual collection removal updates only the collections array in stored metadata. Individual-file branch removal detaches all corresponding file sources in one writer transaction. The original managed attachment remains available for a legacy record connected to a verified Finder original.

## Storage and identity

| Owner | Location and identity |
| --- | --- |
| Application | `Jungle.app` contains the universal `arm64 + x86_64` executable, book-grove icon, About credits (`Credits.rtf`), default note templates and offline math renderer (`Render.bundle`). Source and build products can be moved independently of research data. |
| Production catalog | To preserve 100% compatibility with existing ResearchLibrary catalogs and backups, the standard working folder remains `~/Library/Application Support/ResearchLibrary/Library/`. The user can explicitly choose another folder. `library.sqlite` stores a stable catalog UUID and record UUIDs (`application_id = 0x524C4942`, schema v4). Managed files use `PDFs/<sha256>.pdf`. |
| Indexed PDF | A registered Finder root stores a bookmark and filesystem identity. Each location records a root ID, relative path, hash, file identity, change stamp and availability. |
| Search cache | `FullTextIndex` uses local Application Support storage under `Search/`. Its key includes the catalog UUID and canonical folder path, so a restored catalog has its own cache. |
| Obsidian note | Markdown lives in the selected vault. The association uses a relative path, vault information and a document UUID. Note content and templates in the vault belong to the researcher. |
| Backups | `RecoverySnapshots/` contains verified snapshots. Restore copies are published under `Libraries/`. Migration backups are stored separately inside the selected catalog's `Backups/` directory. |

Production retains bundle and preference domain `org.researchlibrary.ResearchLibrary`, emits `researchlibrary://open?id=…&catalog=…` for full compatibility with existing Obsidian notes, and also registers `jungle://` as a supported alias scheme (`researchlibrary-qa://` and `jungle-qa://` in Debug). Pre-release builds (`CFBundleShortVersionString` containing `-`) isolate preferences into `org.researchlibrary.ResearchLibrary.experimental`. Acceptance runners explicitly choose separate preference suites, storage and synthetic inputs. A remembered temporary or acceptance folder requires explicit selection on startup. A production record link can reopen a known permanent catalog by its UUID. Reopen checks the existing database and expected catalog UUID. The active path (abbreviated with `~`) and recovery guidance are visible in the window.

## Catalog transactions and schema

Schema v4 retains separate identities for the catalog, registered Finder roots and documents. The application ID is `0x524C4942`. Version 2 added DOI and arXiv lookup indexes. Version 3 added soft deletion and a pending managed-file removal journal. Version 4 added indexed locations, scan issues, ignored copies, roots and catalog settings. Opening an older schema requests consent for backup and upgrade. The migration checks catalog identity under a SQLite writer reservation and sets the version in the migration transaction. Unsupported schemas fail closed.

A material contains ordered authors, metadata fields and their origins, pending confirmations, reading state, tags, collections and optional links. Availability, bibliographic identity and physical ownership are independent. The SQLite update preserves unknown top-level JSON members while replacing the keys handled by this version. Unrecognized provenance strings round-trip with the field until that field is edited. Legacy values, including archived summaries, remain in metadata. Multiple physical records can describe one work. **Related Versions…** explains exact bytes, normalized DOI/arXiv, ISBN, numbered internal notes or a weaker author/title match for editions.

Managed import creates a locked staging file from a read-only source, hashes the bytes, rechecks duplicates in a transaction and publishes the attachment by a same-volume hard link. Startup recovers abandoned staging names and retries committed pending removals. Soft deletion hides a record. Explicit purge rechecks that a managed path is unreferenced and matches its expected hash before unlinking it. Indexed Finder originals and Markdown notes are outside the purge path.

The scanner compares filesystem identity and content for moves and changes. An unambiguous same-volume move can cross registered roots and retain its UUID. Simultaneously existing identical copies in different directories can keep distinct records. An unavailable directory or failed enumeration leaves the registered records recoverable. Ambiguous changes appear in Library Health. Startup reconciles existing note associations. Explicit registered-root configuration, importing and rescanning can create missing notes under the saved automatic mapping.

Backups take a consistent SQLite online snapshot, run `integrity_check`, copy and hash declared managed PDFs, then publish the complete folder. Restore and permanent promotion use a fresh destination. Original Finder PDFs and external vault files require separate backups. An all-soft-deleted collection can be distinguished from an empty database and recovered through Recently Deleted.

## Scientific identification and display

Slides have a dedicated category. A saved Slides type overrides the legacy Other category for display. Unclassified managed PDFs with a whole Slides collection component can use the same in-memory cover projection as indexed PDFs. A pending placeholder from older imports does not override the folder rule.

Local review decisions live in app preferences keyed by catalog and record UUID. Approval stores a SHA-256 digest of the PDF identity, bibliographic fields, ordered authors and provider evidence. The store checks this digest on load. Reading progress, tags, collections and note paths are independent. Changing a decision leaves schema v4 and the saved record untouched. The interface distinguishes approval from a verified match. Automatic matching skips approved rows, while export continues to use the original citation assessment.

The Slides workflow derives from a material type using the existing schema-v4 fields. Finder path matching uses whole folder names. Staged imports carry the original folder decision. First-page PDF geometry and local OCR supply the title and ordered speaker candidates. For previously indexed records, the store caches extracted covers by content digest in memory and overlays eligible fields when reading. Unrelated edits restore the original stored fields before saving. Explicit material types and confirmed user text take precedence.

CDS record links are optional metadata in the schema-v4 JSON record. The repository filter also reads existing Original URL values and confirmed BibTeX `url` fields. The cover classifier recognizes a unique LHCb-PUB number after checking internal and restricted headers. The citation generator uses `@techreport`, the institution and the standard `number` field for public notes. Automatic matching sends journal candidates for these notes to review.

`PDFExtraction`, `FrontPageMetadata`, `TitleEvidence`, `ScientificText` and `DocumentIdentity` combine PDF attributes, opening-page geometry, text, script positions and on-device OCR. The extractor ranks candidate title blocks, retains short mathematical continuation lines, recognizes journal banners and checks internal markers before bibliographies. Public PAPER and CONF headers supply distinct evidence from internal ANA, INT and placeholder headers. A restricted-looking cover can block disclosure even when the record has a previously saved public identifier.

A new reference import starts its PDF-derived abstract as a review candidate. Explicit confirmation protects it from provider replacement. The local repair workflow keeps candidate evidence with the saved record and distinguishes a reviewed title from an extraction candidate. The selected-text and title-region editors let a researcher compare printed text, Vision results and editable TeX. PUA font corruption and low-quality scans can still require manual correction. Optional English byline checks use Apple's local Natural Language framework after a user action.

The catalog keeps scientific source representations for editing and citation. `ScientificTitle` renders inline runs using native text segments and script offsets, with a linearized accessibility label. The title source and detected syntax issues are available in the editor. `MarkdownPreview` hosts bundled markdown-it, KaTeX, fonts and local JavaScript in a WKWebView. Its content security policy restricts external resources. Abstract preview and the title renderer have different supported notation. Historical personal summaries appear in a collapsed, read-only metadata section when present.

## Citation and retrieval

`PublicIdentifier` and the physical-cover check guard lookup eligibility. Explicit authorization unlocks the eligible query routes in `PublicCatalog`, `ReferenceDiscovery` and `AutoMatchEngine`. `PublicCatalog` enforces `https` on initial requests, restricts redirects via `CatalogRedirects` to explicit bibliographic provider root domains and DOI resolver hosts, and parses XML/MathML with external entity loading disabled (`[.nodeLoadExternalEntitiesNever]`). Exact identifiers and corroborated title/creator evidence can establish a match. Multiple plausible works, incompatible identifiers, or edition conflicts require review. Connection errors and missing permission have distinct statuses. The catalog retains provenance, provider BibTeX, and decisions about normalized entries and keys.

The deterministic BibTeX parser validates the entry type, key and fields. It compares available confirmed identifiers with the exported entry and retains original provider data when applying supported normalizations. When saved identity, citation data or provider evidence disagree, the review and export paths surface that discrepancy. Batch exports can skip unresolved rows and report duplicate keys disambiguated in the exported file. Explicit exports write a user-selected file.

Full-text search uses a separate SQLite FTS5 index. Each document's catalog text has a metadata digest, and its PDF pages have a file stamp. Background incremental updates publish per-document transactions. A separate reader searches committed rows. Page zero denotes a metadata hit. Other hits identify the page to display. Unicode, particle names and TeX contribute searchable terms. OCR for a scanned page is explicit. Reader position is saved locally.

## Obsidian and links

A global connection stores the selected vault, Finder PDF root, relative destination and template. A registered directory can also map to a mirrored vault subtree. The setup draft draws from saved settings or a selected root and its mapping. Default templates include the abstract and links. User-authored custom templates retain their existing substitutions. Mirrored templates are installed with exclusive creation.

Note creation uses a bounded Unicode filename and an exclusive write. `library_id` identifies the linked record. Existing ID matches allow rediscovery of a renamed note. Multiple owners require a decision. Mirrored-note property updates are confined to marked front matter and preserve the body. An explicit link to an existing note adds the record identity and return URI. Obsidian receives a percent-encoded absolute note path. On return, ResearchLibrary validates the document UUID and optional catalog UUID before routing the request.

## Verification

Native unit and integration suites exercise preparation, migration, hash validation, local identification, provider matching, redirect/HTTPS hardening, URL scheme compatibility, export, search, backup and recovery. Public live, recorded and synthetic paths are tested separately. Desktop workflows inspect rendered controls, branding and reopen disposable libraries. Private review and acceptance exports use owner-only (`0600`) file permissions. The release report records external bibliography compilation, timings, architecture coverage and remaining limitations. [v1.0.1 audit & release report](V1.0.1-AUDIT-AND-RELEASE-REPORT.md) · [v1.0 verification](V1.0-FINAL-REPORT.md) · [Requirements](REQUIREMENTS.md)

# Architecture

SwiftUI owns the catalog, inspector and review state. AppKit supplies the file panels. PDFKit, CryptoKit and the system SQLite library support offline extraction, hashing and persistence. The app has no third-party runtime dependencies.

## Schema v2

The application ID is 0x524C4942. A BEGIN IMMEDIATE transaction checks the file identity and user_version before opening the catalog. A v1 database receives two nullable lookup columns, doi_key and arxiv_key, and their non-unique indexes. The migration decodes each old metadata document to populate the indexes and sets user_version to 2 last. A failure rolls back the entire migration. Existing JSON, record IDs, revisions, timestamps, review flags and PDF paths are preserved. Unknown or newer schemas produce an error.

The existing JSON representation supports category, note ID, revision, document date, abstract/overview, editable summary, vault ID and relative note path. Fields can be absent. Legacy records derive their category from their existing subtype or bibliographic evidence. An explicit category overrides inference. New records can carry a set of pending field names. An absent set in an old reviewed record means its prior review stands. Origins and confirmation are independent. Changes to reading status or note links preserve outstanding reviews.

## Files and interruption recovery

A store actor performs SQLite and file work outside the main actor. A draft opens a unique, mode-0600 staging file with an exclusive advisory lock. It streams and hashes a source snapshot in 1 MiB chunks. PDFKit inspects that copy. Within a SQLite writer transaction, the store rechecks the hash and publishes a same-volume hard link to the staged inode. The staging name and lock survive through commit. A failed transaction removes its new link. Successful commits leave a relative PDFs/<hash>.pdf reference.

On opening the library, a writer transaction tries nonblocking locks on app-named staging files. Live reviews remain untouched. For an abandoned multiply linked file, recovery checks its hash, inode, device and database reference before removing an uncommitted managed link. It removes the abandoned staging name after reconciliation. A pre-existing published file can be adopted only if its hash matches. This design requires a local filesystem with working hard links, advisory locks and SQLite locking. Quit v0.1 before upgrading a library.

## Import and extraction

Single-file import presents review before commit. Multi-selection, folder selection and drops share the discovery and batch model. Discovery walks directories off the main actor and deduplicates overlapping input paths. The preview shows local paths. Processing retains one active PDF draft at a time. Committed batch records start in Needs review. Cancellation stops new work and preserves committed rows. A synchronous PDFKit operation must return before its cancellation check can run.

PDFExtraction handles embedded attributes, up to three opening pages and first-page identifiers. FrontPageMetadata evaluates document headings, prominent line typography, labelled dates, note headers and bounded abstract/summary/overview sections. Bibliography boundaries restrict extraction. Unlabelled arbitrary URLs and file timestamps are insufficient evidence for a document website or publication year. Opening text stays in memory except for separately identified excerpt fields. PDFView opens its own managed document.

The unique byte hash is independent of non-unique bibliographic matches. DOI comparison normalizes common resolver forms and case. arXiv comparison also drops version suffixes. Both operate locally. The application never merges records automatically.

## Integrations and diagnostics

BibTeX retains supplied entries as text. The parser accepts a single ordinary entry, nested brace groups, quoted values, concatenation and bare tokens. Export checks key agreement, syntax and collisions before creating output. Generated entries omit unconfirmed fields. A miscellaneous entry can represent incomplete metadata.

Vault selection is per library on this Mac. Preferences map vault identifiers to chosen directories. The record stores its vault identifier and relative Markdown path. Note creation expands a template once and uses exclusive creation. Opening emits a percent-encoded absolute-path URI so same-named vaults can be distinguished. If linking fails after explicit file creation, the app preserves the new note and offers linking as the recovery path. [Obsidian URI reference](https://help.obsidian.md/Extending+Obsidian/Obsidian+URI)

Diagnostics serialize counts and processing time. Per-file paths, errors, titles and extracted prose belong to the local session UI and are excluded from the JSON report. Field counts use successes in the batch as their denominator. Last Import Results remains available during the same library session. Save Report creates a durable copy at the chosen location.

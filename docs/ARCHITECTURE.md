# Architecture

A native macOS Xcode project builds an application bundle and two XCTest bundles. SwiftUI owns window, navigation, review and editor state. AppKit supplies native file panels. PDFKit supplies document attributes, opening text and a PDFView reader. CryptoKit computes SHA-256. SQLite ships with macOS.

## Storage boundary

A library is a user-selected local directory containing library.sqlite, PDFs/, Exports/ and Backups/. The application remembers the selected directory in user defaults. Development and automation use disposable libraries outside the checkout. Source PDFs and the Obsidian vault are outside the write path.

## Schema and migrations

Version 1 uses SQLite application_id to identify this file format and user_version for migrations. One row per UUID carries import and modification timestamps, reading status, verification, revision, nullable relative PDF path, a unique nullable SHA-256 and a JSON metadata document. Ordered author arrays and unmodified BibTeX text retain bibliographic detail. The document also carries collection and tag lists and field-level source information. Absent fields decode as empty values in the editor. A future migration can project frequently queried fields into indexed columns without changing record IDs.

Schema creation occurs inside a transaction. Reject unknown application IDs and unsupported versions. Add new schema steps in ascending order, within a transaction, with upgrade fixtures. Edits use revision checks. One store actor serializes work within the process and SQLite coordinates writers across connections.

## Import lifecycle

Stage a private copy inside the selected library, hash its bytes in chunks, then extract candidates from the staged snapshot. Display review before inserting a row. Cancellation discards the snapshot. A writer transaction rechecks the hash and publishes a content-addressed PDF before inserting the reference. Existing content at that path can be reused only after a hash check. A process interruption can leave an unreferenced file. Reimport can adopt an intact published file.

Review shows text from up to three opening pages, capped at 24,000 characters per page. Candidate identifiers come from labelled lines in the first 32 nonempty lines of the first page, ending earlier at a recognized abstract, introduction or bibliography boundary. Multiple different candidates of the same type are left unresolved. Embedded author strings split on semicolons or line breaks to preserve names containing commas. The opening pages remain transient review evidence. A human reviews both embedded attributes and heuristic candidates.

## Extension boundaries

The metadata extractor and local store are independent of SwiftUI. Future bibliographic providers can produce candidates for the same review step. Summary text and note-link fields are reserved. No network client is part of the application.

## Metadata representation

The metadata document maps bibliographic field names to strings. Records support title, collaboration, year, material type, journal, volume, issue, pages or article number, DOI, arXiv, INSPIRE, original URL, citation key, BibTeX, abstract, summary, vault identifier and note path. Separate arrays store authors, tags and collections. Origins record PDF attributes, first-page suggestions or user entry. Saving a review marks the record reviewed and records manual provenance for changed values. A stored review documents a human decision and carries no claim of verification by a publisher.

The UI loads catalog records into memory for case- and diacritic-insensitive search across titles, names, publication fields, identifiers, tags and collections. It sorts by import date, title or publication year. PDF parsing and file operations use the store actor off the UI actor. The reader opens a separate PDFDocument from the managed file on demand.

SQLite's application ID is 0x524C4942 and the supported user version is 1. A unique index enforces exact-file identity while allowing any number of references with null hashes. [SQLite file format identifiers](https://www.sqlite.org/pragma.html#pragma_application_id)

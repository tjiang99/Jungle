# ResearchLibrary development

Double-check results against executable tests. Distinguish observed behavior from assumptions.

Use the native SwiftUI, PDFKit, SQLite and CryptoKit stack. Keep data and source independent. Run development and tests in a disposable library, using only synthetic or public fixtures. Never inspect a personal vault or research library to obtain test data. Import from read-only originals. Preserve unknown metadata and ordered author names. Keep extracted candidates distinct from user-confirmed values.

Keep changes incremental. Version database changes, test upgrades before shipping them, and update the requirements, architecture, roadmap and verification notes with behavior changes. Keep Git local. See README.md for build and test commands.

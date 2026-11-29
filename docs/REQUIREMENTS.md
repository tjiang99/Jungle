# Requirements

ResearchLibrary is a standalone local macOS catalog for academic papers, LHCb technical materials and references. The user owns three independent locations for source code, managed library data and Obsidian notes.

## Milestone 0.1

- Choose or reopen a local library. Copy individual PDFs to managed storage. Retain the original bytes and location. Persist portable, relative managed paths.
- Read embedded attributes and opening-page text locally. Present proposed values, their source and text evidence for human review. Leave unknown fields empty. Exclude bibliography identifiers. Support scanned documents through manual entry and report unreadable files.
- Detect exact content duplicates by SHA-256, including at commit time. Allow incomplete records and references without an attachment.
- Preserve stable identity, author order, collaboration, material type, publication details, identifiers, original URL, citation key and verbatim BibTeX. Reserve storage for summaries and vault-relative note links. Track reading status, collections, tags, dates, field provenance and review status.
- Provide native sidebar navigation, a searchable and sortable material list, PDF preview and metadata editing. Persist edits across relaunch.
- Build and launch on macOS. Exercise the real import interface with a synthetic PDF and test storage, extraction, duplicate handling, search and reading-state changes.

## Later releases

Batch and folder import, DOI/arXiv duplicate suggestions, optional INSPIRE-HEP and Crossref retrieval, BibTeX validation and export, and opt-in Obsidian integration build on the local catalog. Preserve LaTeX syntax, citation keys, collaboration names and author order. The database owns bibliographic metadata and the vault owns note content. Future note creation must never overwrite existing notes automatically.

Any future summary provider requires a user request and document-specific authorization for external processing. Online metadata requests may contain public identifiers or explicitly approved search terms only. All core features must function offline.

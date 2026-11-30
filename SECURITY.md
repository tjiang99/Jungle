# Security & Privacy Policy

## Privacy Model

Jungle is designed for researchers working with both public literature and confidential or unpublished analysis notes:

- **Offline by default:** PDF viewing, metadata editing, full-text FTS5 indexing, Apple Vision OCR, Markdown/KaTeX abstract rendering, and backup/restore operate entirely on-device.
- **No PDF uploads:** Physical PDF bytes and local notes are never uploaded to bibliographic providers or external AI services.
- **Explicit public-lookup authorization:** External HTTPS queries to public bibliography providers (INSPIRE-HEP, Crossref, DataCite, arXiv, Open Library, DOI resolution) occur only for Reference materials that the user has explicitly authorized. Internal analysis notes (`LHCb-ANA-*`, `LHCb-INT-*`, `CERN-*`, draft placeholders, or records in the **Analysis notes** workflow) are blocked locally from external lookup.
- **Transport & parser hardening:**
  - Ephemeral `URLSession` (`httpCookieStorage = nil`, `urlCredentialStorage = nil`), strict HTTPS enforcement, allowlisted provider redirect validation (`CatalogRedirects`), and response size caps (12 MiB).
  - All XML/MathML parsing (`XMLDocument`) explicitly disables external entity resolution (`[.nodeLoadExternalEntitiesNever]`).
  - Offline Markdown/KaTeX preview runs in a non-persistent `WKWebView` with strict local Content Security Policy (`default-src 'none'; script-src 'self'; img-src 'none'; connect-src 'none'; frame-src 'none'`), `html: false`, `trust: false`, disabled links/images, and a navigation delegate blocking all external navigations.
  - Filesystem operations check real directory identities, reject symbolic links when opening databases (`SQLITE_OPEN_NOFOLLOW`), staging PDFs (`O_NOFOLLOW`), or validating Obsidian vault note paths.
  - Private diagnostic and acceptance report exports are written with owner-only (`0600`) file permissions.

## Code Signing & Distribution Limitations

Local releases are built with hardened runtime ad-hoc signing (`Sign to Run Locally`) and an unsigned `.pkg` installer unless built with Apple Developer ID signing certificates (`DEVELOPER_ID_APP` / `DEVELOPER_ID_INSTALLER`) and notarization credentials. Verify `SHA256SUMS` before installing any distributed release archive.

## Reporting a Vulnerability

If you discover a security or privacy defect (for example: unintended external disclosure of private records, unsafe URL/redirect handling, parser/WebView injection, or filesystem traversal):

1. Do **not** include confidential PDFs, private vault notes, or personal credentials in bug reports.
2. Reproduce the issue using synthetic or public inputs.
3. Report it privately through the repository's confidential issue tracker on GitLab once published, or directly to the maintainer.

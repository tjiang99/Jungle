# Roadmap

| Release | Scope |
| --- | --- |
| 0.1 | Local catalog, single-PDF review, native reader, basic metadata and exact duplicate checks. |
| 0.2 | Category-specific records, v1 migration, batch import and recovery, local extraction and diagnostics, initial BibTeX and Obsidian workflows, application icon and local release package. |
| 0.3 | Adaptive review, managed deletion and recovery, nested directory collections, richer types and local extraction, opt-in public metadata, tested backups and release icon. |
| 0.4 | Indexed Finder directories, explicit copy destinations, stable identities, conflict review, mirrored note templates and Library Health. Production pilot awaits manifest approval. |
| 0.4.1 | Correct title extraction, public BibTeX, existing-record repair and plugin-independent note navigation. Manual pilot acceptance and production migration approval remain separate. |
| Later | Additional layout and extraction coverage from public examples, compatibility testing on additional macOS releases, and refinement informed by local pilot results. |

## v0.4.2

Delivered the two primary workflows, guarded reopening, verified backup and restore, title-region correction, public edition comparison, real-vault setup, local Markdown/math preview and per-record library review. The verification report records the limits of historical recovery. Further classification and citation decisions for unconfirmed pilot materials remain with the researcher.

## v0.4.3-gemini (experimental branch)

Independently audited and redesigned the citation subsystem on isolated branch `gemini/citation-redesign`: multi-provider discovery (INSPIRE-HEP, Crossref, DataCite, arXiv, Open Library), evidence-based candidate matching, five-level BibTeX validation and provider normalization, resilient library/collection export across all reference workflows, unified single-record and batch **Find Reference(s) Online** UI, and expanded benchmark and desktop UI test coverage.

## v0.4.4-gemini (experimental branch)

Completed the automatic bibliographic matching workflow and catalog-integrity hardening on `gemini/citation-redesign`: evidence-based automatic acceptance (`AutoMatchEngine`) on import and batch operations, simplified six-state citation UI with side-by-side Local PDF Evidence vs. Proposed Online Candidates review, opt-in per-record batch authorization (**Authorize & Auto-Match**), private per-record acceptance report export, Release-safe test and experimental preference isolation, bulk-trash confirmation, all-trashed recovery guidance, and full regression verification (`78` unit/live tests + `15/15` desktop UI tests). Pending final researcher acceptance before any merge to `main`.

## Integration milestones

0.4.5 covers local document identification, privacy and citation decisions. 0.5 covers on-device retrieval and reading. 0.6 covers bibliography export, document versions and directory reconciliation. 1.0 requires end-to-end acceptance, integrity and performance checks, and a packaged candidate. Abstracts and personal summaries retain their editable Markdown source. See [release checklist](RELEASE-CHECKLIST.md).

## Release candidate

The first release candidate completes local identification, page-level search, the reader, version comparison, citation verification and permanent-library promotion. Production adoption awaits the researcher's review of the private pilot and approval to migrate. Compatibility testing on additional macOS versions, Intel hardware and broader real-world libraries remains open. See [release acceptance](V1.0-REPORT.md).

## v1.0-rc2 (final scientific-text refinement)

Completed on isolated branch `gemini/final-release-refinement` from `v1.0-rc` (`855e320`): fixed journal-banner title misclassification and PDFKit glyph-index script corruption, added structured MathML/JATS/HTML-to-TeX provider normalization and structured LaTeX abstract selection, unified lightweight native `ScientificTitle` math rendering across all UI surfaces, extended offline KaTeX abstract rendering to bare `\begin{equation*}`/`\begin{align*}` blocks, upgraded **Use as Title** and **Edit Metadata** with live previews, invalid-TeX validation, and PDF-vs-OCR region comparison, removed **My summary** from the normal UI with zero data loss, added particle-name/Unicode/TeX search and clean Obsidian Unicode filenames, verified `101` native unit/integration tests + `18` desktop UI tests + `42`-case public citation benchmark + disposable private pilot integrity + universal `v1.0-rc2` packaged smoke checks. Awaiting final manual acceptance before local merge to `main` and production `v1.0` cutover. See [v1.0-rc2 report](V1.0-RC2-REPORT.md).

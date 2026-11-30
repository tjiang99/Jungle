# Release checklist and engineering decisions

The integration branch starts at Gemini commit `13ee044`. Stable main remains at `a9af8c2`. The integration checkout has a dedicated application bundle identifier, UserDefaults domain, Application Support directory and return-link scheme. Release builds use `researchlibrary-rc` and desktop test builds use `researchlibrary-qa`. Legacy record URLs can still be decoded when explicitly handed to the candidate.

- [x] Verify both branches, create the isolated checkout, locate the original public benchmark corpus.
- [x] Read-only integrity check on the original recovery snapshot, with 18 active UUIDs and 18 matching managed PDF hashes.
- [x] 0.4.5. Reproduce classification, title, citation-review and privacy failures. Ship selective batch repair, local diagnostic reporting and benchmark the real matching pipeline and optional on-device verification.
- [x] 0.5. Index page and metadata text, incremental updates, navigation and reading controls. Verify search hits, restoration, large files and rendered layouts.
- [ ] 0.6. Verify work/version relationships, resilient citation export, Finder moves, failures, note identity, and permanent library selection and recovery.
- [ ] 1.0. Run public, synthetic, private disposable and desktop acceptance, record performance and limitations, build and launch a separate universal RC and document manual migration.
- [ ] Production migration and adoption of the stable link handler require the owner's explicit acceptance.

The 18-record diagnostic runs locally against a verified disposable copy. Only aggregate metrics may enter the repository. No automatically generated research summaries are planned.

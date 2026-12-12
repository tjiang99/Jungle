# Historical release-candidate checklist and engineering decisions

This checklist records the candidate at `855e320`. Commit IDs in this historical checklist refer to the original SHA-1 repository. See the [verification notes](acceptance/) for later releases.

The integration branch started at Gemini commit `13ee044`. At that point main was at `a9af8c2`. The candidate checkout had a dedicated application bundle identifier, UserDefaults domain, Application Support directory and return-link scheme. Candidate Release builds used `researchlibrary-rc` and desktop test builds use `researchlibrary-qa`. Legacy record URLs can still be decoded when explicitly handed to the candidate.

- [x] Verify both branches, create the isolated checkout, locate the original public benchmark corpus.
- [x] Read-only integrity check on the original recovery snapshot, with 18 active UUIDs and 18 matching managed PDF hashes.
- [x] 0.4.5. Reproduce classification, title, citation-review and privacy failures. Ship selective batch repair, local diagnostic reporting and benchmark the real matching pipeline and optional on-device verification.
- [x] 0.5. Index page and metadata text, incremental updates, navigation and reading controls. Verify search hits, restoration, large files and rendered layouts.
- [x] 0.6. Verify work/version relationships, resilient citation export, Finder moves, failures, note identity, and permanent library selection and recovery.
- [x] 1.0. Run public, synthetic, private disposable and desktop acceptance, record performance and limitations, build and launch a separate universal RC and document manual migration.
- [ ] Production migration and adoption of the stable link handler require the owner's explicit acceptance.

The 18-record diagnostic runs locally against a verified disposable copy. Only aggregate metrics may enter the repository. No automatically generated research summaries are planned.

## Decisions during release acceptance

- Replayed the unmodified Gemini benchmark before changing citation behavior. The 36 selected works matched, but typesetting exposed a missing thesis school and a journal-less article entry for a preprint.
- Added independent comparison between confirmed identifiers and exported identifiers. A public deposit labelled its main publication and addendum separately. The candidate can correct this precisely and retain the original provider text. Other unresolved conflicts go to review.
- Measured Apple Natural Language with a fixed byline corpus. The tradeoff in recall and false positives supports an optional, read-only cover check. The Foundation Models runtime reported that this device was ineligible.
- Used a disposable copy for each pilot run and a dedicated URL scheme for candidate acceptance. Only aggregate counts enter the repository.
- Corrected three desktop acceptance assumptions exposed by complete runs. The batch test explicitly selects Needs review, the public/private controls test selects each record, and the versions/citation test selects its action in the window’s context menu. Assertions for all three user workflows remain in the suite.
- Investigated large-window latency with a process sample and improved the default view and the accessibility timing probe. Selected-region OCR runs outside the main actor. The intermittent priority warning remains documented in the release report.

Launch Services selected Xcode’s intermediate release bundle for the candidate scheme at first. The final desktop check used the registered, versioned RC package and a fresh synthetic Obsidian profile. The original production scheme retained its prior handler.

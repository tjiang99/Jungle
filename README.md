# ResearchLibrary

ResearchLibrary is a native macOS app for reading research PDFs, checking scientific citations and linking papers to your notes in Obsidian. Finder holds your research files. ResearchLibrary keeps a local catalog of their identities, metadata and reading progress. You can read PDFs and search the catalog offline, then write your own notes in Obsidian. Public bibliographic matching is optional.

## Install v1.0

1. Open the `build/ResearchLibrary-1.0/` release folder. It contains **ResearchLibrary.app**, **ResearchLibrary-1.0-macOS.zip**, **SHA256SUMS** and release notes. To verify the ZIP, run `shasum -a 256 -c SHA256SUMS` from that folder, then extract it once. Keep the final app in a dedicated local folder alongside any older installation.
2. Launch **ResearchLibrary.app** on macOS 14 or later. This universal build is locally ad-hoc signed. Developer ID signing and Apple notarization are outside this release.
3. For a fresh catalog, choose **Open or Create Permanent Library**. The production default is `~/Library/Application Support/ResearchLibrary/Library/`. Check **Active library** in the sidebar. For an existing installation, follow the backup and restore procedure before adopting v1.0. macOS may select the last launched copy for return links, so check the handler during cutover. [Safe migration and rollback](docs/USER-GUIDE.md#move-an-existing-library-to-v10)

## Start using the library

- **Register your PDFs.** Choose **File → Register Research Directory…** and select a Finder folder. ResearchLibrary indexes its PDFs in place. Subsequent scans reconcile changes. Select **Library Health…** to review missing files or ambiguous versions.
- **Read and search.** Select a record for its PDF, abstract and metadata. **⇧⌘F** searches the library text and opens the page you choose. Analysis notes can keep an internal identifier and a linked note. For public references, **Authorize & Auto-Match** can retrieve verified metadata and BibTeX.
- **Connect your notes.** Choose **File → Connect Obsidian…**, select your vault, PDF root and note destination, then save the connection. In the inspector use **Note → Create Note** or **Link Existing Note…**. The Markdown return link identifies the record by UUID.
- **Back up.** Use **File → Back Up or Restore Library… → Back Up Now**. Back up your indexed Finder originals and Obsidian vault separately. [Everyday user guide](docs/USER-GUIDE.md)

## Build and test

Open `ResearchLibrary.xcodeproj` in Xcode. From the repository root, the default development build and tests use the separate Debug app identity.

~~~sh
xcodebuild build -scheme ResearchLibrary -configuration Debug -destination 'platform=macOS' -derivedDataPath .build
xcodebuild test -scheme ResearchLibrary -destination 'platform=macOS' -derivedDataPath .build -parallel-testing-enabled NO
~~~

To reproduce the release package from a committed revision, run `scripts/package-release.zsh` in a checkout with a fresh output destination. The script records the source commit in the app, checks both slices and resources, signs the bundle, and verifies the archive after extraction.

Desktop tests need a logged-in Mac with automation access. The ordinary suite uses disposable synthetic libraries. The live-provider and public-PDF checks have separate opt-ins. The final report records the executed release gates and hardware limits. [Final verification](docs/V1.0-FINAL-REPORT.md) · [Release history](docs/RELEASE-NOTES.md) · [Architecture](docs/ARCHITECTURE.md) · [Requirements](docs/REQUIREMENTS.md) · [Roadmap](docs/ROADMAP.md)

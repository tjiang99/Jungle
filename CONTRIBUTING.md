# Contributing to Jungle (Research Library)

Thank you for your interest in contributing to **Jungle**.

## Principles

- **Native macOS stack:** SwiftUI, AppKit, PDFKit, Vision, CryptoKit, NaturalLanguage, WebKit (offline local bundle), and the system SQLite3 library. Avoid third-party runtime dependencies unless clearly justified and offline-compatible.
- **Data independence & privacy:** Keep user catalogs, Finder research PDFs, and Obsidian notes independent of source code and build outputs. Never commit personal PDFs, private vaults, SQLite databases, or confidential research titles.
- **Verification first:** Every behavioral change should be backed by executable unit/integration tests and, where UI or macOS integration changes, native desktop UI tests.
- **Backward compatibility:** Version any SQLite schema changes transactionally, preserve unknown metadata keys and ordered author names, and test upgrade and rollback paths before merging.

## Requirements

- macOS 14.0 or later (tested on Apple Silicon with Xcode 16+ / macOS SDK 14+).
- Xcode Command Line Tools (`xcodebuild`, `swiftc`, `pkgbuild`, `productbuild`, `codesign`).
- Optional: `tectonic` (or a TeX/BibTeX installation) for external bibliography compilation checks.

## Local Build & Test

Run all commands from the repository root. Tests use disposable synthetic libraries and an isolated Debug bundle identity (`org.researchlibrary.ResearchLibrary.candidate.qa`).

```sh
# Build Debug app
xcodebuild build -scheme ResearchLibrary -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .build

# Run deterministic unit & integration tests
xcodebuild test -scheme ResearchLibrary -destination 'platform=macOS' \
  -derivedDataPath .build -parallel-testing-enabled NO \
  -only-testing:ResearchLibraryTests

# Run native desktop UI tests (requires a logged-in macOS desktop with Automation/Accessibility permission)
swift scripts/capture-test-windows.swift -only-testing:ResearchLibraryUITests
```

Note that CI/CD builds and native UI tests for Jungle require a macOS runner with Xcode installed.

## Packaging a Release

```sh
zsh scripts/package-release.zsh
```

`scripts/package-release.zsh` builds from a clean `git archive` of `HEAD` and writes `Jungle.app`, `Jungle-<version>-macOS.zip`, `Jungle-<version>-macOS.pkg`, `SHA256SUMS`, and `RELEASE-NOTES.md` under `build/Jungle-<version>/`.

## Pull / Merge Request Checklist

- [ ] Changes use only synthetic or publicly redistributable fixtures.
- [ ] Unit tests (`ResearchLibraryTests`) pass without regressions.
- [ ] Desktop UI tests (`ResearchLibraryUITests`) pass when UI or AppKit workflows change.
- [ ] `docs/ARCHITECTURE.md`, `docs/REQUIREMENTS.md`, `docs/ROADMAP.md`, and `CHANGELOG.md` are updated for user-visible behavior changes.
- [ ] No private paths, credentials, temporary build files, or user databases are tracked in Git.

# ResearchLibrary

A standalone macOS library for papers, technical notes and bibliographic references. ResearchLibrary stores its catalog and managed PDF copies in a folder you choose. Core features run locally.

## Build and launch

The deployment target is macOS 14. The build was verified with Xcode 27.2 on Apple silicon running macOS 27.2.1. Run these commands from the repository root.

```sh
xcodebuild -scheme ResearchLibrary -configuration Release -derivedDataPath .build build
open .build/Build/Products/Release/ResearchLibrary.app
```

You can also open ResearchLibrary.xcodeproj in Xcode and run the ResearchLibrary scheme. The Release .app runs independently of Xcode and Codex and can be copied to Applications.

Choose an empty folder for a new catalog, or select an existing ResearchLibrary folder. For example, you could choose ~/ResearchLibrary. For development, select a disposable directory outside this checkout. The app creates the following structure.

```text
ResearchLibrary/
    library.sqlite
    PDFs/<sha256>.pdf
    Exports/
    Backups/
```

Exports/ and Backups/ are reserved for later releases. To make a manual backup, quit the app and copy the entire library directory. Choose Library Folder in the File menu reopens a library at a new location.

## Workflow

Use Import PDF to choose a document, review the candidates and save the reference. Use New Reference for a record without a PDF. Search the catalog and filter by reading state, collection or tag. Read the managed PDF alongside its metadata. Use Edit Metadata to correct a saved record.

## Tests

```sh
xcodebuild test -scheme ResearchLibrary -destination 'platform=macOS' -derivedDataPath .build -parallel-testing-enabled NO
```

The unit target generates its own PDF fixtures. The UI target uses a bundled fictional paper, a temporary library and isolated preferences. UI tests need a logged-in macOS desktop with permission for Xcode UI testing. To run the core and hosted-view tests by themselves, add `-only-testing:ResearchLibraryTests` to the command.

## Source layout

| Path | Contents |
| --- | --- |
| ResearchLibrary/Core/ | Record types, extraction, hashing, SQLite schema and managed storage |
| ResearchLibrary/UI/ | Window state, catalog, reader and review/editor views |
| ResearchLibrary/ResearchLibraryApp.swift | Application entry point and native menu commands |
| ResearchLibraryTests/ | Storage, extraction, recovery and native view tests |
| ResearchLibraryUITests/ | Interactive import and relaunch test with a two-page PDF fixture |
| ResearchLibrary.xcodeproj/ | App and test targets, build settings and shared scheme |

See the [v0.1 verification report](docs/V0.1-REPORT.md) for test evidence and limitations.

See [requirements](docs/REQUIREMENTS.md), [architecture](docs/ARCHITECTURE.md), and [roadmap](docs/ROADMAP.md).

# Better Finder

> A fast, native file explorer for macOS, inspired by File Pilot: AppKit UI, an optional Metal-rendered list, and a background SQLite indexer.

![Platform](https://img.shields.io/badge/platform-macOS_13%2B-lightgrey?logo=apple)
![Swift](https://img.shields.io/badge/Swift-5.9-orange?logo=swift)
![License](https://img.shields.io/badge/license-MIT-gray)

<!-- TODO: add a hero screenshot or demo GIF here (e.g. docs/screenshots/hero.png). None is committed yet. -->

## What it does

- Browses folders quickly in list, grid or column views, with search, an inspector and Quick Look previews.
- Keeps a background metadata index (SQLite, WAL mode) so local and indexed search stay fast on large disks.
- Measures itself: benchmark and KPI-check tools gate launch, directory-load and search latency.

The project is in development; there is no packaged release in this repository yet.

## Features

Found in the code and docs:

- Directory browsing with list, grid and column view modes, a path bar, sidebar (with Bonjour network browsing), search filters, and an inspector panel.
- Optional Metal-rendered file list (a Settings toggle) and an animation toggle.
- Command palette, Go To, Get Info, batch rename, tags, trash and file-conflict handling, with an operation history and progress panels.
- Background metadata indexer backed by SQLite (WAL mode), in two variants: a C++ indexer (`BetterFinderIndexerCPP`) and a Swift indexer (`BetterFinderIndexer`). `launchd/` holds sample watch and deep-scan agent plists.
- Quick Look, AVKit and network-volume (NetFS) frameworks are linked.
- Benchmark and KPI-check tools (`BetterFinderBench`, `BetterFinderKPICheck`) with a baseline in `Better Finder/benchmarks/baseline.json`.

## Requirements

- macOS 13 or later (`Package.swift`: `.macOS(.v13)`)
- Swift 5.9+ (swift-tools-version 5.9) and a C++17 compiler (Xcode or Command Line Tools)
- SQLite3 (system library)

## Quick start

The Swift package lives in the `Better Finder/` subfolder.

```bash
git clone https://github.com/harshabala/better-finder.git
cd better-finder/"Better Finder"
swift build -c release          # build all products
swift run BetterFinder          # run the app executable
```

Test and verify:

```bash
./scripts/quality_gate.sh                  # hygiene check + build + test-bundle compile + all tests
./scripts/quality_gate.sh --smoke-launch   # also launch the app briefly (see TESTING.md)
./scripts/quality_gate.sh --kpi-check      # also run the benchmark suite against the baseline
swift test                                 # run BetterFinderTests only
```

Packaging helpers: `package_app.sh` / `scripts/package-app.sh`, `create_dmg.sh`, `scripts/notarize.sh` (see `CODE_SIGNING.md`). Other scripts: `scripts/lint.sh`, `scripts/format.sh`, `scripts/install_indexer.sh`, `scripts/repo_hygiene_check.sh`.

## Architecture

```mermaid
flowchart LR
    subgraph App["BetterFinder.app (AppKit)"]
        UI["Windows and panes<br/>MainWindowController, PaneController,<br/>FileListController"]
        Views["List / Grid / Column views<br/>+ optional Metal list renderer"]
        Mgr["Managers<br/>AsyncFileManager, FSEvents monitor,<br/>GlobalSearch, Thumbnails, Tags, Trash"]
        AI["AI services (scaffold,<br/>not wired into the UI)"]
    end
    subgraph Index["Background indexers"]
        Swift["BetterFinderIndexer (Swift)"]
        Cpp["BetterFinderIndexerCPP (C++17)"]
    end
    DB[("metadata-index.sqlite<br/>~/Library/Application Support/BetterFinder<br/>WAL mode")]
    Launchd["launchd agents<br/>(watch / deep scan)"]
    FS[("Local and network<br/>file systems")]
    Bench["BetterFinderBench +<br/>BetterFinderKPICheck"]

    UI --> Views
    UI --> Mgr
    Mgr --> FS
    Mgr --> DB
    Launchd --> Swift
    Swift --> Cpp
    Cpp --> FS
    Cpp --> DB
    Swift --> DB
    Bench -. "p95 latency vs baseline.json" .-> App
```

### Repository layout

```
Better Finder/
  Package.swift
  Sources/
    BetterFinderCore/        UI, models, services, managers, design (library)
    BetterFinder/            App entry point (main.swift, Info.plist, entitlements)
    BetterFinderIndexer/     Swift indexer
    BetterFinderIndexerCPP/  C++ indexer
    BetterFinderBench/       Benchmarks
    BetterFinderKPICheck/    KPI checks against baseline
  Tests/BetterFinderTests/
  scripts/  launchd/  benchmarks/  docs/
  TESTING.md  CODE_SIGNING.md  Project_Context.md
.github/workflows/ci.yml     CI (macOS runner, runs scripts/quality_gate.sh)
```

## Tech stack

| Layer | Technology |
|-------|------------|
| UI | Swift, AppKit, Metal (optional list renderer) |
| Previews and media | Quick Look Thumbnailing, Quartz, AVKit, CoreMedia |
| File system | FileManager, FSEvents (CoreServices), NetFS, Bonjour |
| Index | SQLite3 (WAL mode); C++17 and Swift indexers run via launchd |
| Tooling | Swift Package Manager, XCTest, SwiftLint, SwiftFormat, GitHub Actions |

## Status and roadmap

Honest status, from the code and `Better Finder/docs/quality/next-steps.md`:

- Works: browsing in list/grid/column modes, search, inspector, file operations, the Metal list toggle, the indexers, and the benchmark/KPI tooling. The last recorded local KPI run (in `next-steps.md`) had cold launch p95 about 826 ms and local search p95 about 119 ms.
- Partial: a tree view exists (`TreeFileListView`) but is not fully integrated into browsing.
- Scaffold only: the AI layer (`Services/AI`, `Services/AIAssistant`, organization suggestions) is not connected to the UI. The local model throws "not implemented"; the cloud client can call OpenAI or Anthropic with a key stored in the Keychain. `RELEASE_NOTES.md` lists AI suggestions as a v1.0 feature; treat that as planned, not shipped.
- Not yet: a signed and notarized release, screenshots, and the KPI coverage listed in `next-steps.md` (scroll FPS, memory and idle CPU, file-operation and watcher telemetry).
- Known limits are in [KNOWN_LIMITS.md](KNOWN_LIMITS.md); security notes are in [SECURITY.md](SECURITY.md).

## License

MIT; see [LICENSE](LICENSE).

# Better Finder

A fast file explorer for macOS, inspired by File Pilot. It is a native Swift/AppKit app with a Metal-accelerated list view and a background indexer (C++ and Swift variants) backed by SQLite.

The project is in development; it has not been published as a packaged release in this repository.

## Features (as found in the code and docs)

- Directory browsing with list, grid and column view modes, search, and an inspector panel.
- Optional Metal-rendered list (a Settings toggle) and animation toggle.
- Background metadata indexer using SQLite (WAL mode), with a C++ indexer (`BetterFinderIndexerCPP`) and a Swift indexer (`BetterFinderIndexer`); `launchd/` holds sample watch/deep-scan agent plists.
- Quick Look, AVKit and network-volume (NetFS) frameworks are linked.
- Benchmark and KPI-check tools (`BetterFinderBench`, `BetterFinderKPICheck`) with a baseline in `Better Finder/benchmarks/baseline.json`.

## Requirements

- macOS 13 or later (`Package.swift`: `.macOS(.v13)`)
- Swift 5.9+ (swift-tools-version 5.9) and a C++17 compiler (Xcode or Command Line Tools)
- SQLite3 (system library)

## Build, run and test

The Swift package lives in the `Better Finder/` subfolder.

```bash
cd "Better Finder"
swift build -c release          # build all products
swift run BetterFinder          # run the app executable
./scripts/quality_gate.sh       # build + test-bundle compile + core tests
./scripts/quality_gate.sh --smoke-launch   # also launch the app briefly (see TESTING.md)
swift test                      # run BetterFinderTests
```

Packaging helpers: `package_app.sh` / `scripts/package-app.sh`, `create_dmg.sh`, `scripts/notarize.sh` (see `CODE_SIGNING.md`). Other scripts: `scripts/lint.sh`, `scripts/format.sh`, `scripts/install_indexer.sh`, `scripts/repo_hygiene_check.sh`.

## Structure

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
.github/workflows/ci.yml     CI
```

## License

MIT; see [LICENSE](LICENSE).

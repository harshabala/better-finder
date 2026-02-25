# Better Finder Testing Runbook

Use this exact flow before packaging/installing.

## 1) Fast quality gate

```bash
cd "/Users/harshabalakrishnan/Documents/Better Finder/Better Finder"
./scripts/quality_gate.sh
```

This validates:
- app build
- test bundle compilation
- deterministic core tests (fuzzy matching, spring design physics, indexing)

## 2) Launch smoke test (auto-exit)

```bash
cd "/Users/harshabalakrishnan/Documents/Better Finder/Better Finder"
./scripts/quality_gate.sh --smoke-launch
```

This starts the app binary with:
- `BF_SKIP_ONBOARDING=1`
- `BF_SMOKE_TEST_SECONDS=5`

and writes output to:
- `/tmp/betterfinder-smoke.log`

## 3) Full manual sanity (required before DMG)

1. Start app normally.
2. Confirm a window appears within 3 seconds.
3. Open at least 3 directories (Desktop/Documents/Downloads).
4. Use search, switch view mode list/grid/columns.
5. Open Settings and toggle:
   - `Use Metal List`
   - `Grid Icon Size`
6. Close and relaunch app, verify it still opens.

## 4) If anything fails, send these artifacts

1. `/tmp/betterfinder-smoke.log`
2. Last 200 lines of terminal output from the failed command
3. Exact command you ran
4. macOS version and whether it failed on first launch or relaunch

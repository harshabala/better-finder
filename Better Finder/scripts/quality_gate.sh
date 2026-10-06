#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SMOKE_LAUNCH=0
KPI_CHECK=0
SWIFT_SCRATCH_PATH="${SWIFT_SCRATCH_PATH:-/tmp/betterfinder-build}"

for arg in "$@"; do
  case "$arg" in
    --smoke-launch)
      SMOKE_LAUNCH=1
      ;;
    --kpi-check)
      KPI_CHECK=1
      ;;
    *)
      echo "Unknown argument: $arg"
      echo "Usage: $0 [--smoke-launch] [--kpi-check]"
      exit 1
      ;;
  esac
done

run_swift() {
  env \
    SWIFTPM_DISABLE_SANDBOX=1 \
    SWIFT_BUILD_PATH=/tmp/betterfinder-build \
    SWIFTPM_CACHE_PATH=/tmp/swiftpm-cache \
    SWIFTPM_CONFIG_PATH=/tmp/swiftpm-config \
    CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache \
    "$@"
}

cd "$ROOT_DIR"

echo "[0/5] Checking repo hygiene"
./scripts/repo_hygiene_check.sh

echo "[1/5] Building app targets"
run_swift swift build --jobs 2 --disable-sandbox --scratch-path "$SWIFT_SCRATCH_PATH"

BIN_DIR="$(run_swift swift build --jobs 2 --disable-sandbox --scratch-path "$SWIFT_SCRATCH_PATH" --show-bin-path)"

echo "[2/5] Compiling test bundles"
run_swift swift build --jobs 2 --disable-sandbox --scratch-path "$SWIFT_SCRATCH_PATH" --build-tests

echo "[3/5] Running all test suites"
run_swift swift test --jobs 2 --disable-sandbox --scratch-path "$SWIFT_SCRATCH_PATH" --parallel

if [[ "$SMOKE_LAUNCH" -eq 1 ]]; then
  echo "[4/5] Running launch smoke test (auto-exit after 5s)"
  BF_SKIP_ONBOARDING=1 BF_SMOKE_TEST_SECONDS=5 "$BIN_DIR/BetterFinder" >/tmp/betterfinder-smoke.log 2>&1
  echo "Launch smoke log: /tmp/betterfinder-smoke.log"
else
  echo "[4/5] Skipped launch smoke test (pass --smoke-launch to enable)"
fi

if [[ "$KPI_CHECK" -eq 1 ]]; then
  ARTIFACT_DIR="$(mktemp -d /tmp/betterfinder-kpi-XXXXXX)"
  DATASET_DIR="$ARTIFACT_DIR/datasets/small"
  COMBINED_EVENTS="$ARTIFACT_DIR/combined-events.jsonl"

  echo "[5/5] Running KPI benchmark suite"
  "$BIN_DIR/BetterFinderBench" generate-dataset --dataset small --output "$DATASET_DIR"
  "$BIN_DIR/BetterFinderBench" run --scenario launch --runs 5 --output "$ARTIFACT_DIR/launch"
  "$BIN_DIR/BetterFinderBench" run --scenario dir-load --dataset "$DATASET_DIR" --runs 5 --output "$ARTIFACT_DIR/dir-load"
  "$BIN_DIR/BetterFinderBench" run --scenario search --dataset "$DATASET_DIR" --query report --runs 5 --output "$ARTIFACT_DIR/search"
  cat \
    "$ARTIFACT_DIR/launch/raw-events.jsonl" \
    "$ARTIFACT_DIR/dir-load/raw-events.jsonl" \
    "$ARTIFACT_DIR/search/raw-events.jsonl" >"$COMBINED_EVENTS"
  "$BIN_DIR/BetterFinderKPICheck" \
    --input "$COMBINED_EVENTS" \
    --output "$ARTIFACT_DIR/summary.json" \
    --report "$ARTIFACT_DIR/regression-report.md" \
    ${BASELINE_PATH:+--baseline "$BASELINE_PATH"}
  echo "KPI artifacts: $ARTIFACT_DIR"

  if [ -d "/tmp/betterfinder-dataset-medium" ]; then
    echo "Running global search benchmark..."
    rm -rf /tmp/betterfinder-search-results
    "$BIN_DIR/BetterFinderBench" run \
        --scenario global-search \
        --query "report" \
        --dataset /tmp/betterfinder-dataset-medium \
        --runs 10 \
        --output /tmp/betterfinder-search-results 2>&1
    BENCH_RESULT=$?

    if [ $BENCH_RESULT -ne 0 ]; then
      echo "Global search benchmark failed (exit code: $BENCH_RESULT)"
      exit 1
    fi

    if ! grep -q "search.global.results_visible" /tmp/betterfinder-search-results/raw-events.jsonl 2>/dev/null; then
      echo "Global search benchmark did not emit required events"
      exit 1
    fi
    echo "Global search benchmark passed"
  fi
else
  echo "[5/5] Skipped KPI benchmark suite (pass --kpi-check to enable)"
fi

echo "Quality gate passed."

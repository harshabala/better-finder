#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SMOKE_LAUNCH=0

for arg in "$@"; do
  case "$arg" in
    --smoke-launch)
      SMOKE_LAUNCH=1
      ;;
    *)
      echo "Unknown argument: $arg"
      echo "Usage: $0 [--smoke-launch]"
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

echo "[1/4] Building app targets"
run_swift swift build --disable-sandbox

echo "[2/4] Compiling test bundles"
run_swift swift build --disable-sandbox --build-tests

echo "[3/4] Running fast deterministic test suites"
run_swift swift test --disable-sandbox --skip-build --filter BetterFinderTests.FuzzyMatcherTests
run_swift swift test --disable-sandbox --skip-build --filter BetterFinderTests.DesignTests
run_swift swift test --disable-sandbox --skip-build --filter BetterFinderTests.IndexingTests

if [[ "$SMOKE_LAUNCH" -eq 1 ]]; then
  echo "[4/4] Running launch smoke test (auto-exit after 5s)"
  BIN_DIR="$(run_swift swift build --disable-sandbox --show-bin-path)"
  BF_SKIP_ONBOARDING=1 BF_SMOKE_TEST_SECONDS=5 "$BIN_DIR/BetterFinder" >/tmp/betterfinder-smoke.log 2>&1
  echo "Launch smoke log: /tmp/betterfinder-smoke.log"
else
  echo "[4/4] Skipped launch smoke test (pass --smoke-launch to enable)"
fi

echo "Quality gate passed."

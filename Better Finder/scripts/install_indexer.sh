#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "🔧 Building BetterFinderIndexer..."

build_env() {
  SWIFTPM_DISABLE_SANDBOX=1 \
  SWIFTPM_CACHE_PATH=/tmp/swiftpm-cache \
  SWIFTPM_CONFIG_PATH=/tmp/swiftpm-config \
  CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache \
  SWIFT_BUILD_PATH=/tmp/betterfinder-build \
  "$@"
}

BIN_DIR="$(build_env swift build -c release --show-bin-path)"
build_env swift build -c release --product BetterFinderIndexer >/dev/null
build_env swift build -c release --product BetterFinderIndexerCPP >/dev/null

BIN_CANDIDATES=(
  "$BIN_DIR"
  "/tmp/betterfinder-build/release"
  "$ROOT_DIR/.build/arm64-apple-macosx/release"
  "$ROOT_DIR/.build/release"
)

INDEXER_BIN=""
CPP_BIN=""
for dir in "${BIN_CANDIDATES[@]}"; do
  if [ -z "$INDEXER_BIN" ] && [ -f "$dir/BetterFinderIndexer" ]; then
    INDEXER_BIN="$dir/BetterFinderIndexer"
  fi
  if [ -z "$CPP_BIN" ] && [ -f "$dir/BetterFinderIndexerCPP" ]; then
    CPP_BIN="$dir/BetterFinderIndexerCPP"
  fi
done

if [ -z "$INDEXER_BIN" ]; then
  echo "❌ BetterFinderIndexer not found. Searched:"
  printf '   - %s\n' "${BIN_CANDIDATES[@]}"
  exit 1
fi

DEST_DIR="$HOME/Library/Application Support/BetterFinder"
LOG_DIR="$DEST_DIR/Logs"
LAUNCH_DIR="$HOME/Library/LaunchAgents"

mkdir -p "$DEST_DIR" "$LOG_DIR" "$LAUNCH_DIR"
cp "$INDEXER_BIN" "$DEST_DIR/BetterFinderIndexer"
chmod +x "$DEST_DIR/BetterFinderIndexer"
if [ -n "$CPP_BIN" ] && [ -f "$CPP_BIN" ]; then
  cp "$CPP_BIN" "$DEST_DIR/BetterFinderIndexerCPP"
  chmod +x "$DEST_DIR/BetterFinderIndexerCPP"
fi

echo "🧩 Installing LaunchAgents..."
CPP_PATH="$DEST_DIR/BetterFinderIndexerCPP"
sed "s|__INDEXER_PATH__|$DEST_DIR/BetterFinderIndexer|g; s|__LOG_DIR__|$LOG_DIR|g; s|__CPP_INDEXER_PATH__|$CPP_PATH|g" \
  "$ROOT_DIR/launchd/com.betterfinder.indexer.watch.plist" \
  > "$LAUNCH_DIR/com.betterfinder.indexer.watch.plist"

sed "s|__INDEXER_PATH__|$DEST_DIR/BetterFinderIndexer|g; s|__LOG_DIR__|$LOG_DIR|g; s|__CPP_INDEXER_PATH__|$CPP_PATH|g" \
  "$ROOT_DIR/launchd/com.betterfinder.indexer.deep.plist" \
  > "$LAUNCH_DIR/com.betterfinder.indexer.deep.plist"

echo "🚀 Loading LaunchAgents..."
launchctl bootout "gui/$(id -u)/com.betterfinder.indexer.watch" 2>/dev/null || true
launchctl bootout "gui/$(id -u)/com.betterfinder.indexer.deep" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$LAUNCH_DIR/com.betterfinder.indexer.watch.plist"
launchctl bootstrap "gui/$(id -u)" "$LAUNCH_DIR/com.betterfinder.indexer.deep.plist"
launchctl enable "gui/$(id -u)/com.betterfinder.indexer.watch"
launchctl enable "gui/$(id -u)/com.betterfinder.indexer.deep"

echo "✅ Indexer installed."
echo "   Watcher: com.betterfinder.indexer.watch"
echo "   Deep index: com.betterfinder.indexer.deep (daily at 03:30)"

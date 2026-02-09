#!/bin/bash
set -e

APP_NAME="Better Finder"
ICON_SOURCE="Sources/BetterFinderCore/App/AppIcon.png"

echo "🚀 Building $APP_NAME for Release (optimized for Apple Silicon)..."

build_env() {
  SWIFTPM_DISABLE_SANDBOX=1 \
  SWIFTPM_CACHE_PATH=/tmp/swiftpm-cache \
  SWIFTPM_CONFIG_PATH=/tmp/swiftpm-config \
  CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache \
  SWIFT_BUILD_PATH=/tmp/betterfinder-build \
  "$@"
}

BUILD_DIR="$(build_env swift build -c release -Xswiftc -O --disable-sandbox --show-bin-path)"
build_env swift build -c release --product BetterFinder >/dev/null
build_env swift build -c release --product BetterFinderIndexer >/dev/null
build_env swift build -c release --product BetterFinderIndexerCPP >/dev/null

BIN_CANDIDATES=(
  "$BUILD_DIR"
  "/tmp/betterfinder-build/release"
  "$PWD/.build/arm64-apple-macosx/release"
  "$PWD/.build/release"
)

APP_BIN=""
INDEXER_BIN=""
CPP_BIN=""
for dir in "${BIN_CANDIDATES[@]}"; do
  if [ -z "$APP_BIN" ] && [ -f "$dir/BetterFinder" ]; then
    APP_BIN="$dir/BetterFinder"
  fi
  if [ -z "$INDEXER_BIN" ] && [ -f "$dir/BetterFinderIndexer" ]; then
    INDEXER_BIN="$dir/BetterFinderIndexer"
  fi
  if [ -z "$CPP_BIN" ] && [ -f "$dir/BetterFinderIndexerCPP" ]; then
    CPP_BIN="$dir/BetterFinderIndexerCPP"
  fi
done

if [ -z "$APP_BIN" ]; then
  echo "❌ BetterFinder binary not found. Searched:"
  printf '   - %s\n' "${BIN_CANDIDATES[@]}"
  exit 1
fi

echo "📦 Creating App Bundle Structure..."
rm -rf "$APP_NAME.app"
mkdir -p "$APP_NAME.app/Contents/MacOS"
mkdir -p "$APP_NAME.app/Contents/Resources"

echo "📄 Creating Info.plist..."
cat > "$APP_NAME.app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>BetterFinder</string>
    <key>CFBundleIdentifier</key>
    <string>com.betterfinder.app</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleShortVersionString</key>
    <string>1.3</string>
    <key>CFBundleVersion</key>
    <string>7</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "📥 Copying Executable..."
cp "$APP_BIN" "$APP_NAME.app/Contents/MacOS/"
if [ -n "$INDEXER_BIN" ] && [ -f "$INDEXER_BIN" ]; then
    cp "$INDEXER_BIN" "$APP_NAME.app/Contents/MacOS/"
fi
if [ -n "$CPP_BIN" ] && [ -f "$CPP_BIN" ]; then
    cp "$CPP_BIN" "$APP_NAME.app/Contents/MacOS/"
fi

echo "🎨 Processing Icon..."

# Validate if source is a real image (PNG/JPEG)
if file "$ICON_SOURCE" | grep -qE 'PNG|JPEG|image'; then
    echo "   (Source is valid image)"
    mkdir -p BetterFinder.iconset
    sips -z 16 16     "$ICON_SOURCE" --out BetterFinder.iconset/icon_16x16.png > /dev/null 2>&1
    sips -z 32 32     "$ICON_SOURCE" --out BetterFinder.iconset/icon_16x16@2x.png > /dev/null 2>&1
    sips -z 32 32     "$ICON_SOURCE" --out BetterFinder.iconset/icon_32x32.png > /dev/null 2>&1
    sips -z 64 64     "$ICON_SOURCE" --out BetterFinder.iconset/icon_32x32@2x.png > /dev/null 2>&1
    sips -z 128 128   "$ICON_SOURCE" --out BetterFinder.iconset/icon_128x128.png > /dev/null 2>&1
    sips -z 256 256   "$ICON_SOURCE" --out BetterFinder.iconset/icon_128x128@2x.png > /dev/null 2>&1
    sips -z 256 256   "$ICON_SOURCE" --out BetterFinder.iconset/icon_256x256.png > /dev/null 2>&1
    sips -z 512 512   "$ICON_SOURCE" --out BetterFinder.iconset/icon_256x256@2x.png > /dev/null 2>&1
    sips -z 512 512   "$ICON_SOURCE" --out BetterFinder.iconset/icon_512x512.png > /dev/null 2>&1
    sips -z 1024 1024 "$ICON_SOURCE" --out BetterFinder.iconset/icon_512x512@2x.png > /dev/null 2>&1
    
    # Try to clean up iconset images before converting to icns
    xattr -cr BetterFinder.iconset

    if iconutil -c icns BetterFinder.iconset -o "$APP_NAME.app/Contents/Resources/AppIcon.icns"; then
        echo "✅ Generated AppIcon.icns"
    else
        echo "⚠️ Failed to generate icns, using png fallback"
        cp "$ICON_SOURCE" "$APP_NAME.app/Contents/Resources/AppIcon.png"
    fi
    rm -rf BetterFinder.iconset
else
    echo "⚠️ Icon source is NOT a valid image (likely the WebM video you uploaded)."
    touch "$APP_NAME.app/Contents/Resources/AppIcon.png"
fi

echo "🧹 Sanitizing Bundle..."
xattr -cr "$APP_NAME.app"

echo "🔐 Signing App Bundle..."
codesign --force --deep --sign - "$APP_NAME.app"

echo "✅ Optimization & Packaging Complete!"
echo "✨ Open '$APP_NAME.app'."

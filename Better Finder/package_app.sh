#!/bin/bash
set -e
set -x

APP_NAME="Better Finder"
ICON_SOURCE="Sources/BetterFinderCore/App/AppIcon.png"
STAGING_DIR="$(mktemp -d /tmp/betterfinder-package.XXXXXX)"
APP_BUNDLE="$STAGING_DIR/$APP_NAME.app"

cleanup() {
  rm -rf "$STAGING_DIR" "BetterFinder.iconset"
}
trap cleanup EXIT
export COPYFILE_DISABLE=1

echo "🚀 Building $APP_NAME for Release (optimized for Apple Silicon)..."

build_env() {
  "$@"
}

BUILD_DIR="$(build_env swift build -c release -Xswiftc -O --disable-sandbox --show-bin-path)"
build_env swift build -c release --product BetterFinder >/dev/null
build_env swift build -c release --product BetterFinderIndexer >/dev/null
build_env swift build -c release --product BetterFinderIndexerCPP >/dev/null

BIN_CANDIDATES=(
  "$BUILD_DIR"
  "$PWD/.build/arm64-apple-macosx/release"
  "$PWD/.build/x86_64-apple-macosx/release"
)

# Debug: Print where we are looking
echo "🔎 Looking for binaries in:"
for dir in "${BIN_CANDIDATES[@]}"; do
    echo "   - $dir"
done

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
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

echo "📄 Creating Info.plist..."
cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>BetterFinder</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleIdentifier</key>
    <string>com.betterfinder.app</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.3</string>
    <key>CFBundleVersion</key>
    <string>7</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "📥 Copying Executable..."
cp "$APP_BIN" "$APP_BUNDLE/Contents/MacOS/"
if [ -n "$INDEXER_BIN" ] && [ -f "$INDEXER_BIN" ]; then
    cp "$INDEXER_BIN" "$APP_BUNDLE/Contents/MacOS/"
fi
if [ -n "$CPP_BIN" ] && [ -f "$CPP_BIN" ]; then
    cp "$CPP_BIN" "$APP_BUNDLE/Contents/MacOS/"
fi

# ------------------------------------------------------------------
# CRITICAL FIX: Application Resource Copying (Simulating SwiftPM Bundle)
# ------------------------------------------------------------------
# SwiftPM builds static executables but puts resources (like Metal libraries)
# in separate .bundle directories next to the executable.
# We MUST copy these into the App Bundle for Bundle.module to find them.

echo "📦 Copying SwiftPM Resource Bundles..."
# Get the directory where the binary was found
BIN_DIR=$(dirname "$APP_BIN")
echo "   Source: $BIN_DIR"

# 1. Copy all .bundle directories (e.g. BetterFinder_BetterFinderCore.bundle)
find "$BIN_DIR" -maxdepth 1 -name "*.bundle" -print0 | while IFS= read -r -d '' bundle; do
    echo "   - Found resource bundle: $(basename "$bundle")"
    ditto --noextattr --norsrc "$bundle" "$APP_BUNDLE/Contents/Resources/$(basename "$bundle")"
done

# 2. ALSO copy the Shaders.metal manually if needed? 
# No, SwiftPM compiles them into default.metallib inside the bundle.
# But we should double check if a loose .metallib exists.
find "$BIN_DIR" -maxdepth 1 -name "*.metallib" -print0 | while IFS= read -r -d '' lib; do
    echo "   - Found metal lib: $(basename "$lib")"
    cp "$lib" "$APP_BUNDLE/Contents/Resources/"
done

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

    if iconutil -c icns BetterFinder.iconset -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"; then
        echo "✅ Generated AppIcon.icns"
    else
        echo "⚠️ Failed to generate icns, using png fallback"
        cp "$ICON_SOURCE" "$APP_BUNDLE/Contents/Resources/AppIcon.png"
    fi
    rm -rf BetterFinder.iconset
else
    echo "⚠️ Icon source is NOT a valid image (likely the WebM video you uploaded)."
    touch "$APP_BUNDLE/Contents/Resources/AppIcon.png"
fi

echo "🧹 Sanitizing Bundle..."
find "$APP_BUNDLE" -name ".DS_Store" -delete
xattr -cr "$APP_BUNDLE" || true
xattr -r -d com.apple.FinderInfo "$APP_BUNDLE" 2>/dev/null || true
xattr -r -d com.apple.fileprovider.fpfs#P "$APP_BUNDLE" 2>/dev/null || true

echo "🔐 Signing App Bundle..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "📤 Exporting Bundle..."
rm -rf "$APP_NAME.app"
ditto "$APP_BUNDLE" "$APP_NAME.app"
xattr -cr "$APP_NAME.app" || true

echo "✅ Optimization & Packaging Complete!"
echo "✨ Open '$APP_NAME.app'."

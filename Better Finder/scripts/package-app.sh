#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
BUILD_DIR="$PROJECT_DIR/.build/release"
APP_NAME="Better Finder.app"
APP_PATH="$BUILD_DIR/$APP_NAME"
CONTENTS_PATH="$APP_PATH/Contents"
MACOS_PATH="$CONTENTS_PATH/MacOS"
RESOURCES_PATH="$CONTENTS_PATH/Resources"

echo "Creating app bundle at: $APP_PATH"

# Remove existing bundle if present
rm -rf "$APP_PATH"

# Create directory structure
mkdir -p "$MACOS_PATH"
mkdir -p "$RESOURCES_PATH"

# Copy executable
cp "$BUILD_DIR/BetterFinder" "$MACOS_PATH/BetterFinder"
chmod +x "$MACOS_PATH/BetterFinder"

# Copy Info.plist
cp "$PROJECT_DIR/Sources/BetterFinder/Info.plist" "$CONTENTS_PATH/Info.plist"

# Copy entitlements
cp "$PROJECT_DIR/Sources/BetterFinder/BetterFinder.entitlements" "$CONTENTS_PATH/BetterFinder.entitlements"

# Copy app icon if exists
if [ -f "$PROJECT_DIR/Sources/BetterFinderCore/App/AppIcon.png" ]; then
    cp "$PROJECT_DIR/Sources/BetterFinderCore/App/AppIcon.png" "$RESOURCES_PATH/AppIcon.png"
fi

echo "Created app bundle at: $APP_PATH"
echo ""
echo "To run the app:"
echo "  open \"$APP_PATH\""
echo ""
echo "To install to Applications:"
echo "  cp -R \"$APP_PATH\" /Applications/"

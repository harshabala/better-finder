#!/bin/bash
set -e

APP_NAME="Better Finder"
DMG_NAME="/Users/harshabalakrishnan/Downloads/BetterFinder_Installer.dmg"
VOL_NAME="Better Finder"

# 1. Build the App Bundle
echo "🏗️  Running packaging script..."
./package_app.sh

# 2. Prepare for DMG creation
echo "💿 Preparing DMG contents..."
rm -f "$DMG_NAME"
rm -rf "dmg_staging"
mkdir -p "dmg_staging"

cp -R "$APP_NAME.app" "dmg_staging/"

# Create symlink to Applications
ln -s /Applications "dmg_staging/Applications"

# 3. Create DMG
echo "📦 Creating DMG..."
hdiutil create \
  -volname "$VOL_NAME" \
  -srcfolder "dmg_staging" \
  -ov -format UDZO \
  "$DMG_NAME"

# 4. Cleanup
echo "🧹 Cleaning up..."
rm -rf "dmg_staging"

echo "✅ DMG Created at: $DMG_NAME"
open "/Users/harshabalakrishnan/Downloads"

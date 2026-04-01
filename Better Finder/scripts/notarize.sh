#!/bin/bash
set -e

if [ -z "$1" ]; then
    echo "Usage: $0 <app-bundle>"
    echo "Example: $0 'Better Finder.app'"
    exit 1
fi

APP_BUNDLE="$1"
APP_NAME=$(basename "$APP_BUNDLE" .app)

if [ ! -d "$APP_BUNDLE" ]; then
    echo "Error: $APP_BUNDLE not found"
    exit 1
fi

if [ -z "$APPLE_ID_PASSWORD" ]; then
    echo "Error: APPLE_ID_PASSWORD environment variable not set"
    exit 1
fi

if [ -z "$APPLE_TEAM_ID" ]; then
    echo "Error: APPLE_TEAM_ID environment variable not set"
    exit 1
fi

echo "Notarizing $APP_BUNDLE..."

xcrun notarytool submit "$APP_BUNDLE" \
    --apple-id "$APPLE_ID" \
    --password "$APPLE_ID_PASSWORD" \
    --team-id "$APPLE_TEAM_ID" \
    --wait

echo "Notarization complete for $APP_BUNDLE"

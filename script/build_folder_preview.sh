#!/bin/bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="${1:?Usage: build_folder_preview.sh APP_DIR SIGNING_IDENTITY}"
SIGNING_IDENTITY="${2:?Missing signing identity}"
BUILD_DIR="$ROOT_DIR/.build-work/folder-preview"
SOURCE_DIR="$ROOT_DIR/OneBoard/FolderPreviewExtension"
EXTENSION_DIR="$APP_DIR/Contents/PlugIns/OneBoardFolderPreview.appex"
APP_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_DIR/Contents/Info.plist")"
mkdir -p "$BUILD_DIR" "$EXTENSION_DIR/Contents/MacOS"
xcrun swiftc -O -parse-as-library -application-extension \
    -target "$(uname -m)-apple-macosx15.0" \
    "$SOURCE_DIR"/*.swift \
    -framework Cocoa -framework QuickLookUI -framework QuickLookThumbnailing \
    -Xlinker -e -Xlinker _NSExtensionMain \
    -o "$BUILD_DIR/OneBoardFolderPreview"
cp "$BUILD_DIR/OneBoardFolderPreview" "$EXTENSION_DIR/Contents/MacOS/OneBoardFolderPreview"
cp "$SOURCE_DIR/Info.plist" "$EXTENSION_DIR/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier ${APP_ID}.folder-preview" "$EXTENSION_DIR/Contents/Info.plist"
for KEY in CFBundleVersion CFBundleShortVersionString; do
    VALUE="$(/usr/libexec/PlistBuddy -c "Print :$KEY" "$APP_DIR/Contents/Info.plist")"
    /usr/libexec/PlistBuddy -c "Set :$KEY $VALUE" "$EXTENSION_DIR/Contents/Info.plist"
done
CODESIGN_ARGS=(--force --sign "$SIGNING_IDENTITY" --entitlements "$SOURCE_DIR/OneBoardFolderPreview.entitlements")
if [ -n "${ONEBOARD_SIGNING_TEAM_ID:-}" ]; then
    CODESIGN_ARGS+=("-r=designated => identifier \"${APP_ID}.folder-preview\" and anchor apple generic and certificate leaf[subject.OU] = \"${ONEBOARD_SIGNING_TEAM_ID}\"")
fi
/usr/bin/codesign "${CODESIGN_ARGS[@]}" "$EXTENSION_DIR"
/usr/bin/codesign --verify --strict "$EXTENSION_DIR"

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
: "${ONEBOARD_MODULE_CACHE:=$ROOT_DIR/.build-work/swift-module-cache}"
mkdir -p "$ONEBOARD_MODULE_CACHE"

PRODUCT="$BUILD_DIR/OneBoardFolderPreview"
needs_rebuild=0
if [ ! -f "$PRODUCT" ]; then
    needs_rebuild=1
else
    for INPUT in "$SOURCE_DIR"/*.swift "$SOURCE_DIR/ArchiveReader.h" "$0" "$SOURCE_DIR/Info.plist"; do
        if [ "$INPUT" -nt "$PRODUCT" ]; then
            needs_rebuild=1
            break
        fi
    done
fi

if [ "$needs_rebuild" -eq 1 ]; then
    if [ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]; then
        export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
    fi
    CLANG_MODULE_CACHE_PATH="$ONEBOARD_MODULE_CACHE" xcrun swiftc -j 4 -O -import-objc-header "$SOURCE_DIR/ArchiveReader.h" -larchive -parse-as-library -application-extension \
        -target "$(uname -m)-apple-macosx15.0" \
        "$SOURCE_DIR"/*.swift \
        -framework Cocoa -framework QuickLookUI -framework QuickLookThumbnailing -framework WebKit \
        -Xlinker -e -Xlinker _NSExtensionMain \
        -o "$PRODUCT"
else
    echo "Folder Preview extension binary is up to date; skipping compile."
fi
cp "$PRODUCT" "$EXTENSION_DIR/Contents/MacOS/OneBoardFolderPreview"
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

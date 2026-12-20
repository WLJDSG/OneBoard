#!/bin/bash
set -euo pipefail

# 编译并签名 com.oneboard.plugin.file-staging 原生 .bundle 插件
# 用法：
#   bash Plugins/com.oneboard.plugin.file-staging/build.sh [OUTPUT_DIR]

PLUGIN_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$PLUGIN_DIR/../.." && pwd)"
SDK_FILE="$(cd "$PLUGIN_DIR/../_SDK" && pwd)/OneBoardPluginSDK.swift"
SQLITE_FILE="$(cd "$PLUGIN_DIR/../_SDK" && pwd)/OneBoardPluginSQLite.swift"
OUT_ROOT="${1:-$PLUGIN_DIR}"
BUNDLE_DIR="$OUT_ROOT/FileStaging.bundle"
MACOS_DIR="$BUNDLE_DIR/Contents/MacOS"
BUILD_ARCH="$(uname -m)"
SIGN_IDENTITY="${ONEBOARD_CODESIGN_IDENTITY:--}"
MODULE_CACHE="${ONEBOARD_MODULE_CACHE:-$REPO_DIR/.build-work/swift-module-cache}"

SDK_PATH="$(xcrun --show-sdk-path)"
if [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]; then
    SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi

rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$MODULE_CACHE"

echo "Building FileStaging.bundle (${BUILD_ARCH})..."
SWIFT_SOURCES=()
while IFS= read -r f; do
    SWIFT_SOURCES+=("$f")
done < <(find "$PLUGIN_DIR/Sources" -maxdepth 1 -name '*.swift' | sort)

swift_flags=(-O)
if [[ "${2:-}" == "--store-probe" ]]; then swift_flags=(-Onone -j 4 -DONEBOARD_MAC_APP_STORE); fi
CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc "${swift_flags[@]}" \
    -sdk "$SDK_PATH" \
    -parse-as-library \
    -swift-version 5 \
    -target "${BUILD_ARCH}-apple-macosx15.0" \
    -Xlinker -bundle \
    -framework AppKit \
    -framework AVFoundation \
    -framework CoreImage \
    -framework Foundation \
    -framework Network \
    -framework PDFKit \
    -framework QuickLookThumbnailing \
    -framework Security \
    -framework SwiftUI \
    -framework UniformTypeIdentifiers \
    -lsqlite3 \
    "$SDK_FILE" \
    "$SQLITE_FILE" \
    "${SWIFT_SOURCES[@]}" \
    -o "$MACOS_DIR/FileStaging"

cp "$PLUGIN_DIR/Info.plist" "$BUNDLE_DIR/Contents/Info.plist"
chmod +x "$MACOS_DIR/FileStaging"

if [ "$SIGN_IDENTITY" != "-" ]; then
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" \
        -r="designated => identifier \"com.oneboard.plugin.file-staging\" and anchor apple generic" \
        "$BUNDLE_DIR"
else
    /usr/bin/codesign --force --sign - "$BUNDLE_DIR"
fi

echo "Built & signed: $BUNDLE_DIR"

#!/bin/bash
set -euo pipefail

# 编译并签名 com.oneboard.plugin.theme-studio 原生 .bundle 插件
# 用法：
#   bash Plugins/com.oneboard.plugin.theme-studio/build.sh [OUTPUT_DIR]

PLUGIN_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$PLUGIN_DIR/../.." && pwd)"
SDK_FILE="$(cd "$PLUGIN_DIR/../_SDK" && pwd)/OneBoardPluginSDK.swift"
OUT_ROOT="${1:-$PLUGIN_DIR}"
BUNDLE_DIR="$OUT_ROOT/ThemeStudio.bundle"
MACOS_DIR="$BUNDLE_DIR/Contents/MacOS"
BUILD_ARCH="$(uname -m)"
source "$PLUGIN_DIR/../_SDK/resolve_codesign_identity.sh"
SIGN_IDENTITY="$(oneboard_resolve_codesign_identity "$REPO_DIR")"
MODULE_CACHE="${ONEBOARD_MODULE_CACHE:-$REPO_DIR/.build-work/swift-module-cache}"

SDK_PATH="$(xcrun --show-sdk-path)"
if [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]; then
    SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi

rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$MODULE_CACHE"

echo "Building ThemeStudio.bundle (${BUILD_ARCH})..."
SWIFT_SOURCES=()
while IFS= read -r f; do
    SWIFT_SOURCES+=("$f")
done < <(find "$PLUGIN_DIR/Sources" -maxdepth 1 -name '*.swift' | sort)

CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc \
    -O \
    -sdk "$SDK_PATH" \
    -parse-as-library \
    -swift-version 5 \
    -target "${BUILD_ARCH}-apple-macosx15.0" \
    -Xlinker -bundle \
    -framework AppKit \
    -framework Foundation \
    -framework SwiftUI \
    -framework UniformTypeIdentifiers \
    "$SDK_FILE" \
    "${SWIFT_SOURCES[@]}" \
    -o "$MACOS_DIR/ThemeStudio"

cp "$PLUGIN_DIR/Info.plist" "$BUNDLE_DIR/Contents/Info.plist"
if [ -d "$PLUGIN_DIR/Resources/Skill" ]; then
    mkdir -p "$BUNDLE_DIR/Contents/Resources"
    cp -R "$PLUGIN_DIR/Resources/Skill" "$BUNDLE_DIR/Contents/Resources/Skill"
fi
chmod +x "$MACOS_DIR/ThemeStudio"

if [ "$SIGN_IDENTITY" != "-" ]; then
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" \
        -r="designated => identifier \"com.oneboard.plugin.theme-studio\" and anchor apple generic" \
        "$BUNDLE_DIR"
else
    /usr/bin/codesign --force --sign - "$BUNDLE_DIR"
fi

echo "Built & signed: $BUNDLE_DIR"

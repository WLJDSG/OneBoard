#!/bin/bash
set -euo pipefail

# 编译并签名 com.oneboard.plugin.calendar 原生 .bundle 插件（含 LunarSwift 静态编译）
# 用法：
#   bash Plugins/com.oneboard.plugin.calendar/build.sh [OUTPUT_DIR]

PLUGIN_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$PLUGIN_DIR/../.." && pwd)"
SDK_FILE="$(cd "$PLUGIN_DIR/../_SDK" && pwd)/OneBoardPluginSDK.swift"
OUT_ROOT="${1:-$PLUGIN_DIR}"
BUNDLE_DIR="$OUT_ROOT/Calendar.bundle"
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

TMP_MOD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ob-lunar-XXXXXX")"
trap 'rm -rf "$TMP_MOD_DIR"' EXIT

echo "Building LunarSwift module (${BUILD_ARCH})..."
LUNAR_SOURCES=()
while IFS= read -r f; do
    LUNAR_SOURCES+=("$f")
done < <(find "$PLUGIN_DIR/Vendor/LunarSwift" -name '*.swift' | sort)

CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc \
    -O \
    -sdk "$SDK_PATH" \
    -parse-as-library \
    -swift-version 5 \
    -target "${BUILD_ARCH}-apple-macosx15.0" \
    -module-name LunarSwift \
    -whole-module-optimization \
    -emit-module -emit-module-path "$TMP_MOD_DIR/LunarSwift.swiftmodule" \
    -emit-object -o "$TMP_MOD_DIR/LunarSwift.o" \
    "${LUNAR_SOURCES[@]}"

echo "Building Calendar.bundle (${BUILD_ARCH})..."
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
    -I "$TMP_MOD_DIR" \
    -Xlinker -bundle \
    -framework AppKit \
    -framework EventKit \
    -framework Foundation \
    -framework LocalAuthentication \
    -framework SwiftUI \
    "$TMP_MOD_DIR/LunarSwift.o" \
    "$SDK_FILE" \
    "${SWIFT_SOURCES[@]}" \
    -o "$MACOS_DIR/Calendar"

cp "$PLUGIN_DIR/Info.plist" "$BUNDLE_DIR/Contents/Info.plist"
chmod +x "$MACOS_DIR/Calendar"

if [ "$SIGN_IDENTITY" != "-" ]; then
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" \
        -r="designated => identifier \"com.oneboard.plugin.calendar\" and anchor apple generic" \
        "$BUNDLE_DIR"
else
    /usr/bin/codesign --force --sign - "$BUNDLE_DIR"
fi

/usr/bin/codesign --verify --strict "$BUNDLE_DIR"
echo "Built & signed: $BUNDLE_DIR"
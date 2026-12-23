#!/bin/bash
set -euo pipefail

# 编译并签名 com.oneboard.plugin.app-uninstaller 原生 .bundle 插件
# 用法：
#   bash Plugins/com.oneboard.plugin.app-uninstaller/build.sh [OUTPUT_DIR]
# 未指定 OUTPUT_DIR 时，输出到本插件目录下的 AppUninstaller.bundle（已加入 .gitignore）。

PLUGIN_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$PLUGIN_DIR/../.." && pwd)"
SDK_FILE="$(cd "$PLUGIN_DIR/../_SDK" && pwd)/OneBoardPluginSDK.swift"
OUT_ROOT="${1:-$PLUGIN_DIR}"
BUNDLE_DIR="$OUT_ROOT/AppUninstaller.bundle"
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

echo "Building AppUninstaller.bundle (${BUILD_ARCH})..."
CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc \
    -O -j 4 \
    -sdk "$SDK_PATH" \
    -parse-as-library \
    -swift-version 5 \
    -target "${BUILD_ARCH}-apple-macosx15.0" \
    -Xlinker -bundle \
    -framework AppKit \
    -framework CoreServices \
    -framework Foundation \
    -framework LocalAuthentication \
    -framework SwiftUI \
    -lsqlite3 \
    "$SDK_FILE" \
    "$PLUGIN_DIR/Sources/AppUninstallerPluginEntry.swift" \
    "$PLUGIN_DIR/Sources/ApplicationCatalog.swift" \
    "$PLUGIN_DIR/Sources/InstalledComponents.swift" \
    "$PLUGIN_DIR/Sources/ApplicationIdentityCache.swift" \
    "$PLUGIN_DIR/Sources/ApplicationManager.swift" \
    "$PLUGIN_DIR/Sources/ApplicationManagerView.swift" \
    "$PLUGIN_DIR/Sources/AppUninstallerModels.swift" \
    "$PLUGIN_DIR/Sources/AppLeftoverScanner.swift" \
    "$PLUGIN_DIR/Sources/OneBoardUninstallerHelper.swift" \
    "$PLUGIN_DIR/Sources/AppTrashSentinel.swift" \
    "$PLUGIN_DIR/Sources/AppUninstallerView.swift" \
    -o "$MACOS_DIR/AppUninstaller"

cp "$PLUGIN_DIR/Info.plist" "$BUNDLE_DIR/Contents/Info.plist"
chmod +x "$MACOS_DIR/AppUninstaller"

if [ "$SIGN_IDENTITY" != "-" ]; then
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" \
        -r="designated => identifier \"com.oneboard.plugin.app-uninstaller\" and anchor apple generic" \
        "$BUNDLE_DIR"
else
    /usr/bin/codesign --force --sign - "$BUNDLE_DIR"
fi

/usr/bin/codesign --verify --strict "$BUNDLE_DIR"
echo "Built & signed: $BUNDLE_DIR"

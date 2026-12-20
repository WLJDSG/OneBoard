#!/bin/bash
set -euo pipefail

# 编译并签名 com.oneboard.plugin.gateway 原生 .bundle 插件
# 用法：
#   bash Plugins/com.oneboard.plugin.gateway/build.sh [OUTPUT_DIR]

PLUGIN_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$PLUGIN_DIR/../.." && pwd)"
SDK_FILE="$(cd "$PLUGIN_DIR/../_SDK" && pwd)/OneBoardPluginSDK.swift"
OUT_ROOT="${1:-$PLUGIN_DIR}"
BUNDLE_DIR="$OUT_ROOT/Gateway.bundle"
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

echo "Building Gateway.bundle (${BUILD_ARCH})..."
swift_flags=(-O)
if [[ "${2:-}" == "--store-probe" ]]; then swift_flags=(-Onone -j 4 -DONEBOARD_MAC_APP_STORE); fi
CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc "${swift_flags[@]}" \
    -sdk "$SDK_PATH" \
    -parse-as-library \
    -swift-version 5 \
    -target "${BUILD_ARCH}-apple-macosx15.0" \
    -Xlinker -bundle \
    -framework AppKit \
    -framework Foundation \
    -framework LocalAuthentication \
    -framework SwiftUI \
    "$SDK_FILE" \
    "$PLUGIN_DIR/Sources/GatewayPluginEntry.swift" \
    "$PLUGIN_DIR/Sources/GatewayProfile.swift" \
    "$PLUGIN_DIR/Sources/NetworkSnapshot.swift" \
    "$PLUGIN_DIR/Sources/GatewayCommandRunner.swift" \
    "$PLUGIN_DIR/Sources/GatewayRouteParser.swift" \
    "$PLUGIN_DIR/Sources/GatewayShellQuoting.swift" \
    "$PLUGIN_DIR/Sources/NetworkInspector.swift" \
    "$PLUGIN_DIR/Sources/OneBoardGatewayHelper.swift" \
    "$PLUGIN_DIR/Sources/GatewaySwitcher.swift" \
    "$PLUGIN_DIR/Sources/GatewayProfileStore.swift" \
    "$PLUGIN_DIR/Sources/GatewayService.swift" \
    "$PLUGIN_DIR/Sources/GatewayProfileEditorViewModel.swift" \
    "$PLUGIN_DIR/Sources/GatewayViewModel.swift" \
    "$PLUGIN_DIR/Sources/GatewayProfileEditorView.swift" \
    "$PLUGIN_DIR/Sources/GatewaySettingsView.swift" \
    "$PLUGIN_DIR/Sources/GatewaySwitcherPanelView.swift" \
    -o "$MACOS_DIR/Gateway"

cp "$PLUGIN_DIR/Info.plist" "$BUNDLE_DIR/Contents/Info.plist"
chmod +x "$MACOS_DIR/Gateway"

if [ "$SIGN_IDENTITY" != "-" ]; then
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" \
        -r="designated => identifier \"com.oneboard.plugin.gateway\" and anchor apple generic" \
        "$BUNDLE_DIR"
else
    /usr/bin/codesign --force --sign - "$BUNDLE_DIR"
fi

/usr/bin/codesign --verify --strict "$BUNDLE_DIR"
echo "Built & signed: $BUNDLE_DIR"

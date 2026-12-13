#!/bin/bash
set -euo pipefail

# 编译并签名 com.oneboard.plugin.ai-hub 原生 .bundle 插件（含 Rust oneboard-ai-proxy）
# 用法：
#   bash Plugins/com.oneboard.plugin.ai-hub/build.sh [OUTPUT_DIR]

export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.cargo/bin:$PATH"

PLUGIN_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$PLUGIN_DIR/../.." && pwd)"
SDK_FILE="$(cd "$PLUGIN_DIR/../_SDK" && pwd)/OneBoardPluginSDK.swift"
SQLITE_FILE="$(cd "$PLUGIN_DIR/../_SDK" && pwd)/OneBoardPluginSQLite.swift"
OUT_ROOT="${1:-$PLUGIN_DIR}"
BUNDLE_DIR="$OUT_ROOT/AIHub.bundle"
MACOS_DIR="$BUNDLE_DIR/Contents/MacOS"
HELPERS_DIR="$BUNDLE_DIR/Contents/Helpers"
BUILD_ARCH="$(uname -m)"
SIGN_IDENTITY="${ONEBOARD_CODESIGN_IDENTITY:--}"
MODULE_CACHE="${ONEBOARD_MODULE_CACHE:-$REPO_DIR/.build-work/swift-module-cache}"

SDK_PATH="$(xcrun --show-sdk-path)"
if [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]; then
    SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi

PROXY_MANIFEST="$PLUGIN_DIR/ProxyRuntime/Cargo.toml"
PROXY_BINARY="$PLUGIN_DIR/ProxyRuntime/target/release/oneboard-ai-proxy"

if [ ! -x "$PROXY_BINARY" ] \
    || [ "$PLUGIN_DIR/ProxyRuntime/Cargo.toml" -nt "$PROXY_BINARY" ] \
    || [ "$PLUGIN_DIR/ProxyRuntime/Cargo.lock" -nt "$PROXY_BINARY" ] \
    || [ "$PLUGIN_DIR/ProxyRuntime/src/main.rs" -nt "$PROXY_BINARY" ]; then
    echo "Building oneboard-ai-proxy (Rust release)..."
    nice -n 10 env -u ONEBOARD_CODESIGN_IDENTITY cargo build -j 4 --release --locked --manifest-path "$PROXY_MANIFEST"
else
    echo "Reusing up-to-date oneboard-ai-proxy binary."
fi

rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$HELPERS_DIR" "$MODULE_CACHE"

cp "$PROXY_BINARY" "$HELPERS_DIR/oneboard-ai-proxy"
chmod +x "$HELPERS_DIR/oneboard-ai-proxy"
strip -x "$HELPERS_DIR/oneboard-ai-proxy" || true

echo "Building AIHub.bundle (${BUILD_ARCH})..."
SWIFT_SOURCES=()
while IFS= read -r f; do
    SWIFT_SOURCES+=("$f")
done < <(find "$PLUGIN_DIR/Sources" -name '*.swift' | sort)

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
    -framework Security \
    -framework WebKit \
    -framework AuthenticationServices \
    -framework UniformTypeIdentifiers \
    -lsqlite3 \
    "$SDK_FILE" \
    "$SQLITE_FILE" \
    "${SWIFT_SOURCES[@]}" \
    -o "$MACOS_DIR/AIHub"

cp "$PLUGIN_DIR/Info.plist" "$BUNDLE_DIR/Contents/Info.plist"
chmod +x "$MACOS_DIR/AIHub"

if [ "$SIGN_IDENTITY" != "-" ]; then
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" \
        -i "com.oneboard.plugin.ai-hub.proxy" \
        -r="designated => identifier \"com.oneboard.plugin.ai-hub.proxy\" and anchor apple generic" \
        "$HELPERS_DIR/oneboard-ai-proxy"
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" \
        -r="designated => identifier \"com.oneboard.plugin.ai-hub\" and anchor apple generic" \
        "$BUNDLE_DIR"
else
    /usr/bin/codesign --force --sign - "$HELPERS_DIR/oneboard-ai-proxy"
    /usr/bin/codesign --force --sign - "$BUNDLE_DIR"
fi

/usr/bin/codesign --verify --deep --strict "$BUNDLE_DIR"
echo "Built & signed: $BUNDLE_DIR"

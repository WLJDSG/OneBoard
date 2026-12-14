#!/bin/bash
set -euo pipefail

# 编译并签名 com.oneboard.plugin.network-capture 原生 .bundle 插件（含代理监护二进制与抓包脚本）
# 用法：
#   bash Plugins/com.oneboard.plugin.network-capture/build.sh [OUTPUT_DIR]

PLUGIN_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$PLUGIN_DIR/../.." && pwd)"
SDK_FILE="$(cd "$PLUGIN_DIR/../_SDK" && pwd)/OneBoardPluginSDK.swift"
OUT_ROOT="${1:-$PLUGIN_DIR}"
BUNDLE_DIR="$OUT_ROOT/NetworkCapture.bundle"
MACOS_DIR="$BUNDLE_DIR/Contents/MacOS"
RESOURCES_DIR="$BUNDLE_DIR/Contents/Resources"
HELPERS_DIR="$BUNDLE_DIR/Contents/Helpers"
BUILD_ARCH="$(uname -m)"
SIGN_IDENTITY="${ONEBOARD_CODESIGN_IDENTITY:--}"
MODULE_CACHE="${ONEBOARD_MODULE_CACHE:-$REPO_DIR/.build-work/swift-module-cache}"

SDK_PATH="$(xcrun --show-sdk-path)"
if [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]; then
    SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi

rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$HELPERS_DIR" "$MODULE_CACHE"

echo "Building NetworkCapture.bundle (${BUILD_ARCH})..."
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
    -framework CryptoKit \
    -framework Foundation \
    -framework ImageIO \
    -framework LocalAuthentication \
    -framework Network \
    -framework Security \
    -framework SwiftUI \
    -framework SystemConfiguration \
    -framework UniformTypeIdentifiers \
    -lsqlite3 \
    "$SDK_FILE" \
    "${SWIFT_SOURCES[@]}" \
    -o "$MACOS_DIR/NetworkCapture"

cp "$PLUGIN_DIR/Info.plist" "$BUNDLE_DIR/Contents/Info.plist"
chmod +x "$MACOS_DIR/NetworkCapture"

# 复制抓包 Python addon 与代理监护可执行文件到插件包内
cp "$PLUGIN_DIR/Runtime/oneboard_capture.py" "$RESOURCES_DIR/oneboard_capture.py"
CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc \
    -O \
    -sdk "$SDK_PATH" \
    -parse-as-library \
    -swift-version 5 \
    -target "${BUILD_ARCH}-apple-macosx15.0" \
    "$PLUGIN_DIR/Runtime/CaptureProxyGuardian.swift" \
    -o "$HELPERS_DIR/oneboard-capture-guardian"
chmod +x "$HELPERS_DIR/oneboard-capture-guardian"

# 优先打包纯 Rust 抓包引擎 oneboard-capture（若已编译或开启 ONEBOARD_BUILD_RUST_CAPTURE=1）
RUST_CAPTURE_BIN=""
if [ -f "$REPO_DIR/CoreRust/target/release/oneboard-capture" ]; then
    RUST_CAPTURE_BIN="$REPO_DIR/CoreRust/target/release/oneboard-capture"
elif [ -f "$REPO_DIR/CoreRust/target/debug/oneboard-capture" ]; then
    RUST_CAPTURE_BIN="$REPO_DIR/CoreRust/target/debug/oneboard-capture"
elif [ "${ONEBOARD_BUILD_RUST_CAPTURE:-0}" = "1" ] && command -v cargo >/dev/null 2>&1; then
    cargo build --release --manifest-path "$REPO_DIR/CoreRust/Cargo.toml" -p oneboard-capture
    RUST_CAPTURE_BIN="$REPO_DIR/CoreRust/target/release/oneboard-capture"
fi
if [ -n "$RUST_CAPTURE_BIN" ] && [ -f "$RUST_CAPTURE_BIN" ]; then
    cp "$RUST_CAPTURE_BIN" "$HELPERS_DIR/oneboard-capture"
    chmod +x "$HELPERS_DIR/oneboard-capture"
fi

# 若本地已缓存 mitmproxy.app 且显式开启 ONEBOARD_BUNDLE_MITMPROXY=1，一并随插件打包作为兼容兜底
CAPTURE_RUNTIME_APP="$REPO_DIR/.build-work/capture-runtime/runtime-${BUILD_ARCH}/mitmproxy.app"
if [ "${ONEBOARD_BUNDLE_MITMPROXY:-0}" = "1" ] && [ -d "$CAPTURE_RUNTIME_APP" ]; then
    ditto "$CAPTURE_RUNTIME_APP" "$OUT_ROOT/mitmproxy.app"
fi

if [ "$SIGN_IDENTITY" != "-" ]; then
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" "$HELPERS_DIR/oneboard-capture-guardian"
    if [ -f "$HELPERS_DIR/oneboard-capture" ]; then
        /usr/bin/codesign --force --sign "$SIGN_IDENTITY" "$HELPERS_DIR/oneboard-capture"
    fi
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" \
        -r="designated => identifier \"com.oneboard.plugin.network-capture\" and anchor apple generic" \
        "$BUNDLE_DIR"
else
    /usr/bin/codesign --force --sign - "$HELPERS_DIR/oneboard-capture-guardian"
    if [ -f "$HELPERS_DIR/oneboard-capture" ]; then
        /usr/bin/codesign --force --sign - "$HELPERS_DIR/oneboard-capture"
    fi
    /usr/bin/codesign --force --sign - "$BUNDLE_DIR"
fi

/usr/bin/codesign --verify --strict "$BUNDLE_DIR"
echo "Built & signed: $BUNDLE_DIR"

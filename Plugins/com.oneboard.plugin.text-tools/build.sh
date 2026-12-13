#!/bin/bash
set -euo pipefail

# 编译并签名 com.oneboard.plugin.text-tools 原生 .bundle 插件（静态链接 OpenSSL libcrypto.a）
# 用法：
#   bash Plugins/com.oneboard.plugin.text-tools/build.sh [OUTPUT_DIR]

PLUGIN_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$PLUGIN_DIR/../.." && pwd)"
SDK_FILE="$(cd "$PLUGIN_DIR/../_SDK" && pwd)/OneBoardPluginSDK.swift"
SQLITE_FILE="$(cd "$PLUGIN_DIR/../_SDK" && pwd)/OneBoardPluginSQLite.swift"
OUT_ROOT="${1:-$PLUGIN_DIR}"
BUNDLE_DIR="$OUT_ROOT/TextTools.bundle"
MACOS_DIR="$BUNDLE_DIR/Contents/MacOS"
BUILD_ARCH="$(uname -m)"
SIGN_IDENTITY="${ONEBOARD_CODESIGN_IDENTITY:--}"
MODULE_CACHE="${ONEBOARD_MODULE_CACHE:-$REPO_DIR/.build-work/swift-module-cache}"
OPENSSL_ROOT="${ONEBOARD_OPENSSL_ROOT:-$REPO_DIR/.build-work/openssl-3.6.3-${BUILD_ARCH}}"

if [ ! -f "$OPENSSL_ROOT/lib/libcrypto.a" ]; then
    bash "$REPO_DIR/script/build_crypto_library.sh"
fi

SDK_PATH="$(xcrun --show-sdk-path)"
if [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]; then
    SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi

rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$MODULE_CACHE"

TMP_OBJ_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ob-crypto-obj-XXXXXX")"
trap 'rm -rf "$TMP_OBJ_DIR"' EXIT

echo "Compiling CryptoBridge.c (${BUILD_ARCH})..."
xcrun clang \
    -O2 \
    -isysroot "$SDK_PATH" \
    -target "${BUILD_ARCH}-apple-macosx15.0" \
    -I"$PLUGIN_DIR/CryptoBridge/include" \
    -I"$OPENSSL_ROOT/include" \
    -c "$PLUGIN_DIR/CryptoBridge/CryptoBridge.c" \
    -o "$TMP_OBJ_DIR/CryptoBridge.o"

echo "Building TextTools.bundle (${BUILD_ARCH})..."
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
    -import-objc-header "$PLUGIN_DIR/CryptoBridge/include/CryptoBridge.h" \
    -I"$PLUGIN_DIR/CryptoBridge/include" \
    -Xcc -I"$OPENSSL_ROOT/include" \
    -Xlinker -bundle \
    -framework AppKit \
    -framework CryptoKit \
    -framework Foundation \
    -framework ImageIO \
    -framework LocalAuthentication \
    -framework SwiftUI \
    -framework UniformTypeIdentifiers \
    -lsqlite3 \
    "$TMP_OBJ_DIR/CryptoBridge.o" \
    "$OPENSSL_ROOT/lib/libcrypto.a" \
    "$SDK_FILE" \
    "$SQLITE_FILE" \
    "${SWIFT_SOURCES[@]}" \
    -o "$MACOS_DIR/TextTools"

cp "$PLUGIN_DIR/Info.plist" "$BUNDLE_DIR/Contents/Info.plist"
chmod +x "$MACOS_DIR/TextTools"

if [ "$SIGN_IDENTITY" != "-" ]; then
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" \
        -r="designated => identifier \"com.oneboard.plugin.text-tools\" and anchor apple generic" \
        "$BUNDLE_DIR"
else
    /usr/bin/codesign --force --sign - "$BUNDLE_DIR"
fi

/usr/bin/codesign --verify --strict "$BUNDLE_DIR"
echo "Built & signed: $BUNDLE_DIR"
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
SIGN_IDENTITY="${ONEBOARD_CODESIGN_IDENTITY:-}"
if [ -z "$SIGN_IDENTITY" ]; then
    INSTALLED_TEAM_ID=""
    if [ -d "/Applications/OneBoard.app" ]; then
        INSTALLED_TEAM_ID="$(/usr/bin/codesign -dv "/Applications/OneBoard.app" 2>&1 | /usr/bin/awk -F= '/^TeamIdentifier=/ && $2 != "not set" && !done { print $2; done=1 }' || true)"
    fi
    CANDIDATE_LINES="$(
        {
            /usr/bin/security find-identity -v -p codesigning | /usr/bin/awk '/Developer ID Application/ { print $2 }'
            /usr/bin/security find-identity -v -p codesigning | /usr/bin/awk '/Apple Development/ { print $2 }'
        } | /usr/bin/awk 'NF && !seen[$0]++'
    )"
    FALLBACK_ID=""
    while IFS= read -r CANDIDATE_ID; do
        [ -n "$CANDIDATE_ID" ] || continue
        PROBE_BIN="$(mktemp "$REPO_DIR/.build-work/tt-sign-probe.XXXXXX" 2>/dev/null || mktemp /tmp/tt-sign-probe.XXXXXX)"
        cp /usr/bin/true "$PROBE_BIN"
        if /usr/bin/codesign --force --sign "$CANDIDATE_ID" "$PROBE_BIN" >/dev/null 2>&1; then
            SPCTL_STATUS="$(/usr/sbin/spctl --assess --type execute -vv "$PROBE_BIN" 2>&1 || true)"
            if ! printf '%s\n' "$SPCTL_STATUS" | /usr/bin/grep -qE 'CSSMERR_TP_CERT_REVOKED|CSSMERR_TP_CERT_EXPIRED'; then
                CANDIDATE_TEAM="$(/usr/bin/codesign -dv "$PROBE_BIN" 2>&1 | /usr/bin/awk -F= '/^TeamIdentifier=/ && $2 != "not set" && !done { print $2; done=1 }' || true)"
                if [ -n "$INSTALLED_TEAM_ID" ] && [ "$CANDIDATE_TEAM" = "$INSTALLED_TEAM_ID" ]; then
                    SIGN_IDENTITY="$CANDIDATE_ID"
                    rm -f "$PROBE_BIN"
                    break
                fi
                if [ -z "$FALLBACK_ID" ]; then
                    FALLBACK_ID="$CANDIDATE_ID"
                fi
            fi
        fi
        rm -f "$PROBE_BIN"
    done <<EOF
$CANDIDATE_LINES
EOF
    if [ -z "$SIGN_IDENTITY" ]; then
        SIGN_IDENTITY="${FALLBACK_ID:--}"
    fi
fi
MODULE_CACHE="${ONEBOARD_MODULE_CACHE:-$REPO_DIR/.build-work/swift-module-cache}"
OPENSSL_ROOT="${ONEBOARD_OPENSSL_ROOT:-$REPO_DIR/.build-work/openssl-3.6.3-${BUILD_ARCH}}"

if [ ! -f "$OPENSSL_ROOT/lib/libcrypto.a" ]; then
    bash "$REPO_DIR/script/build_crypto_library.sh" "${2:-}"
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

swift_flags=(-O)
if [[ "${2:-}" == "--store-probe" ]]; then swift_flags=(-Onone -j 4 -DONEBOARD_MAC_APP_STORE); fi
CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc "${swift_flags[@]}" \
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

if [[ "${2:-}" == "--store-probe" ]]; then
    mkdir -p "$BUNDLE_DIR/Contents/Resources"
    cp "$REPO_DIR/.build-work/openssl-source-3.6.3-$BUILD_ARCH/openssl-3.6.3/LICENSE.txt" "$BUNDLE_DIR/Contents/Resources/OpenSSL-LICENSE.txt"
fi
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
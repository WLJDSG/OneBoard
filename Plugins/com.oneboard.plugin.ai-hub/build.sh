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
        PROBE_BIN="$(mktemp "$REPO_DIR/.build-work/aihub-sign-probe.XXXXXX" 2>/dev/null || mktemp /tmp/aihub-sign-probe.XXXXXX)"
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

SDK_PATH="$(xcrun --show-sdk-path)"
if [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]; then
    SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi

if [ -f "$REPO_DIR/CoreRust/engines/oneboard-proxy/Cargo.toml" ]; then
    PROXY_DIR="$REPO_DIR/CoreRust/engines/oneboard-proxy"
else
    PROXY_DIR="$PLUGIN_DIR/ProxyRuntime"
fi
if [[ "${2:-}" != "--store-probe" ]]; then
PROXY_MANIFEST="$PROXY_DIR/Cargo.toml"
PROXY_BINARY="$PROXY_DIR/target/release/oneboard-ai-proxy"

if [ ! -x "$PROXY_BINARY" ] \
    || [ "$PROXY_DIR/Cargo.toml" -nt "$PROXY_BINARY" ] \
    || [ "$PROXY_DIR/Cargo.lock" -nt "$PROXY_BINARY" ] \
    || [ "$PROXY_DIR/src/main.rs" -nt "$PROXY_BINARY" ]; then
    echo "Building oneboard-ai-proxy (Rust release) from $PROXY_DIR..."
    nice -n 10 env -u ONEBOARD_CODESIGN_IDENTITY cargo build -j 4 --release --locked --manifest-path "$PROXY_MANIFEST"
else
    echo "Reusing up-to-date oneboard-ai-proxy binary."
fi

fi
rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$HELPERS_DIR" "$MODULE_CACHE"

if [[ "${2:-}" != "--store-probe" ]]; then
cp "$PROXY_BINARY" "$HELPERS_DIR/oneboard-ai-proxy"
chmod +x "$HELPERS_DIR/oneboard-ai-proxy"
strip -x "$HELPERS_DIR/oneboard-ai-proxy" || true

fi
echo "Building AIHub.bundle (${BUILD_ARCH})..."
SWIFT_SOURCES=()
while IFS= read -r f; do
    SWIFT_SOURCES+=("$f")
done < <(find "$PLUGIN_DIR/Sources" -name '*.swift' | sort)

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
if [[ "${2:-}" == "--store-probe" ]]; then exit 0; fi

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

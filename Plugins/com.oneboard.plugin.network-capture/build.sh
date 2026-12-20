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
        PROBE_BIN="$(mktemp "$REPO_DIR/.build-work/nc-sign-probe.XXXXXX" 2>/dev/null || mktemp /tmp/nc-sign-probe.XXXXXX)"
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

rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$HELPERS_DIR" "$MODULE_CACHE"

echo "Building NetworkCapture.bundle (${BUILD_ARCH})..."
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
if [[ "${2:-}" == "--store-probe" ]]; then
    exit 0
fi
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

#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT_DIR="$ROOT_DIR/OneBoard"
BUILD_DIR="$ROOT_DIR/.build-work"
mkdir -p "$BUILD_DIR"
touch "$BUILD_DIR/.metadata_never_index"

if [ "${ONEBOARD_BUILD_LOCK_HELD:-0}" != "1" ]; then
    LOCK_DIR="$BUILD_DIR/.build.lock"
    if ! mkdir "$LOCK_DIR" 2>/dev/null; then
        LOCK_PID=""
        [ -f "$LOCK_DIR/pid" ] && LOCK_PID="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
        if [ -n "$LOCK_PID" ] && kill -0 "$LOCK_PID" 2>/dev/null; then
            echo "Error: another OneBoard build/package is already running (PID $LOCK_PID). Wait for it to finish instead of running concurrent builds." >&2
            exit 1
        fi
        rm -rf "$LOCK_DIR"
        if ! mkdir "$LOCK_DIR" 2>/dev/null; then
            echo "Error: failed to acquire build lock at $LOCK_DIR." >&2
            exit 1
        fi
    fi
    echo "$$" > "$LOCK_DIR/pid"
    trap 'rm -rf "$LOCK_DIR"' EXIT
fi

DEFAULT_JOBS="$(( $(sysctl -n hw.ncpu 2>/dev/null || echo 8) / 2 ))"
[ "$DEFAULT_JOBS" -ge 1 ] || DEFAULT_JOBS=1
BUILD_JOBS="${ONEBOARD_BUILD_JOBS:-$DEFAULT_JOBS}"
BUILD_NICE="${ONEBOARD_BUILD_NICE:-10}"
# 开发快速通道（仅本地看效果）：debug 编译 + 复用已有 app 骨架，
# 跳过重复的运行时校验、大文件拷贝与 strip。正式打包不设这两个变量。
BUILD_CONFIG="${ONEBOARD_BUILD_CONFIG:-release}"
DEV_FAST="${ONEBOARD_DEV_FAST:-0}"
SLIM_BUNDLE="${ONEBOARD_SLIM_BUNDLE:-0}"
PYTHON_BIN="$(command -v python3 2>/dev/null || true)"
if [ -z "$PYTHON_BIN" ] || ! "$PYTHON_BIN" -V >/dev/null 2>&1; then
    PYTHON_BIN="/usr/bin/python3"
fi
if [ "$DEV_FAST" = "1" ]; then
    echo "Development fast build: config=$BUILD_CONFIG, reusing app skeleton when present."
fi
if [ "$SLIM_BUNDLE" = "1" ]; then
    echo "Slim microkernel bundle enabled (ONEBOARD_SLIM_BUNDLE=1): offloading capture runtime to standalone plugin bundle."
fi

APP_DIR="${ONEBOARD_APP_DIR:-$BUILD_DIR/OneBoard.app}"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
LOGIN_ITEMS_DIR="$CONTENTS_DIR/Library/LoginItems"
HELPERS_DIR="$CONTENTS_DIR/Helpers"
PROXY_MANIFEST="$ROOT_DIR/OneBoard/Modules/AIModels/ProxyRuntime/Cargo.toml"
PROXY_BINARY="$ROOT_DIR/OneBoard/Modules/AIModels/ProxyRuntime/target/release/oneboard-ai-proxy"

bash "$ROOT_DIR/script/build_crypto_library.sh"
if [ "$SLIM_BUNDLE" != "1" ]; then
    ONEBOARD_SKIP_CAPTURE_VERIFY="$([ "$DEV_FAST" = "1" ] && echo 1 || echo 0)" \
        bash "$ROOT_DIR/script/build_capture_runtime.sh"
fi

echo "Building embedded AI proxy..."
if [ ! -x "$PROXY_BINARY" ] \
    || [ "$PROXY_MANIFEST" -nt "$PROXY_BINARY" ] \
    || [ "$ROOT_DIR/OneBoard/Modules/AIModels/ProxyRuntime/Cargo.lock" -nt "$PROXY_BINARY" ] \
    || [ "$ROOT_DIR/OneBoard/Modules/AIModels/ProxyRuntime/src/main.rs" -nt "$PROXY_BINARY" ]; then
    nice -n "$BUILD_NICE" env -u ONEBOARD_CODESIGN_IDENTITY cargo build -j "$BUILD_JOBS" --release --locked --manifest-path "$PROXY_MANIFEST"
else
    echo "Using current embedded AI proxy binary."
fi

cd "$PROJECT_DIR"
# 缓存放在项目内：/private/tmp 会被系统按未访问时间清理，清理后要重建 600M+ 的预编译模块。
: "${ONEBOARD_BUILD_HOME:=$BUILD_DIR/build-home}"
: "${ONEBOARD_MODULE_CACHE:=$BUILD_DIR/swift-module-cache}"
mkdir -p "$ONEBOARD_BUILD_HOME" "$ONEBOARD_MODULE_CACHE"

# 仅当任一输入比产物新时才重编扩展；源文件没变时只做复制、改 ID 与签名。
needs_rebuild() {
    local product="$1"
    shift
    [ -f "$product" ] || return 0
    local input
    for input in "$@"; do
        [ -e "$input" ] || return 0
        if [ "$input" -nt "$product" ]; then
            return 0
        fi
    done
    return 1
}
extract_team_id() {
    local target="$1"
    local info
    info="$(/usr/bin/codesign -dv "$target" 2>&1 || true)"
    /usr/bin/awk -F= '/^TeamIdentifier=/ && $2 != "not set" && !done { print $2; done=1 }' <<<"$info"
}

has_apple_root_ca() {
    local target="$1"
    local info
    info="$(/usr/bin/codesign -dvvv "$target" 2>&1 || true)"
    /usr/bin/grep -Fxq 'Authority=Apple Root CA' <<<"$info"
}

codesign_with_stable_dr() {
    local target="$1"
    local bundle_id="$2"
    local entitlements="${3:-}"
    local args=(--force --sign "$ONEBOARD_CODESIGN_IDENTITY")
    if [ -n "$entitlements" ]; then
        args+=(--entitlements "$entitlements")
    fi
    if [ -n "${ONEBOARD_SIGNING_TEAM_ID:-}" ] && [ -n "$bundle_id" ]; then
        args+=("-r=designated => identifier \"${bundle_id}\" and anchor apple generic and certificate leaf[subject.OU] = \"${ONEBOARD_SIGNING_TEAM_ID}\"")
    fi
    /usr/bin/codesign "${args[@]}" "$target"
}

mkdir -p "$BUILD_DIR"
if [ -z "${ONEBOARD_CODESIGN_IDENTITY:-}" ]; then
    INSTALLED_TEAM_ID=""
    if [ -z "${ONEBOARD_BUNDLE_ID_SUFFIX:-}" ] && [ -d "/Applications/OneBoard.app" ]; then
        INSTALLED_TEAM_ID="$(extract_team_id "/Applications/OneBoard.app")"
    fi

    ALL_IDENTITIES="$(/usr/bin/security find-identity -v -p codesigning)"
    CANDIDATE_LINES="$(
        {
            printf '%s\n' "$ALL_IDENTITIES" | /usr/bin/awk '/Developer ID Application/ { print $2 }'
            printf '%s\n' "$ALL_IDENTITIES" | /usr/bin/awk '/Apple Development/ { print $2 }'
        } | /usr/bin/awk 'NF && !seen[$0]++'
    )"

    FALLBACK_VALID_ID=""
    FALLBACK_VALID_TEAM=""
    while IFS= read -r CANDIDATE_ID; do
        [ -n "$CANDIDATE_ID" ] || continue
        CERT_PROBE="$(mktemp "$BUILD_DIR/codesign-probe.XXXXXX")"
        cp /usr/bin/true "$CERT_PROBE"
        if /usr/bin/codesign --force --sign "$CANDIDATE_ID" "$CERT_PROBE" >/dev/null 2>&1; then
            SPCTL_STATUS="$(/usr/sbin/spctl --assess --type execute -vv "$CERT_PROBE" 2>&1 || true)"
            if printf '%s\n' "$SPCTL_STATUS" | /usr/bin/grep -qE 'CSSMERR_TP_CERT_REVOKED|CSSMERR_TP_CERT_EXPIRED'; then
                echo "Warning: skipping revoked/expired codesigning identity $CANDIDATE_ID ($SPCTL_STATUS)" >&2
            else
                CANDIDATE_TEAM="$(extract_team_id "$CERT_PROBE")"
                if [ -n "$INSTALLED_TEAM_ID" ] && [ "$CANDIDATE_TEAM" = "$INSTALLED_TEAM_ID" ]; then
                    ONEBOARD_CODESIGN_IDENTITY="$CANDIDATE_ID"
                    rm -f "$CERT_PROBE"
                    break
                fi
                if [ -z "$FALLBACK_VALID_ID" ]; then
                    FALLBACK_VALID_ID="$CANDIDATE_ID"
                    FALLBACK_VALID_TEAM="$CANDIDATE_TEAM"
                fi
            fi
        fi
        rm -f "$CERT_PROBE"
    done <<EOF
$CANDIDATE_LINES
EOF

    if [ -z "${ONEBOARD_CODESIGN_IDENTITY:-}" ] && [ -n "$FALLBACK_VALID_ID" ]; then
        if [ -n "$INSTALLED_TEAM_ID" ] && [ "$FALLBACK_VALID_TEAM" != "$INSTALLED_TEAM_ID" ]; then
            echo "Warning: installed /Applications/OneBoard.app uses Team ID '$INSTALLED_TEAM_ID', but no matching certificate was found; using Team ID '$FALLBACK_VALID_TEAM' instead (existing macOS permissions may prompt once after update)." >&2
        fi
        ONEBOARD_CODESIGN_IDENTITY="$FALLBACK_VALID_ID"
    fi

    if [ -z "${ONEBOARD_CODESIGN_IDENTITY:-}" ]; then
        if [ -n "${ONEBOARD_BUNDLE_ID_SUFFIX:-}" ] || [ "${ONEBOARD_ALLOW_ADHOC_SIGN:-0}" = "1" ]; then
            echo "Warning: no valid Apple signing certificate found; falling back to ad-hoc ('-') signing. Ad-hoc signing changes cdhash on every rebuild and invalidates macOS permissions." >&2
            ONEBOARD_CODESIGN_IDENTITY="-"
        else
            echo "Error: no valid Apple Developer / Developer ID signing certificate found for canonical com.oneboard.mac build. Ad-hoc signing changes cdhash on every build and forces macOS TCC re-authorization on every update. Install/create a valid Apple signing certificate in Keychain, or set ONEBOARD_ALLOW_ADHOC_SIGN=1 only for throwaway local testing." >&2
            exit 1
        fi
    fi
fi

export ONEBOARD_SIGNING_TEAM_ID=""
if [ "$ONEBOARD_CODESIGN_IDENTITY" != "-" ]; then
    CERT_PROBE="$(mktemp "$BUILD_DIR/codesign-probe.XXXXXX")"
    cp /usr/bin/true "$CERT_PROBE"
    if ! /usr/bin/codesign --force --sign "$ONEBOARD_CODESIGN_IDENTITY" "$CERT_PROBE" >/dev/null 2>&1; then
        rm -f "$CERT_PROBE"
        echo "Error: failed to sign probe binary with identity '$ONEBOARD_CODESIGN_IDENTITY'." >&2
        exit 1
    fi
    SPCTL_STATUS="$(/usr/sbin/spctl --assess --type execute -vv "$CERT_PROBE" 2>&1 || true)"
    if printf '%s\n' "$SPCTL_STATUS" | /usr/bin/grep -qE 'CSSMERR_TP_CERT_REVOKED|CSSMERR_TP_CERT_EXPIRED'; then
        rm -f "$CERT_PROBE"
        echo "Error: selected codesigning identity '$ONEBOARD_CODESIGN_IDENTITY' is revoked or expired ($SPCTL_STATUS)." >&2
        exit 1
    fi
    if has_apple_root_ca "$CERT_PROBE"; then
        RESOLVED_TEAM_ID="$(extract_team_id "$CERT_PROBE")"
        if [ -n "$RESOLVED_TEAM_ID" ]; then
            export ONEBOARD_SIGNING_TEAM_ID="$RESOLVED_TEAM_ID"
        fi
    fi
    rm -f "$CERT_PROBE"
fi
nice -n "$BUILD_NICE" env \
    HOME="$ONEBOARD_BUILD_HOME" \
    CLANG_MODULE_CACHE_PATH="$ONEBOARD_MODULE_CACHE" \
    swift build -c "$BUILD_CONFIG" -j "$BUILD_JOBS" --disable-sandbox
[ -d "$PROJECT_DIR/.build" ] && touch "$PROJECT_DIR/.build/.metadata_never_index"
SWIFTPM_BIN_DIR="$(env HOME="$ONEBOARD_BUILD_HOME" CLANG_MODULE_CACHE_PATH="$ONEBOARD_MODULE_CACHE" \
    swift build -c "$BUILD_CONFIG" --disable-sandbox --show-bin-path)"
[ -x "$SWIFTPM_BIN_DIR/OneBoard" ] || { echo "Missing SwiftPM executable: $SWIFTPM_BIN_DIR/OneBoard" >&2; exit 1; }

if [ "$DEV_FAST" = "1" ] && [ -d "$MACOS_DIR" ]; then
    echo "Reusing existing app skeleton at $APP_DIR (development fast build)."
else
    # 重建前先注销旧临时包的 PlugInKit 与 LaunchServices 登记，防止系统设置出现重复扩展条目。
    if [ -d "$APP_DIR" ]; then
        for plugin in "$APP_DIR"/Contents/PlugIns/*.appex; do
            [ -d "$plugin" ] && /usr/bin/pluginkit -r "$plugin" >/dev/null 2>&1 || true
        done
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP_DIR" >/dev/null 2>&1 || true
        rm -rf "$APP_DIR"
    fi
fi
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$HELPERS_DIR"

cp "$SWIFTPM_BIN_DIR/OneBoard" "$MACOS_DIR/OneBoard"
# Swift Build 的 Bundle.module 只在应用内查找资源，不能依赖开发目录。
"$PYTHON_BIN" "$ROOT_DIR/script/bundle_resources.py" "$SWIFTPM_BIN_DIR" "$APP_DIR"
cp "Resources/PrivacyInfo.xcprivacy" "$RESOURCES_DIR/PrivacyInfo.xcprivacy"
chmod +x "$MACOS_DIR/OneBoard"
# debug 二进制保留符号便于定位问题；release 交付前仍 strip。
[ "$DEV_FAST" = "1" ] || strip -x "$MACOS_DIR/OneBoard"
cp "$PROXY_BINARY" "$HELPERS_DIR/oneboard-ai-proxy"
chmod +x "$HELPERS_DIR/oneboard-ai-proxy"
[ "$DEV_FAST" = "1" ] || strip -x "$HELPERS_DIR/oneboard-ai-proxy"
cp "$ROOT_DIR/LICENSE" "$RESOURCES_DIR/OneBoard-LICENSE.txt"
# Preserve the complete upstream signed runtime and its embedded dependency licenses.
CAPTURE_RUNTIME_APP="$ROOT_DIR/.build-work/capture-runtime/runtime-$(uname -m)/mitmproxy.app"
if [ "$SLIM_BUNDLE" = "1" ]; then
    CAPTURE_PLUGIN_OUT="$BUILD_DIR/plugins/com.oneboard.plugin.network-capture"
    mkdir -p "$CAPTURE_PLUGIN_OUT"
    cp "$ROOT_DIR/OneBoard/Modules/NetworkCapture/Runtime/oneboard_capture.py" "$CAPTURE_PLUGIN_OUT/oneboard_capture.py"
    if [ -d "$CAPTURE_RUNTIME_APP" ]; then
        ditto "$CAPTURE_RUNTIME_APP" "$CAPTURE_PLUGIN_OUT/mitmproxy.app"
    fi
    cat > "$CAPTURE_PLUGIN_OUT/manifest.json" <<'MANIFEST'
{
  "id": "com.oneboard.plugin.network-capture",
  "name": "网络抓包引擎",
  "version": "1.0.0",
  "kind": "helper",
  "entry": "oneboard_capture.py",
  "category": "developer",
  "permissions": ["network"]
}
MANIFEST
    CAPTURE_PLUGIN_ZIP="$BUILD_DIR/plugins/com.oneboard.plugin.network-capture.zip"
    rm -f "$CAPTURE_PLUGIN_ZIP"
    ditto -c -k --sequesterRsrc --keepParent "$CAPTURE_PLUGIN_OUT" "$CAPTURE_PLUGIN_ZIP"
    CAPTURE_SHA256="$(/usr/bin/shasum -a 256 "$CAPTURE_PLUGIN_ZIP" | /usr/bin/awk '{ print $1 }')"
    CAPTURE_SIZE="$(du -sh "$CAPTURE_PLUGIN_ZIP" | /usr/bin/awk '{ print $1 }')"
    cat > "$BUILD_DIR/plugins/index.fragment.json" <<EOF
{
  "id": "com.oneboard.plugin.network-capture",
  "name": "网络抓包引擎",
  "version": "1.0.0",
  "kind": "helper",
  "category": "developer",
  "sizeLabel": "${CAPTURE_SIZE}",
  "sha256": "${CAPTURE_SHA256}"
}
EOF
    echo "Offloaded NetworkCapture runtime to $CAPTURE_PLUGIN_OUT (zip=${CAPTURE_SIZE}, sha256=${CAPTURE_SHA256})."
else
    if [ "$DEV_FAST" = "1" ] && [ -d "$HELPERS_DIR/mitmproxy.app" ]; then
        echo "Reusing embedded mitmproxy runtime (development fast build)."
    else
        ditto "$CAPTURE_RUNTIME_APP" "$HELPERS_DIR/mitmproxy.app"
    fi
    mkdir -p "$RESOURCES_DIR/Capture"
    cp "$ROOT_DIR/OneBoard/Modules/NetworkCapture/Runtime/oneboard_capture.py" "$RESOURCES_DIR/Capture/oneboard_capture.py"
    GUARDIAN_SOURCES=("$ROOT_DIR/OneBoard/Modules/NetworkCapture/Runtime/CaptureProxyGuardian.swift")
    if needs_rebuild "$HELPERS_DIR/oneboard-capture-guardian" "${GUARDIAN_SOURCES[@]}"; then
        xcrun swiftc -O -parse-as-library "${GUARDIAN_SOURCES[0]}" -o "$HELPERS_DIR/oneboard-capture-guardian"
    else
        echo "Capture guardian binary is up to date; skipping compile."
    fi
    [ "$DEV_FAST" = "1" ] || strip -x "$HELPERS_DIR/oneboard-capture-guardian"
fi

# --- Finder Sync Extension ---
echo "Building Finder Sync Extension..."
FINDER_SYNC_BINARY="$BUILD_DIR/OneBoardFinderSync"
BUILD_ARCH="$(uname -m)"
FINDER_SYNC_SOURCES=(
    "FinderSync/FinderSyncController.swift"
    "Shared/FileIntegration/FinderFileCreation.swift"
    "FinderSync/Info.plist"
)
if needs_rebuild "$FINDER_SYNC_BINARY" "${FINDER_SYNC_SOURCES[@]}"; then
    CLANG_MODULE_CACHE_PATH="$ONEBOARD_MODULE_CACHE" xcrun swiftc \
        -O \
        -parse-as-library \
        -target "${BUILD_ARCH}-apple-macosx14.0" \
        "${FINDER_SYNC_SOURCES[0]}" \
        "${FINDER_SYNC_SOURCES[1]}" \
        -framework Cocoa \
        -framework FinderSync \
        -Xlinker -e \
        -Xlinker _NSExtensionMain \
        -o "$FINDER_SYNC_BINARY"
else
    echo "Finder Sync Extension binary is up to date; skipping compile."
fi

PLUGINS_DIR="$CONTENTS_DIR/PlugIns"
EXTENSION_DIR="$PLUGINS_DIR/OneBoardFinderSync.appex"
mkdir -p "$EXTENSION_DIR/Contents/MacOS" "$EXTENSION_DIR/Contents/Resources"

cp "$FINDER_SYNC_BINARY" "$EXTENSION_DIR/Contents/MacOS/OneBoardFinderSync"
chmod +x "$EXTENSION_DIR/Contents/MacOS/OneBoardFinderSync"
strip -x "$EXTENSION_DIR/Contents/MacOS/OneBoardFinderSync"
cp "FinderSync/Info.plist" "$EXTENSION_DIR/Contents/Info.plist"

# 处理扩展 Info.plist 中的 Bundle ID（应用开发模式后缀）
if [ -n "${ONEBOARD_BUNDLE_ID_SUFFIX:-}" ]; then
    EXTENSION_CURRENT_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$EXTENSION_DIR/Contents/Info.plist")"
    EXTENSION_NEW_ID="${EXTENSION_CURRENT_ID}${ONEBOARD_BUNDLE_ID_SUFFIX}"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier ${EXTENSION_NEW_ID}" "$EXTENSION_DIR/Contents/Info.plist"
fi

# 验证扩展结构
if [ ! -f "$EXTENSION_DIR/Contents/MacOS/OneBoardFinderSync" ]; then
    echo "ERROR: Finder Sync Extension binary missing!" >&2
    exit 1
fi
echo "Finder Sync Extension bundled at $EXTENSION_DIR"

echo "Building WidgetKit Extension..."
WIDGETS_BINARY="$BUILD_DIR/OneBoardWidgets"
WIDGETS_SOURCES=(
    "Widgets/OneBoardWidgetBundle.swift"
    "Shared/Widgets/WidgetSharedSnapshot.swift"
    "Widgets/Info.plist"
)
if needs_rebuild "$WIDGETS_BINARY" "${WIDGETS_SOURCES[@]}"; then
    CLANG_MODULE_CACHE_PATH="$ONEBOARD_MODULE_CACHE" xcrun swiftc \
        -O \
        -parse-as-library \
        -target "${BUILD_ARCH}-apple-macosx15.0" \
        -application-extension \
        "${WIDGETS_SOURCES[0]}" \
        "${WIDGETS_SOURCES[1]}" \
        -framework WidgetKit \
        -framework SwiftUI \
        -framework AppKit \
        -Xlinker -e \
        -Xlinker _NSExtensionMain \
        -o "$WIDGETS_BINARY"
else
    echo "WidgetKit Extension binary is up to date; skipping compile."
fi

WIDGETS_EXTENSION_DIR="$PLUGINS_DIR/OneBoardWidgets.appex"
mkdir -p "$WIDGETS_EXTENSION_DIR/Contents/MacOS" "$WIDGETS_EXTENSION_DIR/Contents/Resources"
cp "$WIDGETS_BINARY" "$WIDGETS_EXTENSION_DIR/Contents/MacOS/OneBoardWidgets"
chmod +x "$WIDGETS_EXTENSION_DIR/Contents/MacOS/OneBoardWidgets"
strip -x "$WIDGETS_EXTENSION_DIR/Contents/MacOS/OneBoardWidgets"
cp "Widgets/Info.plist" "$WIDGETS_EXTENSION_DIR/Contents/Info.plist"

if [ -n "${ONEBOARD_BUNDLE_ID_SUFFIX:-}" ]; then
    WIDGETS_CURRENT_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$WIDGETS_EXTENSION_DIR/Contents/Info.plist")"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier ${WIDGETS_CURRENT_ID}${ONEBOARD_BUNDLE_ID_SUFFIX}" "$WIDGETS_EXTENSION_DIR/Contents/Info.plist"
fi
echo "WidgetKit Extension bundled at $WIDGETS_EXTENSION_DIR"

sed 's/$(EXECUTABLE_NAME)/OneBoard/g' "Resources/Info.plist" > "$CONTENTS_DIR/Info.plist"
printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

if [ "${ONEBOARD_ENABLE_ICLOUD_SYNC:-0}" = "1" ]; then
    APP_ENTITLEMENTS="Resources/OneBoard.entitlements"
    /usr/libexec/PlistBuddy -c "Add :OneBoardCloudSyncAvailable bool true" "$CONTENTS_DIR/Info.plist"
else
    APP_ENTITLEMENTS="Resources/OneBoard.local.entitlements"
    /usr/libexec/PlistBuddy -c "Add :OneBoardCloudSyncAvailable bool false" "$CONTENTS_DIR/Info.plist"
    echo "iCloud sync signing is disabled for this local package."
fi

if [ -f "Resources/AppIcon.icns" ]; then
    cp "Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
elif [ -f "$BUILD_DIR/AppIcon.icns" ]; then
    cp "$BUILD_DIR/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

# 开发模式：通过环境变量追加后缀，避免污染正式 Bundle ID
# 开发 ID 可轮换；当 macOS 记住某个状态项的隐藏状态时，切换到新后缀。
# 示例：ONEBOARD_BUNDLE_ID_SUFFIX=.dev2 → com.oneboard.mac.dev2
if [ -n "${ONEBOARD_BUNDLE_ID_SUFFIX:-}" ]; then
    CURRENT_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$CONTENTS_DIR/Info.plist")"
    NEW_ID="${CURRENT_ID}${ONEBOARD_BUNDLE_ID_SUFFIX}"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier ${NEW_ID}" "$CONTENTS_DIR/Info.plist"
    echo "🔧 Bundle ID = $NEW_ID (suffix=${ONEBOARD_BUNDLE_ID_SUFFIX})"
fi

mkdir -p "$LOGIN_ITEMS_DIR"
HELPER_ZIP="$PROJECT_DIR/.build/checkouts/LaunchAtLogin/Sources/LaunchAtLogin/LaunchAtLoginHelper.zip"
HELPER_APP="$LOGIN_ITEMS_DIR/LaunchAtLoginHelper.app"
APP_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$CONTENTS_DIR/Info.plist")"

if [ "$DEV_FAST" = "1" ] && [ -d "$HELPER_APP" ]; then
    echo "Reusing LaunchAtLogin helper (development fast build)."
elif [ -f "$HELPER_ZIP" ]; then
    rm -rf "$HELPER_APP"
    unzip -q "$HELPER_ZIP" -d "$LOGIN_ITEMS_DIR"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier ${APP_BUNDLE_ID}-LaunchAtLoginHelper" "$HELPER_APP/Contents/Info.plist"
else
    echo "Missing LaunchAtLogin helper zip: $HELPER_ZIP" >&2
    exit 1
fi

bash "$ROOT_DIR/script/build_folder_preview.sh" "$APP_DIR" "$ONEBOARD_CODESIGN_IDENTITY"

# 同步全部嵌套扩展版本号与主应用一致，避免 PlugInKit 按旧版本号缓存重复条目。
for KEY in CFBundleVersion CFBundleShortVersionString; do
    VALUE="$(/usr/libexec/PlistBuddy -c "Print :$KEY" "$CONTENTS_DIR/Info.plist")"
    for EXT_PLIST in "$EXTENSION_DIR/Contents/Info.plist" "$WIDGETS_EXTENSION_DIR/Contents/Info.plist"; do
        [ -f "$EXT_PLIST" ] && /usr/libexec/PlistBuddy -c "Set :$KEY $VALUE" "$EXT_PLIST"
    done
done

echo "Signing with identity: $ONEBOARD_CODESIGN_IDENTITY (Team ID: ${ONEBOARD_SIGNING_TEAM_ID:-ad-hoc})"
# 先签名扩展（必须在主应用之前）
if [ -d "$EXTENSION_DIR" ]; then
    EXTENSION_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$EXTENSION_DIR/Contents/Info.plist")"
    codesign_with_stable_dr "$EXTENSION_DIR" "$EXTENSION_BUNDLE_ID" "FinderSync/OneBoardFinderSync.entitlements"
fi
if [ -d "$WIDGETS_EXTENSION_DIR" ]; then
    WIDGETS_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$WIDGETS_EXTENSION_DIR/Contents/Info.plist")"
    codesign_with_stable_dr "$WIDGETS_EXTENSION_DIR" "$WIDGETS_BUNDLE_ID" "Widgets/OneBoardWidgets.entitlements"
fi
codesign_with_stable_dr "$HELPER_APP" "${APP_BUNDLE_ID}-LaunchAtLoginHelper"
/usr/bin/codesign --force --sign "$ONEBOARD_CODESIGN_IDENTITY" "$HELPERS_DIR/oneboard-ai-proxy"
if [ -f "$HELPERS_DIR/oneboard-capture-guardian" ]; then
    /usr/bin/codesign --force --sign "$ONEBOARD_CODESIGN_IDENTITY" "$HELPERS_DIR/oneboard-capture-guardian"
fi
# 嵌套扩展已经按各自 entitlement 签名；这里不能使用 --deep 重签，
# 否则会剥掉 Finder 扩展的 app-sandbox entitlement，导致 PlugInKit 拒绝加载。
codesign_with_stable_dr "$APP_DIR" "$APP_BUNDLE_ID" "$APP_ENTITLEMENTS"

echo "Validating app bundle..."
if [ "$DEV_FAST" = "1" ]; then
    # 嵌套运行时未重签，--deep 会白扫 139MB；开发模式只校验主包与扩展。
    /usr/bin/codesign --verify --strict "$APP_DIR"
    [ -d "$EXTENSION_DIR" ] && /usr/bin/codesign --verify --strict "$EXTENSION_DIR"
    [ -d "$WIDGETS_EXTENSION_DIR" ] && /usr/bin/codesign --verify --strict "$WIDGETS_EXTENSION_DIR"
else
    /usr/bin/codesign --verify --deep --strict "$APP_DIR"
fi
echo "Main bundle id: $APP_BUNDLE_ID"
echo "Helper bundle id: $(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$HELPER_APP/Contents/Info.plist")"
echo "Team ID: ${ONEBOARD_SIGNING_TEAM_ID:-ad-hoc}"
/usr/bin/codesign -d -r - "$APP_DIR" 2>/dev/null | /usr/bin/grep '^designated =>' || true

echo "Built $APP_DIR"

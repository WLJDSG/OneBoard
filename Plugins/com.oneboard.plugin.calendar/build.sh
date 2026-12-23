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
export MACOSX_DEPLOYMENT_TARGET=15.0
source "$PLUGIN_DIR/../_SDK/resolve_codesign_identity.sh"
SIGN_IDENTITY="$(oneboard_resolve_codesign_identity "$REPO_DIR")"
MODULE_CACHE="${ONEBOARD_MODULE_CACHE:-$REPO_DIR/.build-work/swift-module-cache}"

SDK_PATH="$(xcrun --show-sdk-path)"
if [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]; then
    SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi

rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$MODULE_CACHE"

TMP_MOD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ob-lunar-XXXXXX")"
trap 'rm -rf "$TMP_MOD_DIR"' EXIT

WEATHER_LIB="$TMP_MOD_DIR/liboneboard_weather.a"
bash "$PLUGIN_DIR/weather-cargo.sh" build "$WEATHER_LIB"

# The final bundle alone can claim macOS 15 even with newer objects in an archive.
check_deployment() {
    xcrun otool -l "$1" | awk -v target="$MACOSX_DEPLOYMENT_TARGET" -v mode="$2" '
        /[.]o\):$/ { objects++; member=$0 }
        $1 == "cmd" { legacy=($2=="LC_VERSION_MIN_MACOSX") }
        $1 == "minos" || (legacy && $1=="version") {
            versions++
            split($2, v, ".")
            if (v[1]+0 > int(target) || (v[1]+0 == int(target) && (v[2]+0 || v[3]+0)) ||
                (mode=="bundle" && $2 != target)) {
                if (!bad++) print "Invalid macOS deployment target", $2, member > "/dev/stderr"
            }
        }
        END {
            if (!versions || bad || (mode=="archive" && objects!=versions)) exit 1
            print "Verified macOS", target, mode, "deployment records:", versions
        }'
}
check_deployment "$WEATHER_LIB" archive

echo "Building LunarSwift module (${BUILD_ARCH})..."
LUNAR_SOURCES=()
while IFS= read -r f; do
    LUNAR_SOURCES+=("$f")
done < <(find "$PLUGIN_DIR/Vendor/LunarSwift" -name '*.swift' | sort)

CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc \
    -O -j 4 \
    -sdk "$SDK_PATH" \
    -parse-as-library \
    -swift-version 5 \
    -target "${BUILD_ARCH}-apple-macosx${MACOSX_DEPLOYMENT_TARGET}" \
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
    -O -j 4 \
    -sdk "$SDK_PATH" \
    -parse-as-library \
    -swift-version 5 \
    -target "${BUILD_ARCH}-apple-macosx${MACOSX_DEPLOYMENT_TARGET}" \
    -I "$TMP_MOD_DIR" \
    -Xlinker -bundle -Xlinker -fatal_warnings \
    -framework AppKit \
    -framework CoreLocation \
    -framework EventKit \
    -framework Foundation \
    -framework LocalAuthentication \
    -framework SwiftUI \
    "$TMP_MOD_DIR/LunarSwift.o" \
    "$WEATHER_LIB" \
    "$REPO_DIR/OneBoard/Core/Resources/ResourceManager.swift" \
    "$SDK_FILE" \
    "${SWIFT_SOURCES[@]}" \
    -o "$MACOS_DIR/Calendar"

check_deployment "$MACOS_DIR/Calendar" bundle
cp "$PLUGIN_DIR/Info.plist" "$BUNDLE_DIR/Contents/Info.plist"
mkdir -p "$BUNDLE_DIR/Contents/Resources/Holidays"
cp "$REPO_DIR"/calendar-holidays/cn/v1/*.json "$BUNDLE_DIR/Contents/Resources/Holidays/"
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
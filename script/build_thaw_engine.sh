#!/bin/bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="${1:?usage: build_thaw_engine.sh app-directory signing-identity}"
SIGNING_IDENTITY="${2:?missing signing identity}"
DERIVED_DIR="$ROOT_DIR/.build-work/thaw-derived"
DEFAULT_JOBS="$(( $(sysctl -n hw.ncpu 2>/dev/null || echo 8) / 2 ))"
[ "$DEFAULT_JOBS" -ge 1 ] || DEFAULT_JOBS=1
BUILD_JOBS="${ONEBOARD_BUILD_JOBS:-$DEFAULT_JOBS}"
BUILD_NICE="${ONEBOARD_BUILD_NICE:-10}"
nice -n "$BUILD_NICE" xcodebuild -project "$ROOT_DIR/OneBoard/Modules/MenuBarOrganizer/Engine/Thaw.xcodeproj" -scheme Thaw \
    -configuration Release -derivedDataPath "$DERIVED_DIR" \
    -jobs "$BUILD_JOBS" \
    -disableAutomaticPackageResolution CODE_SIGNING_ALLOWED=NO build
PRODUCTS="$DERIVED_DIR/Build/Products/Release"
mkdir -p "$APP_DIR/Contents/PlugIns" "$APP_DIR/Contents/XPCServices" "$APP_DIR/Contents/Frameworks"
ditto "$PRODUCTS/Thaw.bundle" "$APP_DIR/Contents/PlugIns/Thaw.bundle"
# XPC services are discovered relative to the containing application.
ditto "$PRODUCTS/MenuBarItemService.xpc" "$APP_DIR/Contents/XPCServices/MenuBarItemService.xpc"
rm -rf "$APP_DIR/Contents/PlugIns/Thaw.bundle/Contents/XPCServices" \
    "$APP_DIR/Contents/PlugIns/Thaw.bundle/Contents/Frameworks"
for resource in "$PRODUCTS"/*.bundle; do
    [ "$(basename "$resource")" = Thaw.bundle ] && continue
    ditto "$resource" "$APP_DIR/Contents/Resources/$(basename "$resource")"
done
# Upstream localized SwiftUI strings resolve against the host main bundle.
for localization in "$APP_DIR/Contents/PlugIns/Thaw.bundle/Contents/Resources/"*.lproj; do
    [ -d "$localization" ] || continue
    ditto "$localization" "$APP_DIR/Contents/Resources/$(basename "$localization")"
done
for framework in "$PRODUCTS"/*.framework; do
    ditto "$framework" "$APP_DIR/Contents/Frameworks/$(basename "$framework")"
done
# Sparkle remains linked by the upstream module; its updater is never started by the host.
/usr/bin/codesign --force --deep --sign "$SIGNING_IDENTITY" "$APP_DIR/Contents/Frameworks/Sparkle.framework"
/usr/bin/codesign --force --sign "$SIGNING_IDENTITY" "$APP_DIR/Contents/XPCServices/MenuBarItemService.xpc"
/usr/bin/codesign --force --sign "$SIGNING_IDENTITY" "$APP_DIR/Contents/PlugIns/Thaw.bundle"
/usr/bin/codesign --verify --strict "$APP_DIR/Contents/PlugIns/Thaw.bundle"

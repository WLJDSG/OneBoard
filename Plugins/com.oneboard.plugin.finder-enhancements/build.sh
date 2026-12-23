#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
src="$root/OneBoard"
out="${1:-$here}/FinderEnhancements.bundle"
source "$here/../_SDK/resolve_codesign_identity.sh"
identity="$(oneboard_resolve_codesign_identity "$root")"
mkdir -p "$out/Contents/MacOS"
cp "$here/Info.plist" "$out/Contents/Info.plist"
sdk="$(xcrun --show-sdk-path)"
if [[ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]]; then sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk; fi
# Compile shared Finder sources directly, without building or linking OneBoardKit.
CLANG_MODULE_CACHE_PATH="${ONEBOARD_MODULE_CACHE:-$root/.build-work/swift-module-cache}" \
xcrun swiftc -O -j 4 -swift-version 5 -parse-as-library -D FINDER_PLUGIN \
  -sdk "$sdk" -target "$(uname -m)-apple-macosx15.0" \
  -module-name FinderEnhancements -Xlinker -bundle \
  "$here/../_SDK/OneBoardPluginSDK.swift" "$here"/Sources/*.swift \
  "$src/Core/Utilities/"{AppLogger,ProcessRunner}.swift "$src/Core/Resources/ResourceManager.swift" \
  "$src/Core/Localization/"{L10n,English}.swift "$src/Shared/UI/SettingsReorderList.swift" \
  "$src/Shared/FileIntegration/"{ArchiveSelection,FinderMenuBuilder,FinderFileCreation}.swift \
  "$src/App/"{FinderServices,FinderMenuController,FinderMenuAccessibility,FinderMenuCut,FinderFileVisibility,FinderMenuPolicy,FinderMenuSymbols,FinderMenuEditor}.swift \
  -o "$out/Contents/MacOS/FinderEnhancements"
codesign --force --sign "$identity" "$out"
codesign --verify --deep --strict "$out"
echo "Built & signed: $out"

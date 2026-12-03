#!/bin/bash
set -euo pipefail
page_dir="$(cd "$(dirname "$0")" && pwd)"
repo_dir="$(cd "$page_dir/../../.." && pwd)"
output_dir="$repo_dir/.build-work/evolution-design"
mkdir -p "$output_dir/module-cache"
SDK_PATH="$(xcrun --show-sdk-path)"
if [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]; then
  SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi
CLANG_MODULE_CACHE_PATH="$output_dir/module-cache" xcrun swiftc \
  -sdk "$SDK_PATH" \
  -parse-as-library \
  -swift-version 5 \
  -target "$(uname -m)-apple-macosx15.0" \
  "$repo_dir/OneBoard/Core/Theme/SettingsDesign.swift" \
  "$repo_dir/OneBoard/Core/Theme/FeaturePanelDesign.swift" \
  "$page_dir/Sources/EvolutionDesignModel.swift" \
  "$page_dir/Sources/EvolutionWorkbenchView.swift" \
  "$page_dir/Sources/PreviewHost.swift" \
  -framework SwiftUI \
  -framework AppKit \
  -o "$output_dir/OneBoardEvolutionDesign"
exec "$output_dir/OneBoardEvolutionDesign" "$@"

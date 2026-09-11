#!/bin/bash
set -euo pipefail
page_dir="$(cd "$(dirname "$0")" && pwd)"
repo_dir="$(cd "$page_dir/../../.." && pwd)"
output_dir="$repo_dir/.build-work/network-capture-design"
mkdir -p "$output_dir/module-cache"
swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macos15.0" \
  -module-cache-path "$output_dir/module-cache" \
  "$repo_dir/OneBoard/Core/Theme/SettingsDesign.swift" \
  "$repo_dir/OneBoard/Core/Theme/FeaturePanelDesign.swift" \
  "$page_dir/Sources/CaptureInteractionDesign.swift" \
  "$page_dir/Sources/CaptureDesignModel.swift" \
  "$page_dir/Sources/CaptureWorkbenchView.swift" \
  "$page_dir/Sources/PreviewHost.swift" \
  -o "$output_dir/OneBoardCaptureDesign"
exec "$output_dir/OneBoardCaptureDesign" "$@"

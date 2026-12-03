#!/bin/bash
set -euo pipefail
page_dir="$(cd "$(dirname "$0")" && pwd)"
repo_dir="$(cd "$page_dir/../.." && pwd)"
output_dir="$repo_dir/.build-work/oneboard-prototype"
mkdir -p "$output_dir/module-cache" "$page_dir/预览"

SDK_PATH="$(xcrun --show-sdk-path)"
if [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]; then
  SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi

BIN="$output_dir/OneBoardPrototype"
CLANG_MODULE_CACHE_PATH="$output_dir/module-cache" xcrun swiftc \
  -sdk "$SDK_PATH" \
  -parse-as-library \
  -swift-version 5 \
  -target "$(uname -m)-apple-macosx15.0" \
  "$repo_dir/OneBoard/Core/Theme/SettingsDesign.swift" \
  "$repo_dir/OneBoard/Core/Theme/FeaturePanelDesign.swift" \
  "$page_dir/Sources/PrototypeModels.swift" \
  "$page_dir/Sources/PrototypeShellView.swift" \
  "$page_dir/Sources/Pages/SettingsWindowPages.swift" \
  "$page_dir/Sources/Pages/TextToolsWorkbenchPage.swift" \
  "$page_dir/Sources/Pages/LauncherAndMenuBarPage.swift" \
  "$page_dir/Sources/Pages/ClipboardAndShelfPage.swift" \
  "$page_dir/Sources/Pages/ScheduleWidgetRecordingPage.swift" \
  "$page_dir/Sources/PreviewHost.swift" \
  -framework SwiftUI \
  -framework AppKit \
  -o "$BIN"

if [ "${1:-}" = "--render-all" ]; then
  rm -f "$page_dir/预览/"*.png
  "$BIN" --surface settings --tab hotkeys --render "$page_dir/预览/01-设置窗口-快捷键增强-浅色.png"
  "$BIN" --surface settings --tab hotkeys --dark --render "$page_dir/预览/02-设置窗口-快捷键增强-深色.png"
  "$BIN" --surface settings --tab storage --render "$page_dir/预览/03-设置窗口-数据与备份.png"
  "$BIN" --surface textTools --render "$page_dir/预览/04-开发工具箱-分类切换.png"
  "$BIN" --surface launcherAndMenu --render "$page_dir/预览/05-菜单栏浮窗-命令面板-启动台.png"
  "$BIN" --surface clipboardAndShelf --render "$page_dir/预览/06-剪贴板面板-OCR.png"
  "$BIN" --surface notchShelf --dark --render "$page_dir/预览/07-刘海暂存区.png"
  "$BIN" --surface fileProcessing --render "$page_dir/预览/08-文件处理窗口.png"
  "$BIN" --surface scheduleWidgetsRecording --render "$page_dir/预览/09-日程状态-待办小组件-录屏裁剪.png"
  "$BIN" --surface networkAndCapture --render "$page_dir/预览/10-抓包工作台.png"
  echo "Rendered all 10 Hi-Fi prototype previews into $page_dir/预览/"
  exit 0
fi

exec "$BIN" "$@"

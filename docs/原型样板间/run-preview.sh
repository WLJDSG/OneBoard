#!/bin/bash
set -euo pipefail

page_dir="$(cd "$(dirname "$0")" && pwd)"
repo_dir="$(cd "$page_dir/../.." && pwd)"
output_dir="$repo_dir/.build-work/oneboard-prototype"
module_dir="$output_dir/modules"
mkdir -p "$output_dir/module-cache" "$module_dir" "$page_dir/预览"

INFO_PLIST="$repo_dir/OneBoard/Resources/Info.plist"
PROTO_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO_PLIST" 2>/dev/null || echo "1.0.15")"
export ONEBOARD_PROTO_VERSION="$PROTO_VERSION"

SDK_PATH="$(xcrun --show-sdk-path)"
if [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]; then
  SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi
TARGET_TRIPLE="$(uname -m)-apple-macosx15.0"

CORE_SHIM="$page_dir/Sources/PrototypeCoreShim.swift"
THEME_FILES=(
  "$repo_dir/OneBoard/Core/Theme/OneBoardTheme.swift"
  "$repo_dir/OneBoard/Core/Theme/OneBoardCSSCompiler.swift"
  "$repo_dir/OneBoard/Core/Theme/OneBoardThemeManager.swift"
  "$repo_dir/OneBoard/Core/Theme/OneBoardColors.swift"
  "$repo_dir/OneBoard/Core/Theme/SettingsDesign.swift"
  "$repo_dir/OneBoard/Core/Theme/FeaturePanelDesign.swift"
  "$repo_dir/OneBoard/Core/Theme/ComponentLibrary.swift"
  "$repo_dir/OneBoard/Core/Theme/AcrylicAndScrollSupport.swift"
)
PROTO_FILES=(
  "$repo_dir/OneBoard/Shared/Shortcuts/PhysicalHoldKey.swift"
  "$page_dir/Sources/PrototypeModels.swift"
  "$page_dir/Sources/PrototypeShellView.swift"
  "$page_dir/Sources/Pages/SettingsWindowPages.swift"
  "$page_dir/Sources/Pages/AppearanceThemePrototypePage.swift"
  "$page_dir/Sources/Pages/ContextMenuSettingsPage.swift"
  "$page_dir/Sources/Pages/LocalKnowledgeBasePage.swift"
  "$page_dir/Sources/Pages/TextToolsWorkbenchPage.swift"
  "$page_dir/Sources/Pages/LauncherAndMenuBarPage.swift"
  "$page_dir/Sources/Pages/ClipboardAndShelfPage.swift"
  "$page_dir/Sources/Pages/ScheduleWidgetRecordingPage.swift"
  "$page_dir/Sources/Pages/AppUninstallerPage.swift"
  "$page_dir/Sources/Pages/QuickLookPreviewPage.swift"
  "$page_dir/Sources/PreviewHost.swift"
)

BIN="$output_dir/OneBoardPrototype"
CORE_OBJ="$module_dir/OneBoardCore.o"

FORCE_REBUILD=0
PASS_ARGS=()
for arg in "$@"; do
  if [ "$arg" = "--rebuild" ]; then
    FORCE_REBUILD=1
  else
    PASS_ARGS+=("$arg")
  fi
done

needs_rebuild() {
  [ "$FORCE_REBUILD" = "1" ] && return 0
  [ ! -x "$BIN" ] && return 0
  [ "$page_dir/run-preview.sh" -nt "$BIN" ] && return 0
  [ "$CORE_SHIM" -nt "$BIN" ] && return 0
  for f in "${THEME_FILES[@]}" "${PROTO_FILES[@]}"; do
    [ "$f" -nt "$BIN" ] && return 0
  done
  return 1
}

if needs_rebuild; then
  # 1. 编译轻量 OneBoardCore 模块，使仓库真实 OneBoard/Core/Theme/*.swift 原样编译
  CLANG_MODULE_CACHE_PATH="$output_dir/module-cache" xcrun swiftc \
    -sdk "$SDK_PATH" \
    -parse-as-library \
    -swift-version 5 \
    -target "$TARGET_TRIPLE" \
    -module-name OneBoardCore \
    -emit-module -emit-module-path "$module_dir/OneBoardCore.swiftmodule" \
    -emit-object -o "$CORE_OBJ" \
    "$CORE_SHIM"

  # 2. 编译真实主题组件 + 原型样板间可执行文件
  CLANG_MODULE_CACHE_PATH="$output_dir/module-cache" xcrun swiftc \
    -sdk "$SDK_PATH" \
    -parse-as-library \
    -swift-version 5 \
    -target "$TARGET_TRIPLE" \
    -I "$module_dir" \
    "$CORE_OBJ" \
    "${THEME_FILES[@]}" \
    "${PROTO_FILES[@]}" \
    -framework SwiftUI \
    -framework AppKit \
    -o "$BIN"
fi

if [ "${PASS_ARGS[0]:-}" = "--check" ]; then
  echo "Prototype check OK (OneBoard v${PROTO_VERSION}): $BIN"
  exit 0
fi

if [ "${PASS_ARGS[0]:-}" = "--render-all" ]; then
  rm -f "$page_dir/预览/"*.png
  "$BIN" --surface settings --tab hotkeys --render "$page_dir/预览/01-设置窗口-快捷键-浅色.png"
  "$BIN" --surface settings --tab hotkeys --dark --render "$page_dir/预览/02-设置窗口-快捷键-深色.png"
  "$BIN" --surface settings --tab intelligence --render "$page_dir/预览/03-设置窗口-本地知识库.png"
  "$BIN" --surface settings --tab storage --render "$page_dir/预览/04-设置窗口-数据与备份.png"
  "$BIN" --surface screenMemory --render "$page_dir/预览/05-回想与本地知识库.png"
  "$BIN" --surface textTools --render "$page_dir/预览/06-开发工具箱.png"
  "$BIN" --surface launcherAndMenu --render "$page_dir/预览/07-菜单栏浮窗-命令面板-启动台.png"
  "$BIN" --surface clipboardAndShelf --render "$page_dir/预览/08-剪贴板面板-OCR.png"
  "$BIN" --surface notchShelf --dark --render "$page_dir/预览/09-刘海暂存区.png"
  "$BIN" --surface fileProcessing --render "$page_dir/预览/10-文件处理窗口.png"
  "$BIN" --surface scheduleWidgetsRecording --render "$page_dir/预览/11-日程状态-小组件-录屏裁剪.png"
  "$BIN" --surface networkAndCapture --render "$page_dir/预览/12-抓包工作台.png"
  echo "Rendered all 12 Hi-Fi prototype previews (v${PROTO_VERSION}) into $page_dir/预览/"
  exit 0
fi

exec "$BIN" "${PASS_ARGS[@]+"${PASS_ARGS[@]}"}"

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
  "$repo_dir/OneBoard/App/FinderMenuSymbols.swift"
  "$repo_dir/OneBoard/Shared/Shortcuts/PhysicalHoldKey.swift"
  "$page_dir/Sources/PrototypeModels.swift"
  "$page_dir/Sources/PrototypeShellView.swift"
  "$page_dir/Sources/Pages/SettingsWindowPages.swift"
  "$page_dir/Sources/Pages/SettingsWorkspace.swift"
  "$page_dir/Sources/Pages/ToolAccessPreview.swift"
  "$page_dir/Sources/Pages/ToolAccessPage.swift"
  "$page_dir/Sources/Pages/ToolAccessExamples.swift"
  "$page_dir/Sources/Pages/MenuWorkspace.swift"
  "$page_dir/Sources/Pages/AppearanceThemePrototypePage.swift"
  "$page_dir/Sources/Pages/ContextMenuSettingsPage.swift"
  "$page_dir/Sources/Pages/LocalKnowledgeBasePage.swift"
  "$page_dir/Sources/Pages/TextToolsWorkbenchPage.swift"
  "$page_dir/Sources/Pages/LauncherAndMenuBarPage.swift"
  "$page_dir/Sources/Pages/ClipboardAndShelfPage.swift"
  "$repo_dir/Plugins/com.oneboard.plugin.launcher/Sources/LaunchpadLight.swift"
  "$repo_dir/OneBoard/FolderPreviewExtension/ArchiveBrowser.swift"
  "$repo_dir/Plugins/com.oneboard.plugin.file-processing/Sources/FileToolPanels.swift"
  "$repo_dir/OneBoard/Core/Utilities/Constants.swift"
  "$repo_dir/OneBoard/Shared/UI/AIVendorBrandIcon.swift"
  "$repo_dir/OneBoard/Shared/UI/SettingsReorderList.swift"
  "$repo_dir/OneBoard/Shared/Widgets/WidgetSharedSnapshot.swift"
  "$repo_dir/OneBoard/Widgets/DesktopWidgetViews.swift"
  "$page_dir/Sources/Pages/DesktopWidgetsPage.swift"
  "$page_dir/Sources/Pages/ScheduleWidgetRecordingPage.swift"
  "$page_dir/Sources/Pages/AppUninstallerPage.swift"
  "$page_dir/Sources/Pages/QuickLookPreviewPage.swift"
  "$page_dir/Sources/Pages/RemoteDesktopPage.swift"
  "$page_dir/Sources/Pages/RemoteControls.swift"
  "$page_dir/Sources/Pages/RemoteCanvasView.swift"
  "$page_dir/Sources/Pages/RemotePairing.swift"
  "$page_dir/Sources/Pages/RemoteNetworkPage.swift"
  "$page_dir/Sources/Pages/RemoteMacWindow.swift"
  "$page_dir/Sources/Pages/RemoteDeviceCenter.swift"
  "$repo_dir/Plugins/com.oneboard.plugin.remote-desktop/Engine/Desktop/RemoteDeviceArt.swift"
  "$repo_dir/Plugins/com.oneboard.plugin.remote-desktop/Engine/Desktop/RemoteLandscape.swift"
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
  CLANG_MODULE_CACHE_PATH="$output_dir/module-cache" xcrun swiftc -j 4 \
    -sdk "$SDK_PATH" \
    -parse-as-library \
    -swift-version 5 \
    -target "$TARGET_TRIPLE" \
    -module-name OneBoardCore \
    -emit-module -emit-module-path "$module_dir/OneBoardCore.swiftmodule" \
    -emit-object -o "$CORE_OBJ" \
    "$CORE_SHIM"

  # 2. 编译真实主题组件 + 原型样板间可执行文件
  CLANG_MODULE_CACHE_PATH="$output_dir/module-cache" xcrun swiftc -j 4 \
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

render_workspace() {
  "$BIN" --workspace --render "$page_dir/预览/46-设置中心.png"
  "$BIN" --workspace --panel --render "$page_dir/预览/47-快捷面板.png"
  "$BIN" --workspace --tab menuLayout --render "$page_dir/预览/48-菜单栏自定义.png"
  "$BIN" --workspace --tab files --render "$page_dir/预览/49-文件与访达.png"
  "$BIN" --workspace --tab files --file-tools --render "$page_dir/预览/51-文件工具.png"
  "$BIN" --workspace --tab files --trash --dark --render "$page_dir/预览/50-废纸篓项目-深色.png"
}

if [ "${PASS_ARGS[0]:-}" = "--render-workspace" ]; then
  render_workspace
  exit 0
fi

render_access() {
  "$BIN" --workspace --access off --render "$page_dir/预览/52-AI工具访问.png"
  "$BIN" --workspace --access pair --render "$page_dir/预览/53-本机配对.png"
  "$BIN" --workspace --access grant --render "$page_dir/预览/54-选择工具与期限.png"
  "$BIN" --workspace --access connected --render "$page_dir/预览/55-管理客户端.png"
  "$BIN" --workspace --access confirm --dark --render "$page_dir/预览/56-确认写入-深色.png"
  "$BIN" --workspace --access revoked --render "$page_dir/预览/57-已撤销.png"
  "$BIN" --workspace --access denied --render "$page_dir/预览/58-客户端未获授权.png"
  "$BIN" --workspace --access system --dark --render "$page_dir/预览/59-系统权限未授予-深色.png"
}

if [ "${PASS_ARGS[0]:-}" = "--render-access" ]; then
  render_access
  exit 0
fi

render_menus() {
  "$BIN" --surface settings --tab files --finder-blank --render "$page_dir/预览/27-访达操作.png"
  "$BIN" --surface settings --tab files --finder-blank --finder-tools --render "$page_dir/预览/28-OneBoard操作.png"
  "$BIN" --surface launcherAndMenu --overlay launchpad-models --dark --render "$page_dir/预览/29-模型二级菜单.png"
  "$BIN" --surface launcherAndMenu --overlay launchpad-loading --dark --render "$page_dir/预览/30-AI整理中.png"
  "$BIN" --surface launcherAndMenu --overlay launchpad-groups --dark --render "$page_dir/预览/31-全部归组.png"
  "$BIN" --surface launcherAndMenu --overlay launchpad-result --dark --render "$page_dir/预览/32-整理后启动台.png"
}

if [ "${PASS_ARGS[0]:-}" = "--render-menus" ]; then
  render_menus
  exit 0
fi

render_remote_devices() {
  "$BIN" --surface remoteDesktop --overlay desk-home --render "$page_dir/预览/35-远程桌面-设备首页.png"
  "$BIN" --surface remoteDesktop --overlay desk-check --render "$page_dir/预览/36-远程桌面-自检正常.png"
  "$BIN" --surface remoteDesktop --overlay desk-issues --dark --render "$page_dir/预览/37-远程桌面-自检异常.png"
  "$BIN" --surface remoteDesktop --overlay desk-settings --dark --render "$page_dir/预览/38-远程桌面-设置.png"
  "$BIN" --surface remoteDesktop --overlay desk-add --render "$page_dir/预览/39-远程桌面-添加设备.png"
  "$BIN" --surface remoteDesktop --overlay desk-nearby --render "$page_dir/预览/40-远程桌面-附近设备.png"
  "$BIN" --surface remoteDesktop --overlay desk-manage --render "$page_dir/预览/41-远程桌面-设备管理.png"
  "$BIN" --surface remoteDesktop --overlay desk-sharing --dark --render "$page_dir/预览/42-远程桌面-共享中.png"
  "$BIN" --surface remoteDesktop --overlay desk-away --render "$page_dir/预览/43-远程桌面-外出模式.png"
  "$BIN" --surface remoteDesktop --overlay desk-approval --render "$page_dir/预览/44-远程桌面-首次授权.png"
  "$BIN" --surface remoteDesktop --overlay desk-advanced --dark --render "$page_dir/预览/45-远程桌面-高级设置.png"
}

if [ "${PASS_ARGS[0]:-}" = "--render-remote-devices" ]; then
  render_remote_devices
  exit 0
fi

render_remote() {
  render_remote_devices
  "$BIN" --surface remoteDesktop --overlay phone --render "$page_dir/预览/18-远程桌面-手机.png"
  "$BIN" --surface remoteDesktop --overlay landscape --dark --render "$page_dir/预览/19-远程桌面-横屏.png"
  "$BIN" --surface remoteDesktop --overlay pad --render "$page_dir/预览/20-远程桌面-平板.png"
  "$BIN" --surface remoteDesktop --overlay mac --dark --render "$page_dir/预览/21-远程桌面-Mac.png"
  "$BIN" --surface remoteDesktop --overlay pair --render "$page_dir/预览/22-远程桌面-配对.png"
  "$BIN" --surface remoteDesktop --overlay pair --remembered --render "$page_dir/预览/33-远程桌面-无人值守.png"
  "$BIN" --surface remoteDesktop --overlay pair --preflight --render "$page_dir/预览/34-远程桌面-出门前自检.png"
  "$BIN" --surface remoteDesktop --overlay tools --dark --render "$page_dir/预览/23-远程桌面-输入.png"
  "$BIN" --surface remoteDesktop --overlay network --render "$page_dir/预览/24-远程桌面-跨网直连.png"
  "$BIN" --surface remoteDesktop --overlay cloudflare --dark --render "$page_dir/预览/25-远程桌面-Cloudflare.png"
  "$BIN" --surface remoteDesktop --overlay relay --render "$page_dir/预览/26-远程桌面-自动中继.png"
}

if [ "${PASS_ARGS[0]:-}" = "--render-remote" ]; then
  render_remote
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
  render_remote
  render_menus
  render_workspace
  render_access
  echo "Rendered Hi-Fi prototype previews (v${PROTO_VERSION}) into $page_dir/预览/"
  exit 0
fi

exec "$BIN" "${PASS_ARGS[@]+"${PASS_ARGS[@]}"}"

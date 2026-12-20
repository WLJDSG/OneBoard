#!/bin/bash
# OneBoard 卸载脚本 —— 清理所有残留文件
set -euo pipefail

BUNDLE_ID="${ONEBOARD_BUNDLE_ID:-com.oneboard.mac}"
BUNDLE_IDS=(
    "$BUNDLE_ID"
    "com.oneboard.mac"
    "com.oneboard.mac.dev"
    "com.oneboard.mac.dev2"
    "com.oneboard.mac.Findersync"
    "com.oneboard.mac.Findersync.dev"
    "com.oneboard.mac.Findersync.dev2"
    "com.oneboard.mac.folder-preview"
    "com.oneboard.mac.dev.folder-preview"
    "com.oneboard.mac.dev2.folder-preview"
    "com.oneboard.mac.widgets"
    "com.oneboard.mac.widgets.dev"
    "com.oneboard.mac.widgets.dev2"
    "com.oneboard.mac-LaunchAtLoginHelper"
    "com.oneboard.mac.dev-LaunchAtLoginHelper"
    "com.oneboard.mac.dev2-LaunchAtLoginHelper"
)
TCC_SERVICES=(All Accessibility ScreenCapture ListenEvent PostEvent SystemPolicyAllFiles SystemPolicyAppBundles SystemPolicyDesktopFolder SystemPolicyDocumentsFolder SystemPolicyDownloadsFolder SystemPolicyRemovableVolumes SystemPolicyNetworkVolumes AppleEvents UserNotifications Calendar Reminders)
APP_PATH="/Applications/OneBoard.app"

echo "🧹 OneBoard 卸载脚本"
echo "   Bundle ID: $BUNDLE_ID"
echo ""

# ---- 1. 停止运行中的应用 ----
if pgrep -x OneBoard > /dev/null; then
    echo "⏹  停止 OneBoard..."
    pkill -x OneBoard 2>/dev/null || true
    sleep 1
fi

# ---- 2. 清理 UserDefaults ----
echo "🧹 清理 UserDefaults..."
for BID in "${BUNDLE_IDS[@]}"; do
    [ -z "$BID" ] && continue
    defaults delete "$BID" 2>/dev/null || true
done

# ---- 3. 清理 TCC 隐私权限（必须在删除 App 前执行） ----
echo "🧹 清理隐私权限..."
for BID in "${BUNDLE_IDS[@]}"; do
    [ -z "$BID" ] && continue
    for SERVICE in "${TCC_SERVICES[@]}"; do
        tccutil reset "$SERVICE" "$BID" 2>/dev/null || true
    done
done

# Accessibility 在系统设置中有独立列表，额外重试主 Bundle ID 并保留失败提示。
if ! tccutil reset Accessibility "$BUNDLE_ID"; then
    echo "⚠️  辅助功能授权记录清理失败：$BUNDLE_ID"
fi

# ---- 4. 注销全部扩展并删除应用 ----
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
unregister_and_remove_app() {
    local target="$1"
    [ -d "$target" ] || return 0
    for plugin in "$target"/Contents/PlugIns/*.appex; do
        [ -d "$plugin" ] && /usr/bin/pluginkit -r "$plugin" 2>/dev/null || true
    done
    "$LSREGISTER" -u "$target" 2>/dev/null || true
    echo "🗑  删除 $target"
    rm -rf "$target"
}

unregister_and_remove_app "$APP_PATH"

# 兼容清理新旧构建目录下的临时 app
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
for temporary_app in \
    "$PROJECT_DIR/build/OneBoard.app" \
    "$PROJECT_DIR/.build-work/OneBoard.app" \
    "$PROJECT_DIR/.build-work/dev/OneBoard.app" \
    /tmp/ob_stale_app_*; do
    unregister_and_remove_app "$temporary_app"
done

# ---- 5. 清理 Control Center 状态栏记录 ----
echo "🧹 清理菜单栏状态..."
python3 -c "
import plistlib, os

path = os.path.expanduser('~/Library/Preferences/com.apple.controlcenter.plist')
if os.path.exists(path):
    with open(path, 'rb') as f:
        pl = plistlib.load(f)
    removed = [k for k in list(pl.keys()) if 'oneboard' in str(k).lower()]
    for k in removed:
        del pl[k]
    with open(path, 'wb') as f:
        plistlib.dump(pl, f)
    print(f'  已删除 {len(removed)} 条 Control Center 记录')
else:
    print('  无需清理')
" 2>/dev/null

# ---- 6. 清理辅助功能授权记录 ----
echo "🧹 清理辅助功能记录..."
python3 -c "
import plistlib, os

path = os.path.expanduser('~/Library/Preferences/com.apple.universalaccessAuthWarning.plist')
if os.path.exists(path):
    with open(path, 'rb') as f:
        pl = plistlib.load(f)
    removed = [k for k in list(pl.keys()) if 'oneboard' in str(k).lower()]
    for k in removed:
        del pl[k]
    with open(path, 'wb') as f:
        plistlib.dump(pl, f)
    print(f'  已删除 {len(removed)} 条辅助功能记录')
else:
    print('  无需清理')
" 2>/dev/null

# ---- 7. 清理 Spotlight ----
echo "🧹 清理 Spotlight..."
python3 -c "
import plistlib, os

path = os.path.expanduser('~/Library/Preferences/com.apple.corespotlightui.plist')
if os.path.exists(path):
    with open(path, 'rb') as f:
        pl = plistlib.load(f)
    if 'CSReceiverBundleIdentifierState' in pl:
        removed = [k for k in list(pl['CSReceiverBundleIdentifierState'].keys()) if 'oneboard' in str(k).lower()]
        for k in removed:
            del pl['CSReceiverBundleIdentifierState'][k]
        with open(path, 'wb') as f:
            plistlib.dump(pl, f)
        print(f'  已删除 {len(removed)} 条 Spotlight 记录')
    else:
        print('  无需清理')
else:
    print('  无需清理')
" 2>/dev/null

# ---- 8. 清理缓存 ----
echo "🧹 清理缓存..."
for BID in "${BUNDLE_IDS[@]}"; do
    [ -z "$BID" ] && continue
    rm -rf ~/Library/Caches/"$BID" 2>/dev/null || true
    rm -rf ~/Library/Application\ Support/"$BID" 2>/dev/null || true
    rm -rf ~/Library/Saved\ Application\ State/"$BID".savedState 2>/dev/null || true
    rm -rf ~/Library/HTTPStorages/"$BID" 2>/dev/null || true
    rm -rf ~/Library/Containers/"$BID" 2>/dev/null || true
    rm -f ~/Library/Preferences/"$BID".plist 2>/dev/null || true
done
rm -rf ~/Library/Group\ Containers/group.com.oneboard.mac 2>/dev/null || true
rm -rf ~/Library/Application\ Scripts/group.com.oneboard.mac 2>/dev/null || true
# 清理数据库目录（App 使用 Constants.appName 作为子目录名）
rm -rf ~/Library/Application\ Support/OneBoard 2>/dev/null || true

# ---- 9. 清理网关 Helper ----
echo "🧹 清理网关 Helper..."
if ! /usr/bin/sudo -n /usr/local/bin/oneboard-gateway-helper --uninstall 2>/dev/null; then
    # 仅旧版/损坏 Helper 残留需要一次传统管理员授权兜底。
    sudo rm -f /usr/local/bin/oneboard-gateway-helper 2>/dev/null || true
    sudo rm -f /etc/sudoers.d/oneboard-gateway 2>/dev/null || true
    sudo rm -f /etc/oneboard-gateway-allowed-ips.conf 2>/dev/null || true
fi
if ! /usr/bin/sudo -n /usr/local/bin/oneboard-uninstaller-helper --uninstall 2>/dev/null; then
    sudo rm -f /usr/local/bin/oneboard-uninstaller-helper 2>/dev/null || true
    sudo rm -f /etc/sudoers.d/oneboard-uninstaller 2>/dev/null || true
fi

# ---- 10. 重启系统服务 ----
echo "🔄 重启系统服务..."
killall cfprefsd ControlCenter Dock 2>/dev/null || true

echo ""
echo "✅ OneBoard 卸载完成！"
echo ""
echo "💡 提示：Launch Services 数据库残留需要重启 Mac 后才能完全清"
echo "   除。如果你计划重新安装同一个 Bundle ID，建议先重启再安装。"

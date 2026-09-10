#!/bin/bash
# 只读诊断：不清理配置、不重置权限、不结束进程、不读取账号数据库。
set -u
umask 077
REPORT_DIR="$(mktemp -d /tmp/oneboard-menubar.XXXXXX)" || exit 1
REPORT_FILE="$REPORT_DIR/report.txt"
exec > >(tee "$REPORT_FILE") 2>&1

printf 'OneBoard 菜单栏只读诊断\n'
date -u '+UTC: %Y-%m-%d %H:%M:%S'
/usr/bin/sw_vers
/usr/bin/uname -m

printf '\n[运行中的 OneBoard，只记录程序路径，不记录启动参数]\n'
/bin/ps -axo pid=,comm= | /usr/bin/awk '/\/OneBoard\.app\/Contents\/MacOS\/OneBoard$/ { found=1; print } END { if (!found) print "未检测到 OneBoard 主进程（或无权读取进程列表）" }'

APP_PATH="/Applications/OneBoard.app"
printf '\n[应用程序目录中的安装版本]\n'
if [ -f "$APP_PATH/Contents/Info.plist" ]; then
    for field in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion LSMinimumSystemVersion; do
        printf '%s: ' "$field"
        /usr/libexec/PlistBuddy -c "Print :$field" "$APP_PATH/Contents/Info.plist" || true
    done
    /usr/bin/shasum -a 256 "$APP_PATH/Contents/MacOS/OneBoard"
    printf '\n[签名标识]\n'
    /usr/bin/codesign -dv --verbose=4 "$APP_PATH" 2>&1 | /usr/bin/awk '/^(Identifier|Authority|TeamIdentifier|CDHash|Signature|Runtime Version)=/ { print }'
    if /usr/bin/codesign --verify --deep --strict "$APP_PATH"; then
        printf '签名完整性: PASS（不等同公证或图标显示成功）\n'
    else
        printf '签名完整性: FAIL\n'
    fi
else
    printf '未找到 /Applications/OneBoard.app；请检查是否仍从 DMG 或其他目录运行。\n'
fi

printf '\n[应用自身保存的主图标状态，不代表系统允许开关]\n'
for field in 'NSStatusItem Visible OneBoard.Main' 'NSStatusItem Preferred Position OneBoard.Main'; do
    printf '%s: ' "$field"
    /usr/bin/defaults read com.oneboard.mac "$field" 2>/dev/null || printf '未设置\n'
done

printf '\n[最近 15 分钟 ControlCenter 中包含 OneBoard 的日志，最多 120 行]\n'
/usr/bin/log show --last 15m --style compact --info \
    --predicate 'process == "ControlCenter" AND eventMessage CONTAINS[c] "oneboard"' 2>&1 | /usr/bin/tail -n 120

printf '\n未读取系统控制中心配置或 OneBoard 账号数据库。日志缺失不代表没有阻止记录。\n'
printf '请补充：系统是否允许 OneBoard 显示、是否使用其他菜单栏隐藏工具。\n'
printf '报告路径: %s\n' "$REPORT_FILE"
if [ -t 0 ]; then
    printf '请先检查报告内容，再发送给开发者。按回车结束。\n'
    read -r _
fi

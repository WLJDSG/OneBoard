#!/bin/bash
set -euo pipefail

# 日常改代码后快速看到界面：debug 编译（按文件增量）+ 复用上次的 app 骨架，
# 跳过运行时深校验、139MB 抓包运行时拷贝与 strip。只用于本地迭代，
# 交付与性能/内存/并发验收必须走 package_app.sh（release + WMO）。
#
#   bash script/dev_app.sh            构建到 .build-work/OneBoard.app
#   bash script/dev_app.sh --install  构建后覆盖 /Applications 并重启（会替换正式版）
#   bash script/dev_app.sh --release  用 release 配置走同一快速通道（仍受 WMO 影响）

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
# 开发产物与交付产物分开放，避免 debug 二进制被误当成正式包。
APP_DIR="$ROOT_DIR/.build-work/dev/OneBoard.app"
INSTALLED_APP="/Applications/OneBoard.app"
CONFIG="debug"
INSTALL=0

usage() {
    cat <<'EOF'
Usage: bash script/dev_app.sh [options]

  (no option)   构建到 .build-work/dev/OneBoard.app
  --install     构建后覆盖 /Applications/OneBoard.app 并重启（会替换正式版）
  --release     用 release 配置走同一快速通道（仍受 WMO 影响）
  -h, --help    显示本帮助
EOF
}

for ARG in "$@"; do
    case "$ARG" in
        --install) INSTALL=1 ;;
        --release) CONFIG="release" ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $ARG" >&2; usage >&2; exit 2 ;;
    esac
done

export ONEBOARD_BUILD_CONFIG="$CONFIG"
export ONEBOARD_DEV_FAST=1
export ONEBOARD_SKIP_CAPTURE_VERIFY=1
export ONEBOARD_APP_DIR="$APP_DIR"

if [ ! -d "$APP_DIR" ]; then
    echo "No existing app skeleton found; the first fast build assembles a complete bundle."
fi

START=$(/bin/date +%s)
bash "$ROOT_DIR/script/build_app_bundle.sh"
BUILD_SECONDS=$(( $(/bin/date +%s) - START ))

unregister_app_bundle() {
    local target="$1"
    [ -d "$target" ] || return 0
    for plugin in "$target"/Contents/PlugIns/*.appex; do
        [ -d "$plugin" ] && /usr/bin/pluginkit -r "$plugin" >/dev/null 2>&1 || true
    done
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$target" >/dev/null 2>&1 || true
}

if [ "$INSTALL" = "1" ]; then
    if [ ! -d "$INSTALLED_APP" ]; then
        echo "No installed app at $INSTALLED_APP; copying the development build there." >&2
    else
        /usr/bin/osascript -e 'tell application "OneBoard" to quit' >/dev/null 2>&1 || true
        for _ in $(/usr/bin/seq 1 20); do
            /usr/bin/pgrep -x OneBoard >/dev/null 2>&1 || break
            /bin/sleep 0.25
        done
    fi
    /usr/bin/ditto "$APP_DIR" "$INSTALLED_APP"
    # 安装到 /Applications 后注销并移除开发副本，避免系统设置「登录项与扩展」出现重复 OneBoard 条目。
    unregister_app_bundle "$APP_DIR"
    rm -rf "$APP_DIR"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$INSTALLED_APP" >/dev/null 2>&1 || true
    /usr/bin/open "$INSTALLED_APP"
    echo "Installed development build to $INSTALLED_APP and launched it."
else
    echo "Ready: $APP_DIR"
    echo "Run it with: open \"$APP_DIR\"   (or pass --install to replace /Applications/OneBoard.app)"
fi

echo "Fast build finished in ${BUILD_SECONDS}s (config=$CONFIG)."

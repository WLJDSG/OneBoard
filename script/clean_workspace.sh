#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

INCLUDE_CACHES=0
if [[ "${1:-}" == "--caches" ]]; then
    INCLUDE_CACHES=1
fi

echo "清理过时临时产物与本地冗余..."
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
for stale_app in \
    "$ROOT_DIR/.build-work/OneBoard.app" \
    "$ROOT_DIR/.build-work/dev/OneBoard.app" \
    "$ROOT_DIR/.build-work/InstalledBefore-"*.app \
    /tmp/ob_stale_app_*; do
    if [ -d "$stale_app" ]; then
        for plugin in "$stale_app"/Contents/PlugIns/*.appex; do
            [ -d "$plugin" ] && /usr/bin/pluginkit -r "$plugin" >/dev/null 2>&1 || true
        done
        "$LSREGISTER" -u "$stale_app" >/dev/null 2>&1 || true
        rm -rf "$stale_app"
    fi
done

rm -rf \
    "$ROOT_DIR/.build" \
    "$ROOT_DIR/.build-work/thaw-derived" \
    "$ROOT_DIR/.build-work/openssl-source-"* \
    "$ROOT_DIR/.build-work/"*.html \
    /tmp/ob_stale_dmg_*

find "$ROOT_DIR" -path "$ROOT_DIR/.git" -prune -o -name '.DS_Store' -type f -delete

if [[ "$INCLUDE_CACHES" -eq 1 ]]; then
    echo "清理重型编译缓存（OneBoard/.build 与 ProxyRuntime/target）..."
    rm -rf \
        "$ROOT_DIR/OneBoard/.build" \
        "$ROOT_DIR/OneBoard/Modules/AIModels/ProxyRuntime/target" \
        "$ROOT_DIR/.build-work/swift-module-cache" \
        "$ROOT_DIR/.build-work/swiftpm-cache" \
        "$ROOT_DIR/.build-work/clang-cache"
fi

echo "清理完成。"

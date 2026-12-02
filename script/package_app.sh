#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
WORK_DIR="$ROOT_DIR/.build-work"
APP_DIR="$WORK_DIR/OneBoard.app"
DMG_ARTWORK="$WORK_DIR/dmg-artwork"
DMG_PYTHON="$WORK_DIR/dmg-tools/bin/python"
DMG_PATH="$BUILD_DIR/OneBoard.dmg"
STAGED_DMG="$WORK_DIR/OneBoard.dmg"
mkdir -p "$BUILD_DIR" "$WORK_DIR"
touch "$WORK_DIR/.metadata_never_index"

LOCK_DIR="$WORK_DIR/.build.lock"
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    LOCK_PID=""
    [ -f "$LOCK_DIR/pid" ] && LOCK_PID="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
    if [ -n "$LOCK_PID" ] && kill -0 "$LOCK_PID" 2>/dev/null; then
        echo "Error: another OneBoard build/package is already running (PID $LOCK_PID). Wait for it to finish instead of running concurrent builds." >&2
        exit 1
    fi
    rm -rf "$LOCK_DIR"
    if ! mkdir "$LOCK_DIR" 2>/dev/null; then
        echo "Error: failed to acquire build lock at $LOCK_DIR." >&2
        exit 1
    fi
fi
echo "$$" > "$LOCK_DIR/pid"
trap 'rm -rf "$LOCK_DIR"' EXIT

ONEBOARD_BUILD_LOCK_HELD=1 "$ROOT_DIR/script/build_app_bundle.sh"

# Build-only tooling stays in the cache, outside the shipped application.
if [ ! -x "$DMG_PYTHON" ]; then
    python3 -m venv "$WORK_DIR/dmg-tools"
fi
"$DMG_PYTHON" -m pip install --disable-pip-version-check -r "$ROOT_DIR/script/dmg-requirements.txt"

rm -rf "$DMG_ARTWORK" "$STAGED_DMG"
mkdir -p "$DMG_ARTWORK"

swift "$ROOT_DIR/script/dmg_background.swift" "$DMG_ARTWORK"
tiffutil -cathidpicheck "$DMG_ARTWORK/installer.png" "$DMG_ARTWORK/installer@2x.png" \
    -out "$DMG_ARTWORK/installer.tiff"
"$DMG_PYTHON" "$ROOT_DIR/script/build_dmg.py" "$STAGED_DMG"

hdiutil verify "$STAGED_DMG"
bash "$ROOT_DIR/script/verify_dmg.sh" "$STAGED_DMG"
mv -f "$STAGED_DMG" "$DMG_PATH"

# 清理发布临时产物，保留编译缓存以便下次增量构建。
rm -rf "$DMG_ARTWORK" "$APP_DIR"
rm -f "$WORK_DIR/OneBoardFinderSync"

echo "Packaged $DMG_PATH"

#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
WORK_DIR="$ROOT_DIR/.build-work"
APP_DIR="$WORK_DIR/OneBoard.app"
DMG_SUPPORT="$WORK_DIR/dmg-support"
DMG_ARTWORK="$WORK_DIR/dmg-artwork"
DMG_PYTHON="$WORK_DIR/dmg-tools/bin/python"
DMG_PATH="$BUILD_DIR/OneBoard.dmg"
STAGED_DMG="$WORK_DIR/OneBoard.dmg"
mkdir -p "$BUILD_DIR" "$WORK_DIR"

"$ROOT_DIR/script/build_app_bundle.sh"

# Build-only tooling stays in the cache, outside the shipped application.
if [ ! -x "$DMG_PYTHON" ]; then
    python3 -m venv "$WORK_DIR/dmg-tools"
fi
"$DMG_PYTHON" -m pip install --disable-pip-version-check -r "$ROOT_DIR/script/dmg-requirements.txt"

rm -rf "$DMG_SUPPORT" "$DMG_ARTWORK" "$STAGED_DMG"
mkdir -p "$DMG_SUPPORT/.support" "$DMG_ARTWORK"
python3 "$ROOT_DIR/script/package_source.py"
cp "$WORK_DIR/OneBoard-Source.tar.gz" "$DMG_SUPPORT/.support/OneBoard-Source.tar.gz"

swift "$ROOT_DIR/script/dmg_background.swift" "$DMG_ARTWORK"
tiffutil -cathidpicheck "$DMG_ARTWORK/installer.png" "$DMG_ARTWORK/installer@2x.png" \
    -out "$DMG_ARTWORK/installer.tiff"
"$DMG_PYTHON" "$ROOT_DIR/script/build_dmg.py" "$STAGED_DMG"

hdiutil verify "$STAGED_DMG"
bash "$ROOT_DIR/script/verify_dmg.sh" "$STAGED_DMG"
mv -f "$STAGED_DMG" "$DMG_PATH"

# 清理发布临时产物，保留编译缓存以便下次增量构建。
rm -rf "$DMG_SUPPORT" "$DMG_ARTWORK" "$APP_DIR"
rm -f "$WORK_DIR/OneBoardFinderSync" "$WORK_DIR/OneBoard-Source.tar.gz"

echo "Packaged $DMG_PATH"

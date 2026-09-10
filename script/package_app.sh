#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
WORK_DIR="$ROOT_DIR/.build-work"
APP_DIR="$WORK_DIR/OneBoard.app"
DMG_ROOT="$WORK_DIR/dmg-root"
DMG_PATH="$BUILD_DIR/OneBoard.dmg"
STAGED_DMG="$WORK_DIR/OneBoard.dmg"
mkdir -p "$BUILD_DIR" "$WORK_DIR"

"$ROOT_DIR/script/build_app_bundle.sh"

rm -rf "$DMG_ROOT" "$STAGED_DMG"
mkdir -p "$DMG_ROOT"
cp -R "$APP_DIR" "$DMG_ROOT/OneBoard.app"
ln -s /Applications "$DMG_ROOT/Applications"
python3 "$ROOT_DIR/script/package_source.py"
cp "$WORK_DIR/OneBoard-Source.tar.gz" "$DMG_ROOT/OneBoard-Source.tar.gz"

# 创建可双击运行的卸载脚本
UNINSTALL_CMD="$DMG_ROOT/卸载残留.command"
UNINSTALL_SCRIPT="$DMG_ROOT/.oneboard-uninstall.sh"
cp "$ROOT_DIR/script/uninstall.sh" "$UNINSTALL_SCRIPT"
chmod +x "$UNINSTALL_SCRIPT"
cat > "$UNINSTALL_CMD" << 'UNINSTALL_EOF'
#!/bin/bash
echo "🧹 OneBoard 残留清理工具"
echo "========================="
echo ""
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
bash "$SCRIPT_DIR/.oneboard-uninstall.sh"
echo ""
read -p "按回车键退出..."
UNINSTALL_EOF
chmod +x "$UNINSTALL_CMD"
echo "📦 DMG 已添加卸载脚本"

hdiutil create \
    -volname "OneBoard" \
    -srcfolder "$DMG_ROOT" \
    -ov \
    -format UDZO \
    "$STAGED_DMG"

hdiutil verify "$STAGED_DMG"
mv -f "$STAGED_DMG" "$DMG_PATH"

# 清理发布临时产物，保留编译缓存以便下次增量构建。
rm -rf "$DMG_ROOT" "$APP_DIR"
rm -f "$WORK_DIR/OneBoardFinderSync" "$WORK_DIR/OneBoard-Source.tar.gz"

echo "Packaged $DMG_PATH"

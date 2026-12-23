#!/bin/bash
set -euo pipefail

# 编译并签名 com.oneboard.plugin.local-intelligence 原生 .bundle 插件（含 MLX 与独立图片识别进程）
# 用法：
#   bash Plugins/com.oneboard.plugin.local-intelligence/build.sh [OUTPUT_DIR]

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

PLUGIN_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$PLUGIN_DIR/../.." && pwd)"
source "$REPO_DIR/script/build_environment.sh"
SDK_DIR="$PLUGIN_DIR/Sources/LocalIntelligence/_SDK"
OUT_ROOT="${1:-$PLUGIN_DIR}"
BUNDLE_DIR="$OUT_ROOT/LocalIntelligence.bundle"
MACOS_DIR="$BUNDLE_DIR/Contents/MacOS"
RESOURCES_DIR="$BUNDLE_DIR/Contents/Resources"
HELPERS_DIR="$BUNDLE_DIR/Contents/Helpers"
IMAGE_WORKER="$HELPERS_DIR/OneBoardFileImageWorker"
SERVICES_DIR="$PLUGIN_DIR/Sources/LocalIntelligence/ScreenMemory/Services"
BUILD_ARCH="$(uname -m)"
source "$PLUGIN_DIR/../_SDK/resolve_codesign_identity.sh"
SIGN_IDENTITY="$(oneboard_resolve_codesign_identity "$REPO_DIR")"
BUILD_DIR="$REPO_DIR/.build-work/local-intelligence-swiftpm"

mkdir -p "$SDK_DIR"
for file in OneBoardPluginSDK.swift OneBoardPluginSQLite.swift; do
    src="$REPO_DIR/Plugins/_SDK/$file"
    if ! cmp -s "$src" "$SDK_DIR/$file"; then
        cp "$src" "$SDK_DIR/$file"
    fi
done

# 旧版把插件的 checkouts 指向宿主目录。只解除旧链接，保留宿主依赖。
if [ -L "$BUILD_DIR/checkouts" ] && [ "$(readlink "$BUILD_DIR/checkouts")" = "$REPO_DIR/OneBoard/.build/checkouts" ]; then
    unlink "$BUILD_DIR/checkouts"
fi

echo "Building LocalIntelligence.bundle (${BUILD_ARCH})..."
build_args=(-c release -j 4 --disable-sandbox --package-path "$PLUGIN_DIR" --scratch-path "$BUILD_DIR")
nice -n 10 /usr/bin/xcrun swift build "${build_args[@]}"
BIN_DIR="$(/usr/bin/xcrun swift build "${build_args[@]}" --show-bin-path)"
DYLIB_PATH="$BIN_DIR/libLocalIntelligence.dylib"
if [ ! -f "$DYLIB_PATH" ]; then
    echo "Error: missing built dylib at $DYLIB_PATH" >&2
    exit 1
fi

# 先验证本次插件构建的着色器，再替换已有插件。
MLX_BUNDLE="$BIN_DIR/mlx-swift_Cmlx.bundle"
METALLIB="$MLX_BUNDLE/Contents/Resources/default.metallib"
if [ ! -f "$METALLIB" ] || [ ! -s "$METALLIB" ]; then
    echo "Error: missing or empty MLX Metal library at $METALLIB" >&2
    exit 1
fi

rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$HELPERS_DIR"

cp "$DYLIB_PATH" "$MACOS_DIR/LocalIntelligence"
chmod +x "$MACOS_DIR/LocalIntelligence"
install_name_tool -id "@rpath/LocalIntelligence" "$MACOS_DIR/LocalIntelligence" || true

# 识别进程只链接系统框架，和插件共用图片校验、识别及通信代码。
nice -n 10 xcrun swiftc -j 4 -O -parse-as-library \
    -target "${BUILD_ARCH}-apple-macosx15.0" -sdk "$SDKROOT" -swift-version 5 \
    -module-cache-path "$BUILD_DIR/FileImageWorkerModuleCache" \
    "$PLUGIN_DIR/Helpers/FileImageWorker.swift" \
    "$SERVICES_DIR/FileImageChannel.swift" \
    "$SERVICES_DIR/ScreenMemoryImageIndex.swift" \
    -o "$IMAGE_WORKER"
chmod +x "$IMAGE_WORKER"

ditto "$MLX_BUNDLE" "$RESOURCES_DIR/mlx-swift_Cmlx.bundle"
cp "$METALLIB" "$RESOURCES_DIR/default.metallib"
cp "$METALLIB" "$RESOURCES_DIR/mlx.metallib"

cp "$PLUGIN_DIR/../com.oneboard.plugin.screen-memory/manifest.json" "$RESOURCES_DIR/ScreenMemoryManifest.json"
cp "$PLUGIN_DIR/Info.plist" "$BUNDLE_DIR/Contents/Info.plist"

/usr/bin/codesign --force --sign "$SIGN_IDENTITY" \
    --identifier "com.oneboard.plugin.local-intelligence.file-image-worker" "$IMAGE_WORKER"

/usr/bin/codesign --force --sign "$SIGN_IDENTITY" "$RESOURCES_DIR/mlx-swift_Cmlx.bundle"
if [ "$SIGN_IDENTITY" != "-" ]; then
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" \
        -r="designated => identifier \"com.oneboard.plugin.local-intelligence\" and anchor apple generic" \
        "$BUNDLE_DIR"
else
    /usr/bin/codesign --force --sign - "$BUNDLE_DIR"
fi

/usr/bin/codesign --verify --strict "$IMAGE_WORKER"
/usr/bin/codesign --verify --deep --strict "$BUNDLE_DIR"
echo "Built & signed: $BUNDLE_DIR"

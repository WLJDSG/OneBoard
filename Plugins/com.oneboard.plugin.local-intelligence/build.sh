#!/bin/bash
set -euo pipefail

# 编译并签名 com.oneboard.plugin.local-intelligence 原生 .bundle 插件（含 MLX 与独立图片识别进程）
# 用法：
#   bash Plugins/com.oneboard.plugin.local-intelligence/build.sh [OUTPUT_DIR]

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

PLUGIN_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$PLUGIN_DIR/../.." && pwd)"
SDK_DIR="$PLUGIN_DIR/Sources/LocalIntelligence/_SDK"
OUT_ROOT="${1:-$PLUGIN_DIR}"
BUNDLE_DIR="$OUT_ROOT/LocalIntelligence.bundle"
MACOS_DIR="$BUNDLE_DIR/Contents/MacOS"
RESOURCES_DIR="$BUNDLE_DIR/Contents/Resources"
HELPERS_DIR="$BUNDLE_DIR/Contents/Helpers"
IMAGE_WORKER="$HELPERS_DIR/OneBoardFileImageWorker"
SERVICES_DIR="$PLUGIN_DIR/Sources/LocalIntelligence/ScreenMemory/Services"
BUILD_ARCH="$(uname -m)"
SIGN_IDENTITY="${ONEBOARD_CODESIGN_IDENTITY:--}"
BUILD_DIR="$REPO_DIR/.build-work/local-intelligence-swiftpm"

if [[ "${2:-}" == "--store-probe" ]]; then
    cache="$REPO_DIR/.build-work/mas/intelligence"
    mkdir -p "$cache"
    package="$(mktemp -d "$cache/package.XXXXXXXX")"
    mkdir -p "$cache" "$MACOS_DIR" "$RESOURCES_DIR"
    cp "$PLUGIN_DIR"/Package.{swift,resolved} "$package/"
    ditto "$PLUGIN_DIR/Sources" "$package/Sources"
    cp "$PLUGIN_DIR/../_SDK/"OneBoardPlugin{SDK,SQLite}.swift "$package/Sources/LocalIntelligence/_SDK/"
    args=(--package-path "$package" --scratch-path "$cache" -j 4 --disable-automatic-resolution -Xswiftc -DONEBOARD_MAC_APP_STORE)
    nice -n 10 swift build "${args[@]}" --product LocalIntelligence
    bin=$(nice -n 10 swift build "${args[@]}" --show-bin-path)
    cp "$bin/libLocalIntelligence.dylib" "$MACOS_DIR/LocalIntelligence"
    ditto "$bin/mlx-swift_Cmlx.bundle" "$RESOURCES_DIR/mlx-swift_Cmlx.bundle"
    cp "$PLUGIN_DIR/Info.plist" "$BUNDLE_DIR/Contents/"
    for checkout in "$cache"/checkouts/*; do
        for license in "$checkout"/LICENSE "$checkout"/LICENSE.txt "$checkout"/LICENSE.md "$checkout"/NOTICE*; do
            if [[ -f "$license" ]]; then
                cp "$license" "$RESOURCES_DIR/$(basename "$checkout")-$(basename "$license")"
            fi
        done
    done
    exit 0
fi

mkdir -p "$SDK_DIR"
cp "$PLUGIN_DIR/../_SDK/OneBoardPluginSDK.swift" "$SDK_DIR/OneBoardPluginSDK.swift"
cp "$PLUGIN_DIR/../_SDK/OneBoardPluginSQLite.swift" "$SDK_DIR/OneBoardPluginSQLite.swift"

# 复用主工程已解析的 SwiftPM checkouts 避免离线/重复拉取
if [ ! -d "$BUILD_DIR/checkouts" ] && [ -d "$REPO_DIR/OneBoard/.build/checkouts" ]; then
    mkdir -p "$BUILD_DIR"
    ln -sfn "$REPO_DIR/OneBoard/.build/checkouts" "$BUILD_DIR/checkouts" || true
fi

echo "Building LocalIntelligence.bundle (${BUILD_ARCH})..."
nice -n 10 swift build -c release -j 4 --disable-sandbox \
    --package-path "$PLUGIN_DIR" \
    --scratch-path "$BUILD_DIR"

BIN_DIR="$(swift build -c release --disable-sandbox --package-path "$PLUGIN_DIR" --scratch-path "$BUILD_DIR" --show-bin-path)"
DYLIB_PATH="$BIN_DIR/libLocalIntelligence.dylib"
if [ ! -f "$DYLIB_PATH" ]; then
    echo "Error: missing built dylib at $DYLIB_PATH" >&2
    exit 1
fi

rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$HELPERS_DIR"

cp "$DYLIB_PATH" "$MACOS_DIR/LocalIntelligence"
chmod +x "$MACOS_DIR/LocalIntelligence"
install_name_tool -id "@rpath/LocalIntelligence" "$MACOS_DIR/LocalIntelligence" || true

# 识别进程只链接系统框架，和插件共用图片校验、识别及通信代码。
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
nice -n 10 xcrun swiftc -j 4 -O -parse-as-library \
    -target "${BUILD_ARCH}-apple-macosx15.0" -sdk "$SDK_PATH" -swift-version 5 \
    -module-cache-path "$BUILD_DIR/FileImageWorkerModuleCache" \
    "$PLUGIN_DIR/Helpers/FileImageWorker.swift" \
    "$SERVICES_DIR/FileImageChannel.swift" \
    "$SERVICES_DIR/ScreenMemoryImageIndex.swift" \
    -o "$IMAGE_WORKER"
chmod +x "$IMAGE_WORKER"

# 复制 MLX Metal Shader 资源包与默认 metallib
MLX_BUNDLE=""
for candidate in \
    "$BIN_DIR/mlx-swift_Cmlx.bundle" \
    "$REPO_DIR/OneBoard/.build/out/Products/Release/mlx-swift_Cmlx.bundle" \
    "$REPO_DIR/OneBoard/.build/out/Products/Debug/mlx-swift_Cmlx.bundle"; do
    if [ -d "$candidate" ]; then
        MLX_BUNDLE="$candidate"
        break
    fi
done

if [ -n "$MLX_BUNDLE" ]; then
    ditto "$MLX_BUNDLE" "$RESOURCES_DIR/mlx-swift_Cmlx.bundle"
    if [ -f "$MLX_BUNDLE/Contents/Resources/default.metallib" ]; then
        cp "$MLX_BUNDLE/Contents/Resources/default.metallib" "$RESOURCES_DIR/default.metallib"
        cp "$MLX_BUNDLE/Contents/Resources/default.metallib" "$RESOURCES_DIR/mlx.metallib"
    fi
fi

cp "$PLUGIN_DIR/Info.plist" "$BUNDLE_DIR/Contents/Info.plist"

/usr/bin/codesign --force --sign "$SIGN_IDENTITY" \
    --identifier "com.oneboard.plugin.local-intelligence.file-image-worker" "$IMAGE_WORKER"

if [ "$SIGN_IDENTITY" != "-" ]; then
    if [ -d "$RESOURCES_DIR/mlx-swift_Cmlx.bundle" ]; then
        /usr/bin/codesign --force --sign "$SIGN_IDENTITY" "$RESOURCES_DIR/mlx-swift_Cmlx.bundle"
    fi
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" \
        -r="designated => identifier \"com.oneboard.plugin.local-intelligence\" and anchor apple generic" \
        "$BUNDLE_DIR"
else
    if [ -d "$RESOURCES_DIR/mlx-swift_Cmlx.bundle" ]; then
        /usr/bin/codesign --force --sign - "$RESOURCES_DIR/mlx-swift_Cmlx.bundle"
    fi
    /usr/bin/codesign --force --sign - "$BUNDLE_DIR"
fi

/usr/bin/codesign --verify --strict "$IMAGE_WORKER"
/usr/bin/codesign --verify --deep --strict "$BUNDLE_DIR"
echo "Built & signed: $BUNDLE_DIR"

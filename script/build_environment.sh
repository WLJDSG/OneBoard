#!/bin/bash
# 由构建脚本 source。只设置当前进程，避免终端或 IDE 注入另一套 SDK。
if [ -n "${ONEBOARD_DEVELOPER_DIR:-}" ]; then
    DEVELOPER_DIR="$ONEBOARD_DEVELOPER_DIR"
elif [ -d /Applications/Xcode.app/Contents/Developer ]; then
    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
else
    DEVELOPER_DIR="$(env -u DEVELOPER_DIR /usr/bin/xcode-select -p)"
fi
export DEVELOPER_DIR
unset SDKROOT TOOLCHAINS
SDKROOT="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
export SDKROOT
echo "macOS SDK: $SDKROOT" >&2

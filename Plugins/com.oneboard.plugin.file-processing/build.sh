#!/bin/bash
set -euo pipefail
plugin="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$plugin/../.." && pwd)"
bundle="${1:-$plugin}/FileProcessing.bundle"
bin="$bundle/Contents/MacOS"
res="$bundle/Contents/Resources"
cache="$repo/.build-work/file-tools"
sdk="$(xcrun --show-sdk-path)"
if [ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]; then
    sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
fi
arch="$(uname -m)"
identity="${ONEBOARD_CODESIGN_IDENTITY:--}"
mkdir -p "$bin" "$res" "$cache"
if [ "$identity" != "-" ]; then
    probe="$(mktemp "$cache/signature.XXXXXX")"
    trap 'rm -f "$probe"' EXIT
    cp /usr/bin/true "$probe"
    codesign --force --sign "$identity" "$probe"
    assessment="$(spctl --assess --type execute -vv "$probe" 2>&1 || true)"
    if grep -Eq 'CSSMERR_TP_CERT_REVOKED|CSSMERR_TP_CERT_EXPIRED' <<<"$assessment"; then
        echo 'The signing certificate has expired or been revoked.' >&2
        exit 1
    fi
fi
CHANNEL_FLAG=""
if [[ "${2:-}" == "--store-probe" ]]; then
    CHANNEL_FLAG="-DONEBOARD_MAC_APP_STORE"
else
case "$arch" in
  arm64) archive=mac.tar.xz; sha=b6f17920b4240940461dac8ef4009891881ac44d2a5ead625ede2ec8472185dd ;;
  x86_64) archive=mac-x64.tar.xz; sha=3af68b124052da7fc2a246c96b0bea6a68bfee389baa788f4cead1a133445586 ;;
  *) exit 1 ;;
esac
if ! echo "$sha  $cache/$archive" | shasum -a 256 -c - >/dev/null 2>&1; then
    curl --fail --silent --show-error --location --retry 3 --max-time 120 \
        "https://github.com/ip7z/7zip/releases/download/26.06/7z2606-$archive" -o "$cache/$archive"
fi
echo "$sha  $cache/$archive" | shasum -a 256 -c -
tar xf "$cache/$archive" -C "$cache" 7zz License.txt
cp "$cache/7zz" "$bin/7zz"
cp "$cache/License.txt" "$res/7-Zip-License.txt"
echo '7-Zip 26.06 source (LGPL and unRAR restriction): https://github.com/ip7z/7zip/releases/tag/26.06' > "$res/7-Zip-Source.txt"
fi
# Build the encoder for the host deployment target, independent of the local Homebrew SDK.
webp="$cache/webp-1.6.0-$arch"
source="$cache/libwebp-1.6.0.tar.gz"
if [ ! -f "$webp/lib/libwebp.a" ] || [ ! -f "$webp/lib/libsharpyuv.a" ]; then
    if [ ! -f "$source" ]; then
        curl -fsSL --retry 3 --max-time 120 -o "$source" \
            https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-1.6.0.tar.gz
    fi
    echo "e4ab7009bf0629fd11982d4c2aa83964cf244cffba7347ecd39019a9e38c4564  $source" | shasum -a 256 -c -
    tar xf "$source" -C "$cache"
    (cd "$cache/libwebp-1.6.0"
     export MACOSX_DEPLOYMENT_TARGET=15.0
     ./configure --prefix="$webp" --disable-shared --enable-static --disable-experimental \
         --disable-jpeg --disable-png --disable-tiff --disable-gif --disable-wic --disable-sdl --disable-gl
     make -j 4
     make install
     cp COPYING "$webp/")
fi
cp "$webp/COPYING" "$res/libwebp-LICENSE.txt"
if [[ -z "$CHANNEL_FLAG" ]]; then
(cd "$repo/CoreRust" && nice -n 10 cargo build --release -j 4 --locked -p oneboard-files)
cp "$repo/CoreRust/target/release/oneboard-files" "$bin/"
fi
cp "$plugin/Info.plist" "$bundle/Contents/"
swift_flags=(-O -j 4)
if [[ "${2:-}" == "--store-probe" ]]; then swift_flags=(-Onone -j 4 -DONEBOARD_MAC_APP_STORE); fi
CLANG_MODULE_CACHE_PATH="$repo/.build-work/swift-module-cache" xcrun swiftc "${swift_flags[@]}" -sdk "$sdk" -parse-as-library -swift-version 5 -target "$arch-apple-macosx15.0" \
    -Xlinker -bundle -module-name FileProcessing \
    "$plugin/../_SDK/OneBoardPluginSDK.swift" "$plugin/../_SDK/VideoExport.swift" \
    "$repo/OneBoard/Shared/FileIntegration/ArchiveSelection.swift" \
    "$repo/OneBoard/Core/Resources/ResourceManager.swift" "$plugin"/Sources/*.swift \
    -import-objc-header "$webp/include/webp/encode.h" -Xcc "-I$webp/include" \
    "$webp/lib/libwebp.a" "$webp/lib/libsharpyuv.a" -o "$bin/FileProcessing"
if [[ -n "$CHANNEL_FLAG" ]]; then exit 0; fi
for file in "$bin/7zz" "$bin/oneboard-files" "$bundle"; do
    codesign --force --sign "$identity" "$file"
done
codesign --verify --deep --strict "$bundle"

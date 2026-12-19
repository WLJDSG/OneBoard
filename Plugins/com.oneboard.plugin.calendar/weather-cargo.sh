#!/bin/bash
# Use matching upstream rustc, std and Cargo. A deployment flag cannot lower a prebuilt std's minimum OS.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
cache="$repo/.build-work/rust-macos"
version=1.98.0
# From https://static.rust-lang.org/dist/channel-rust-1.98.0.toml
case "$(uname -m)" in
    arm64)
        host=aarch64-apple-darwin
        compiler=287edbc2e285b9c23ef7b085413b90cb8539909eda9c4b49f2a55ec0b52819d4
        std=48c05269ed36fb5f0a8438065156891fe59fcb868d90cfed9b7209540d54b2ce
        cargo=2c2a8bbf3cba4353c0ca2cf1ba8280603f3ca82ceebb538fee4a1a987147f743 ;;
    x86_64)
        host=x86_64-apple-darwin
        compiler=c82d8f536955a9d6fc4465637fce5dcacf1d3913a98b5eb7edd9ead5a8b3f509
        std=8923fa9d0e0407b8a492e59d568e7aceff75949e1eee2e3e1b60e174373890cb
        cargo=3526be8588e7f80cf0604ce184dd8af89798786e389d5deea4ae4ffe2f104265 ;;
    *) echo "Unsupported macOS architecture" >&2; exit 1 ;;
esac
prefix="$cache/$version-$host"

install_component() {
    local name="$1-$version-$host" checksum="$2"
    local archive="$cache/$name.tar.xz"
    if ! echo "$checksum  $archive" | shasum -a 256 -c - >/dev/null 2>&1; then
        curl -fsSL --retry 3 --max-time 180 "https://static.rust-lang.org/dist/2026-08-20/$name.tar.xz" -o "$tmp/download"
        echo "$checksum  $tmp/download" | shasum -a 256 -c -
        mv "$tmp/download" "$archive"
    fi
    tar xf "$archive" -C "$tmp"
    "$tmp/$name/install.sh" --prefix="$tmp/toolchain" --disable-ldconfig
}

if [[ ! -d "$prefix" ]]; then
    mkdir -p "$cache"
    tmp="$(mktemp -d "$cache/install.XXXXXXXX")"
    trap 'rm -rf "$tmp"' EXIT
    install_component rustc "$compiler"
    install_component rust-std "$std"
    install_component cargo "$cargo"
    mv "$tmp/toolchain" "$prefix"
fi

# rust-objcopy searches the target lib directory for the compiler's bundled LLVM.
llvm="$prefix/lib/rustlib/$host/lib/libLLVM.dylib"
if [[ ! -e "$llvm" && -f "$prefix/lib/libLLVM.dylib" ]]; then
    ln -s ../../../libLLVM.dylib "$llvm"
fi

cd "$repo/CoreRust"
export PATH="$prefix/bin:$PATH"
export RUSTC="$prefix/bin/rustc" RUSTDOC="$prefix/bin/rustdoc"
export MACOSX_DEPLOYMENT_TARGET=15.0
export CARGO_TARGET_DIR="$cache/weather-$host"
nice -n 10 "$prefix/bin/cargo" "${1:-build}" --target "$host" --locked --release -j 4 -p oneboard-weather
if [[ "${1:-build}" == build && -n "${2:-}" ]]; then
    cp "$CARGO_TARGET_DIR/$host/release/liboneboard_weather.a" "$2"
fi

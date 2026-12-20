#!/bin/bash
# All binary inputs stay in the project cache. Only the remote engine links WebRTC.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
vendor="$repo/.build-work/remote/Vendor"
mkdir -p "$vendor"
fetch_verified() {
    local dst="$vendor/${1##*/}"
    if ! echo "$2  $dst" | shasum -a 256 -c - >/dev/null 2>&1; then
        local tmp
        tmp="$(mktemp "$vendor/fetch.XXXXXX")"
        curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --retry 2 --max-time 180 "$1" -o "$tmp"
        echo "$2  $tmp" | shasum -a 256 -c -
        mv "$tmp" "$dst"
    fi
}
# https://github.com/stasel/WebRTC/blob/159.0.0/Package.swift
fetch_verified https://github.com/stasel/WebRTC/releases/download/159.0.0/WebRTC-M159.xcframework.zip 34c3be7fbb40818e1f56215d58998811771692c8324d4583a1237ecc6fbaffa7
if [[ ! -f "$vendor/WebRTC.xcframework/Info.plist" ]]; then
    ditto -x -k "$vendor/WebRTC-M159.xcframework.zip" "$vendor"
fi
# Pinned official Rust distributions. Reuse cached artifacts, never change the user's toolchain.
case "$(uname -m)" in
arm64) host=aarch64-apple-darwin
  compiler=287edbc2e285b9c23ef7b085413b90cb8539909eda9c4b49f2a55ec0b52819d4
  std=48c05269ed36fb5f0a8438065156891fe59fcb868d90cfed9b7209540d54b2ce
  cargo=2c2a8bbf3cba4353c0ca2cf1ba8280603f3ca82ceebb538fee4a1a987147f743 ;;
x86_64) host=x86_64-apple-darwin
  compiler=c82d8f536955a9d6fc4465637fce5dcacf1d3913a98b5eb7edd9ead5a8b3f509
  std=8923fa9d0e0407b8a492e59d568e7aceff75949e1eee2e3e1b60e174373890cb
  cargo=3526be8588e7f80cf0604ce184dd8af89798786e389d5deea4ae4ffe2f104265 ;;
*) exit 2 ;;
esac
prefix="$vendor/rust-1.98.0-$host"
install_component() {
    local name="$1-1.98.0-$2" checksum="$3"
    local archive="$name.tar.xz"
    local cached="$repo/.build-work/rust-macos/$archive"
    if [[ -e "$cached" && ! -e "$vendor/$archive" ]]; then
        cp -c "$cached" "$vendor/$archive" || cp "$cached" "$vendor/$archive"
    fi
    fetch_verified "https://static.rust-lang.org/dist/2026-08-20/$archive" "$checksum"
    local temp
    temp="$(mktemp -d "$vendor/unpack.XXXXXXXX")"
    tar xf "$vendor/$archive" -C "$temp"
    "$temp/$name/install.sh" --prefix="$prefix" --disable-ldconfig >/dev/null
    rm -rf "$temp"
}
if [[ ! -e "$prefix/.ready" ]]; then
    install_component rustc "$host" "$compiler"
    install_component rust-std "$host" "$std"
    install_component cargo "$host" "$cargo"
    touch "$prefix/.ready"
fi
# rust-lld and rust-objcopy look for the toolchain LLVM next to the host libraries.
llvm="$prefix/lib/rustlib/$host/lib/libLLVM.dylib"
if [[ -f "$prefix/lib/libLLVM.dylib" && ! -e "$llvm" ]]; then
    ln -s ../../../libLLVM.dylib "$llvm"
fi
if [[ -n "${1:-}" && ! -d "$prefix/lib/rustlib/$1/lib" ]]; then
    case "$1" in
    aarch64-apple-ios) install_component rust-std "$1" 8761fb83dfa3ad3e783ac65db6ff97e183183ca5ff3b9cebc03922becccd0233 ;;
    aarch64-apple-ios-sim) install_component rust-std "$1" 39e6510185761125622e6c08cf612496c9759917bc5b8dd501780fc6303117da ;;
    wasm32-unknown-unknown) install_component rust-std "$1" 3bb537c09555b96020a38a3a8810c38908b194eff3c2cb6184a45dda5c6828de ;;
    *) exit 2 ;;
    esac
fi

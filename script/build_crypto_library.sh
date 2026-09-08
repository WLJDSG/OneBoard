#!/bin/bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION=3.6.3
ARCH="$(uname -m)"
PREFIX="$ROOT_DIR/build/openssl-$VERSION-$ARCH"
if [ -f "$PREFIX/lib/libcrypto.a" ]; then exit 0; fi
WORK="$ROOT_DIR/build/openssl-source-$VERSION-$ARCH"
mkdir -p "$WORK"
curl -fLsS --retry 2 "https://www.openssl.org/source/openssl-$VERSION.tar.gz" -o "$WORK/source.tar.gz"
printf '%s  %s\n' 243a86649cf6f23eeb6a2ff2456e09e5d77dd9018a54d3d96b0c6bdd6ba6c7f1 "$WORK/source.tar.gz" | shasum -a 256 -c -
tar -xzf "$WORK/source.tar.gz" -C "$WORK"
cd "$WORK/openssl-$VERSION"
if [ "$ARCH" = arm64 ]; then TARGET=darwin64-arm64-cc; else TARGET=darwin64-x86_64-cc; fi
./Configure "$TARGET" no-shared no-module no-tests no-apps --prefix="$PREFIX" --libdir=lib -mmacosx-version-min=15.0
make -j 6 build_libs
make install_dev
cp LICENSE.txt "$ROOT_DIR/ThirdPartyNotices/OpenSSL-LICENSE.txt"

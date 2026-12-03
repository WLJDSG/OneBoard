#!/bin/bash
set -euo pipefail
capture_repo="$(cd "$(dirname "$0")/.." && pwd)"
capture_cache="$capture_repo/.build-work/capture-runtime"
capture_arch="$(uname -m)"
case "$capture_arch" in
  arm64) capture_sha="0a09ee3b82569e8985aff8186e4792618b8e5d0c766098db093d09a87d4b013a" ;;
  x86_64) capture_sha="7998187f5a0d399ab796af4523d3ad830ebe690726a41bc3e1df47a8e477a641" ;;
  *) echo "Capture runtime has not been locked for architecture: $capture_arch" >&2; exit 1 ;;
esac
capture_archive="$capture_cache/mitmproxy-12.2.3-macos-$capture_arch.tar.gz"
mkdir -p "$capture_cache"
if [ ! -f "$capture_archive" ]; then
  curl --fail --location --retry 2 "https://downloads.mitmproxy.org/12.2.3/mitmproxy-12.2.3-macos-$capture_arch.tar.gz" -o "$capture_archive.partial"
  mv "$capture_archive.partial" "$capture_archive"
fi
capture_actual="$(shasum -a 256 "$capture_archive" | awk '{print $1}')"
if [ "$capture_actual" != "$capture_sha" ]; then
  echo "Capture runtime checksum mismatch; refusing to package" >&2; exit 1
fi
capture_runtime="$capture_cache/runtime-$capture_arch"
if [ ! -d "$capture_runtime/mitmproxy.app" ]; then
  mkdir -p "$capture_runtime"
  tar -xzf "$capture_archive" -C "$capture_runtime"
fi
# 开发快速通道：已解压且校验和通过时，跳过对 139MB 运行时的深签名校验与版本探测。
if [ "${ONEBOARD_SKIP_CAPTURE_VERIFY:-0}" = "1" ]; then
  echo "Capture runtime already unpacked and checksum-verified; skipping deep signature check (development fast build)."
  exit 0
fi
/usr/bin/codesign --verify --deep --strict "$capture_runtime/mitmproxy.app"
"$capture_runtime/mitmproxy.app/Contents/MacOS/mitmdump" --version

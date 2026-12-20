#!/bin/bash
set -euo pipefail
plugin="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$plugin/../.." && pwd)"
host="$(rustc -vV | sed -n 's/^host: //p')"
target="${1:-$host}"
bash "$plugin/dependencies.sh" "$target"
export PATH="$repo/.build-work/remote/Vendor/rust-1.98.0-$host/bin:$PATH"
export MACOSX_DEPLOYMENT_TARGET=15.0 IPHONEOS_DEPLOYMENT_TARGET=18.0
export CARGO_TARGET_DIR="$repo/.build-work/remote/Rust"
cd "$repo/CoreRust"
nice -n 10 cargo "${2:-build}" --locked --release --target "$target" -j 4 -p oneboard-remote

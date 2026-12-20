#!/bin/bash
# Offline simulator fixture. Use only the already prepared WebRTC and Rust artifacts.
set -euo pipefail
cd "$(dirname "$0")/.."
repo="$(cd ../.. && pwd)"
cache="$repo/.build-work/remote"
arch="$(uname -m)"
case "$arch" in
    arm64) target=aarch64-apple-darwin ;;
    x86_64) target=x86_64-apple-darwin ;;
    *) exit 2 ;;
esac
vendor="$cache/Vendor/WebRTC.xcframework/macos-x86_64_arm64"
core="$cache/Rust/$target/release/liboneboard_remote.a"
if [[ ! -f "$core" || ! -d "$vendor/WebRTC.framework" ]]; then
    echo "Prepare the Mac remote-desktop build dependencies before running this fixture." >&2
    exit 2
fi
sdk="$(xcrun --sdk macosx --show-sdk-path)"
if [[ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]]; then
    sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
fi
mac=()
for source in Engine/Mac/*.swift; do
    [[ "$source" == */RemoteMacCapture.swift ]] || mac+=("$source")
done
nice -n 10 xcrun swiftc -j 4 -target "$arch-apple-macosx15.0" -parse-as-library -swift-version 5 \
    -sdk "$sdk" -F "$vendor" -framework WebRTC -Xlinker -rpath -Xlinker "$vendor" \
    -import-objc-header "$repo/CoreRust/crates/oneboard-remote/include/oneboard_remote.h" \
    "$core" Engine/{Shared,Cloud}/*.swift "${mac[@]}" Verification/{SyntheticCapture,MobileFixture}.swift \
    -o "$cache/MobileFixture" >&2
exec nice -n 10 "$cache/MobileFixture"

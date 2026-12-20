#!/bin/bash
# Serial, offline after dependencies have been prepared. No capture, TCC prompts or real cloud resources.
set -euo pipefail
cd "$(dirname "$0")/.."
repo="$(cd ../.. && pwd)"
cache="$repo/.build-work/remote"
arch="$(uname -m)"
case "$arch" in arm64) target=aarch64-apple-darwin ;; x86_64) target=x86_64-apple-darwin ;; *) exit 2 ;; esac
sdk="$(xcrun --show-sdk-path)"
if [[ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]]; then
    sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
fi
bash core.sh "$target" test
bash core.sh "$target"
bash core.sh wasm32-unknown-unknown
export ONEBOARD_REMOTE_WASM="$cache/Rust/wasm32-unknown-unknown/release/oneboard_remote.wasm"
node --test Cloudflare/service.test.mjs
node Cloudflare/stage.mjs
bash Engine/Provision/check.sh
bash Engine/Cloud/check-relay.sh
node --check Verification/probe.js
python3 -c 'import ast, pathlib; ast.parse(pathlib.Path("Verification/turn_probe.py").read_text())'
vendor="$cache/Vendor/WebRTC.xcframework/macos-x86_64_arm64"
base=(-j 4 -target "$arch-apple-macosx15.0" -parse-as-library -swift-version 5 -sdk "$sdk" -F "$vendor"
      -import-objc-header "$repo/CoreRust/crates/oneboard-remote/include/oneboard_remote.h"
      -framework WebRTC -Xlinker -rpath -Xlinker "$vendor"
      "$cache/Rust/$target/release/liboneboard_remote.a" Engine/{Shared,Cloud}/*.swift)
nice -n 10 xcrun swiftc "${base[@]}" Engine/Mac/*.swift -DREMOTE_POLICY_TESTS \
    Engine/Desktop/{ScreenSharingGuide,RemoteStyle,DepartureCheck}.swift Verification/{Loopback,PolicyChecks,ShortCodeChecks}.swift -o "$cache/Loopback"
"$cache/Loopback"
mac=()
for source in Engine/Mac/*.swift; do
    [[ "$source" == */RemoteMacCapture.swift ]] || mac+=("$source")
done
nice -n 10 xcrun swiftc "${base[@]}" "${mac[@]}" \
    -DREMOTE_EPHEMERAL_VAULT Verification/{StandbyChecks,SyntheticCapture}.swift -o "$cache/IsolatedStandbyChecks"
symbols="$(nm -u "$cache/IsolatedStandbyChecks")"
if grep -Eq '_SecItem(CopyMatching|Update|Add|Delete)' <<<"$symbols"; then
    echo 'Refusing to run standby checks with Keychain access' >&2
    exit 1
fi
"$cache/IsolatedStandbyChecks"

# Optional on a Mac with Bonjour permitted. No real capture, input, vault or cloud.
if [[ "${ONEBOARD_CHECK_DISCOVERY:-0}" == 1 ]]; then
    nice -n 10 xcrun swiftc "${base[@]}" "${mac[@]}" -DREMOTE_EPHEMERAL_VAULT \
        Verification/{DiscoveryChecks,SyntheticCapture}.swift -o "$cache/DiscoveryChecks"
    "$cache/DiscoveryChecks"
fi

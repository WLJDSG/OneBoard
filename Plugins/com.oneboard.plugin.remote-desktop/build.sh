#!/bin/bash
# Offline packaging once dependencies are cached. Never contacts a Cloudflare account.
set -euo pipefail
plugin="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$plugin/../.." && pwd)"
cache="$repo/.build-work/remote"
out="${1:-$cache/Distribution/com.oneboard.plugin.remote-desktop}"
arch="$(uname -m)"
case "$arch" in
  arm64) target=aarch64-apple-darwin ;;
  x86_64) target=x86_64-apple-darwin ;;
  *) exit 2 ;;
esac
cd "$plugin"
bash core.sh "$target"
node Cloudflare/stage.mjs --invitation-only
sdk="$(xcrun --show-sdk-path)"
if [[ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]]; then
  sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
fi
identity="${ONEBOARD_CODESIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identity="$(codesign -dv --verbose=4 /Applications/OneBoard.app 2>&1 | sed -n 's/^Authority=\(Apple Development: .*\)/\1/p' || true)"
fi
if [[ -z "$identity" || "$identity" == "-" ]]; then
  echo "需要设置 ONEBOARD_CODESIGN_IDENTITY 为有效的 Apple 开发签名。" >&2
  exit 2
fi
mkdir -p "$out"
stage="$(mktemp -d "$cache/Build.XXXXXXXX")"
trap 'if [[ $? == 0 ]]; then rm -rf "$stage"; else echo "Build failed in $stage" >&2; fi' EXIT
bundle="$stage/RemoteDesktop.bundle"
app="$bundle/Contents/Helpers/OneBoardRemote.app"
contents="$app/Contents"
vendor="$cache/Vendor/WebRTC.xcframework"
rtc="$vendor/macos-x86_64_arm64"
mkdir -p "$contents"/{MacOS,Frameworks,Resources} "$bundle/Contents/MacOS"
cp Info.plist "$bundle/Contents/"
cp Engine/Info.plist "$contents/"
ditto "$rtc/WebRTC.framework" "$contents/Frameworks/WebRTC.framework"
cp "$vendor/LICENSE" "$contents/Resources/WebRTC-LICENSE"
cp "$repo/OneBoard/Resources/AppIcon.icns" "$contents/Resources/AppIcon.icns"
ditto "$cache/WorkerInvitation" "$contents/Resources/WorkerInvitation"
base=(-sdk "$sdk" -swift-version 5 -parse-as-library -target "$arch-apple-macosx15.0" -O -j 4)
nice -n 10 xcrun swiftc "${base[@]}" -module-name OneBoardRemote \
  -F "$rtc" -framework WebRTC -framework IOKit -framework ColorSync \
  -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' \
  -import-objc-header "$repo/CoreRust/crates/oneboard-remote/include/oneboard_remote.h" \
  "$cache/Rust/$target/release/liboneboard_remote.a" \
  SharedBridge/*.swift Engine/{Cloud,Shared,Mac,Desktop,Provision}/*.swift -o "$contents/MacOS/OneBoardRemote"
nice -n 10 xcrun swiftc "${base[@]}" -module-name RemoteDesktopPlugin -Xlinker -bundle \
  -framework AppKit -framework SwiftUI -framework Security -framework UniformTypeIdentifiers -framework CoreImage \
  ../_SDK/OneBoardPluginSDK.swift SharedBridge/*.swift Engine/Desktop/{RemoteDeviceArt,RemoteLandscape}.swift Sources/*.swift -o "$bundle/Contents/MacOS/RemoteDesktop"
sign=(--force --timestamp=none --sign "$identity")
codesign "${sign[@]}" "$contents/Frameworks/WebRTC.framework"
appsign=(--options runtime)
if [[ -n "${ONEBOARD_REMOTE_PROFILE:-}" ]]; then
  cp "$ONEBOARD_REMOTE_PROFILE" "$contents/embedded.provisionprofile"
  security cms -D -i "$contents/embedded.provisionprofile" -o "$stage/profile.plist"
  python3 - "$stage/profile.plist" "$stage/engine.entitlements" "$contents/Info.plist" <<'PY'
import datetime, pathlib, plistlib, sys
profile, output, info = map(pathlib.Path, sys.argv[1:])
data = plistlib.loads(profile.read_bytes())
ent = data["Entitlements"]
team = data["TeamIdentifier"][0]
identifier = team + ".com.oneboard.remote.engine"
container = "iCloud.com.oneboard.mac"
if (ent.get("com.apple.application-identifier") != identifier or
    data["ExpirationDate"].replace(tzinfo=datetime.timezone.utc) <= datetime.datetime.now(datetime.timezone.utc) or
    container not in ent.get("com.apple.developer.icloud-container-identifiers", []) or
    not {"CloudKit", "*"}.intersection(ent.get("com.apple.developer.icloud-services", []))):
    sys.exit("The remote engine requires a current CloudKit profile for the exact bundle ID.")
output.write_bytes(plistlib.dumps({
    "com.apple.application-identifier":identifier, "com.apple.developer.team-identifier":team,
    "com.apple.developer.icloud-container-identifiers":[container],
    "com.apple.developer.icloud-services":["CloudKit"]
}))
properties = plistlib.loads(info.read_bytes())
properties["OneBoardCloudSyncAvailable"] = True
info.write_bytes(plistlib.dumps(properties))
PY
  appsign+=(--entitlements "$stage/engine.entitlements")
fi
codesign "${sign[@]}" "${appsign[@]}" "$app"
codesign "${sign[@]}" "$bundle"
codesign --verify --strict --deep "$bundle"
for item in "$bundle" "$app"; do
  stamp="$(codesign -dv --verbose=4 "$item" 2>&1)"
  if ! grep -Eq '^TeamIdentifier=[A-Z0-9]{10}$' <<< "$stamp"; then
    echo "No Apple team signature on $item" >&2
    exit 3
  fi
done
if [[ -e "$out/RemoteDesktop.bundle" ]]; then
  mv "$out/RemoteDesktop.bundle" "$stage/Previous.bundle"
fi
mv "$bundle" "$out/"
if [[ $# == 0 ]]; then
  cp manifest.json "$out/"
  archive="$cache/Distribution/com.oneboard.plugin.remote-desktop-0.2.3.obplugin.zip"
  ditto -c -k --sequesterRsrc --keepParent "$out" "$stage/package.zip"
  ditto -x -k "$stage/package.zip" "$stage/verify"
  codesign --verify --strict --deep "$stage/verify/com.oneboard.plugin.remote-desktop/RemoteDesktop.bundle"
  standalone="$cache/Distribution/OneBoardRemote-macOS-$arch.zip"
  helper="$out/RemoteDesktop.bundle/Contents/Helpers/OneBoardRemote.app"
  ditto -c -k --sequesterRsrc --keepParent "$helper" "$stage/standalone.zip"
  ditto -x -k "$stage/standalone.zip" "$stage/standalone-check"
  codesign --verify --strict --deep "$stage/standalone-check/OneBoardRemote.app"
  cmp "$helper/Contents/MacOS/OneBoardRemote" \
      "$stage/standalone-check/OneBoardRemote.app/Contents/MacOS/OneBoardRemote"
  mv "$stage/package.zip" "$archive"
  mv "$stage/standalone.zip" "$standalone"
  shasum -a 256 "$archive" "$standalone"
fi

#!/bin/bash
# Local sandbox experiment only. Never install, launch, or upload.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
cache="$root/.build-work/mas"
mkdir -p "$cache"
wait_for_build_slot() {
    local deadline=$((SECONDS + ${ONEBOARD_PROBE_WAIT:-600}))
    while pgrep -x 'xcodebuild|swift-build|swift-test|cargo|swift-frontend' >/dev/null; do
        if (( SECONDS >= deadline )); then echo "$1 未验，另有构建" >&2; exit 75; fi
        sleep 3
    done
}
wait_for_build_slot OneBoard
python3 script/check_channels.py
build=(nice -n 10 swift build --package-path OneBoard --scratch-path "$cache/host" -j 4
       --disable-automatic-resolution --product OneBoard -Xswiftc -DONEBOARD_MAC_APP_STORE)
"${build[@]}"
bin=$("${build[@]}" --show-bin-path)
stage=$(mktemp -d "$cache/probe.XXXXXXXX")
app="$stage/OneBoardStoreProbe.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp "$bin/OneBoard" "$contents/MacOS/"
cp OneBoard/Resources/{AppIcon.icns,PrivacyInfo.xcprivacy} LICENSE "$contents/Resources/"
for dependency in GRDB.swift KeyboardShortcuts LaunchAtLogin; do
    cp "$cache/host/checkouts/$dependency/"[Ll][Ii][Cc][Ee][Nn][Ss][Ee] "$contents/Resources/$dependency-LICENSE.txt"
done
for resource in GRDB_GRDB.bundle KeyboardShortcuts_KeyboardShortcuts.bundle; do
    ditto "$bin/$resource" "$contents/Resources/$resource"
done
python3 - "$contents" "$stage/probe.entitlements" <<'PY'
import pathlib, plistlib, sys
contents = pathlib.Path(sys.argv[1])
info = plistlib.loads(pathlib.Path("OneBoard/Resources/Info.plist").read_bytes())
for key in ("CFBundleURLTypes", "NSServices", "OneBoardPluginMarketplacePublicKey", "NSAppleEventsUsageDescription"):
    info.pop(key, None)
info.update(CFBundleIdentifier="invalid.oneboard.storeprobe", CFBundleExecutable="OneBoard",
            CFBundleName="OneBoardStoreProbe", CFBundleDisplayName="OneBoard Store Probe",
            LSMinimumSystemVersion="15.0",
            NSMicrophoneUsageDescription="录屏时打开麦克风选项，可将你的讲解录入视频。")

import json
plan = json.loads(pathlib.Path("script/channels.json").read_text())
info["OneBoardOptInModules"] = sorted("com.oneboard.plugin." + name for name, item in plan["plugins"].items()
                                     if item["store"] == "embedded")
(contents / "Info.plist").write_bytes(plistlib.dumps(info))
keys = plan["storeEntitlements"]
pathlib.Path(sys.argv[2]).with_suffix(".modules").write_text("".join(
    name+" "+item["entry"]+"\n" for name, item in plan["plugins"].items() if item["store"] == "embedded"))
pathlib.Path(sys.argv[2]).write_bytes(plistlib.dumps({"com.apple.security."+k:True for k in keys}))
PY
while read -r module entry; do
    wait_for_build_slot "$module"
    id="com.oneboard.plugin.$module"
    destination="$contents/PlugIns"
    mkdir -p "$destination"
    ONEBOARD_CODESIGN_IDENTITY=- ONEBOARD_MODULE_CACHE="$cache/modules" nice -n 10 bash "Plugins/$id/build.sh" "$destination" --store-probe < /dev/null
    bundle="$destination/$entry"
    mkdir -p "$bundle/Contents/Resources"
    python3 -B - "Plugins/$id/manifest.json" "$bundle/Contents/Resources/manifest.json" <<'PYTHON'
import json, pathlib, sys
sys.path.insert(0, "script")
from check_channels import store_manifest
manifest = store_manifest(json.loads(pathlib.Path(sys.argv[1]).read_text()))
pathlib.Path(sys.argv[2]).write_text(json.dumps(manifest, ensure_ascii=False))
PYTHON
    if [[ "$module" == calendar ]]; then
        cp "Plugins/$id/Vendor/LunarSwift/LICENSE" "$bundle/Contents/Resources/LunarSwift-LICENSE.txt"
    fi
    codesign --force --sign - "$bundle"
    codesign --verify --strict "$bundle"
done < "$stage/probe.modules"
codesign --force --sign - --options runtime --entitlements "$stage/probe.entitlements" "$app"
python3 script/check_channels.py --probe "$app"
echo "$app"

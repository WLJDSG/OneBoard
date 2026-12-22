#!/bin/bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DMG_PATH="${1:?usage: verify_dmg.sh image.dmg}"
MOUNT_DIR="$(mktemp -d "$ROOT_DIR/.build-work/dmg-verify.XXXXXX")"
BOOKMARK_FILE="$MOUNT_DIR.bookmark"
MOUNTED=0
cleanup() {
    if [ "$MOUNTED" = 1 ]; then
        hdiutil detach "$MOUNT_DIR" >/dev/null || return 1
    fi
    rm -f "$BOOKMARK_FILE"
    rmdir "$MOUNT_DIR"
}
trap cleanup EXIT
hdiutil attach -readonly -nobrowse -mountpoint "$MOUNT_DIR" "$DMG_PATH" >/dev/null
MOUNTED=1
codesign --verify --deep --strict "$MOUNT_DIR/OneBoard.app"
"$ROOT_DIR/.build-work/dmg-tools/bin/python" - "$MOUNT_DIR" "$BOOKMARK_FILE" <<'PY'
from pathlib import Path
from ds_store import DSStore
import hashlib
import json
import os
import plistlib
import re
import subprocess
import sys
import tarfile

root = Path(sys.argv[1])
bridge = root / 'OneBoard.app/Contents/Helpers/OneBoardMCP'
assert bridge.is_file() and not bridge.is_symlink() and os.access(bridge, os.X_OK), bridge
if os.environ.get('ONEBOARD_ALLOW_ADHOC_SIGN') != '1':
    dr_targets = [
        root / 'OneBoard.app',
        bridge,
        root / 'OneBoard.app/Contents/Frameworks/OneBoardAutomation.dylib',
        root / 'OneBoard.app/Contents/PlugIns/OneBoardWidgets.appex',
        root / 'OneBoard.app/Contents/PlugIns/OneBoardFinderSync.appex',
        root / 'OneBoard.app/Contents/PlugIns/OneBoardFolderPreview.appex',
        root / 'OneBoard.app/Contents/Library/LoginItems/LaunchAtLoginHelper.app',
    ]
    observed_teams = set()
    for target in dr_targets:
        out = subprocess.check_output(
            ['codesign', '-dvvv', '-r', '-', str(target)],
            stderr=subprocess.STDOUT,
            text=True,
        )
        team_match = re.search(r'^TeamIdentifier=(.+)$', out, re.MULTILINE)
        if target == bridge:
            assert re.search(r'^Identifier=com\.oneboard\.mac\.mcp$', out, re.MULTILINE), 'MCP bridge identifier'
            assert '(runtime)' in out, 'MCP bridge needs hardened runtime'
            subprocess.run(['codesign', '--verify', '--strict', str(target)], check=True)
        assert team_match and team_match.group(1) != 'not set', f'Missing TeamIdentifier for {target}:\n{out}'
        team_id = team_match.group(1).strip()
        observed_teams.add(team_id)
        dr_match = re.search(r'^designated => (.+)$', out, re.MULTILINE)
        assert dr_match, f'Missing designated requirement for {target}:\n{out}'
        dr_line = dr_match.group(1)
        assert 'cdhash ' not in dr_line, f'Unstable cdhash designated requirement for {target}: {dr_line}'
        if re.search(r'^Authority=Apple Root CA$', out, re.MULTILINE):
            expected_ou = f'certificate leaf[subject.OU] = "{team_id}"'
            assert expected_ou in dr_line, f'Expected {expected_ou} in designated requirement for {target}: {dr_line}'
    assert len(observed_teams) == 1, f'Mismatched TeamIdentifiers across bundles: {observed_teams}'
visible = sorted(p.name for p in root.iterdir() if not p.name.startswith('.'))
assert visible == ['OneBoard.app', '应用程序'], visible
assert os.readlink(root / '应用程序') == '/Applications'
extension = root / 'OneBoard.app/Contents/PlugIns/OneBoardFolderPreview.appex/Contents'
info = plistlib.loads((extension / 'Info.plist').read_bytes())
host = plistlib.loads((root / 'OneBoard.app/Contents/Info.plist').read_bytes())
assert info['CFBundleIdentifier'] == host['CFBundleIdentifier'] + '.folder-preview'
assert (extension / 'MacOS' / info['CFBundleExecutable']).is_file()
assert {'public.folder', 'public.directory', 'net.daringfireball.markdown', 'public.json'}.issubset(set(info['NSExtension']['NSExtensionAttributes']['QLSupportedContentTypes']))
entitlements = plistlib.loads(subprocess.check_output(
    ['codesign', '-d', '--xml', '--entitlements', '-', str(extension.parent)], stderr=subprocess.DEVNULL))
assert entitlements == {
    'com.apple.security.app-sandbox': True,
    'com.apple.security.files.user-selected.read-only': True,
    'com.apple.security.temporary-exception.mach-lookup.global-name': ['com.apple.quicklook.ThumbnailsAgent'],
    'com.apple.security.temporary-exception.mach-lookup.local-name': ['com.apple.coredrag'],
}, entitlements
with DSStore.open(str(root / '.DS_Store'), 'r') as store:
    assert store['OneBoard.app']['Iloc'] == (180, 218)
    assert store['应用程序']['Iloc'] == (480, 218)
    window = store['.']['bwsp']
    assert window['WindowBounds'] == '{{240, 160}, {660, 460}}'
    assert not window['ShowToolbar'] and not window['ShowSidebar'] and not window['ShowStatusBar']
    assert store['.']['icvp']['backgroundType'] == 2
    Path(sys.argv[2]).write_bytes(store['.']['pBBk'].to_bytes())
print('Verified: two visible icons, Applications link, Finder layout, app signature, and stable Team-ID designated requirements.')
PY

swift "$ROOT_DIR/script/dmg_bookmark.swift" verify "$BOOKMARK_FILE" "$MOUNT_DIR/.background.tiff"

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
import sys
import tarfile

root = Path(sys.argv[1])
visible = sorted(p.name for p in root.iterdir() if not p.name.startswith('.'))
assert visible == ['OneBoard.app', '应用程序'], visible
assert os.readlink(root / '应用程序') == '/Applications'
with DSStore.open(str(root / '.DS_Store'), 'r') as store:
    assert store['OneBoard.app']['Iloc'] == (180, 218)
    assert store['应用程序']['Iloc'] == (480, 218)
    window = store['.']['bwsp']
    assert window['WindowBounds'] == '{{240, 160}, {660, 460}}'
    assert not window['ShowToolbar'] and not window['ShowSidebar'] and not window['ShowStatusBar']
    assert store['.']['icvp']['backgroundType'] == 2
    Path(sys.argv[2]).write_bytes(store['.']['pBBk'].to_bytes())
with tarfile.open(root / '.support/OneBoard-Source.tar.gz') as archive:
    manifest = json.load(archive.extractfile('OneBoard-Source/SOURCE-SHA256.json'))
    for path, expected in manifest.items():
        actual = hashlib.sha256(archive.extractfile('OneBoard-Source/' + path).read()).hexdigest()
        assert actual == expected, path
print('Verified: two visible icons, Applications link, Finder layout, source archive and app signature.')
PY

swift "$ROOT_DIR/script/dmg_bookmark.swift" verify "$BOOKMARK_FILE" "$MOUNT_DIR/.background.tiff"

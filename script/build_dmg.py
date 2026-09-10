"""Build the installer and use a native, portable Finder background bookmark."""
from pathlib import Path
import subprocess
import sys
import tempfile
from dmgbuild import build_dmg
from ds_store import DSStore
from mac_alias import Bookmark

root = Path(__file__).resolve().parent.parent
mount = None

def remember_mount(mount_point, options):
    global mount
    mount = Path(mount_point)

def finish_background(event):
    if event.get('type') != 'operation::finished' or event.get('operation') != 'dsstore::create':
        return
    with tempfile.TemporaryDirectory(dir=root / '.build-work') as temporary:
        bookmark_file = Path(temporary) / 'background.bookmark'
        subprocess.run(['swift', str(root / 'script/dmg_bookmark.swift'), 'create',
                        str(mount / '.background.tiff'), str(bookmark_file)], check=True)
        native = Bookmark.from_bytes(bookmark_file.read_bytes())
        # Keep only the target volume/file information, not the build Mac or backing-image paths.
        target = native.tocs[0][1]
        target.pop(0x2040, None)  # Backing volume TOC reference.
        target.pop(0xF080, None)  # Never distribute a sandbox extension.
        portable = Bookmark([(1, target)])
        with DSStore.open(str(mount / '.DS_Store'), 'r+') as store:
            store['.']['pBBk'] = portable

build_dmg(sys.argv[1], 'OneBoard', settings_file=str(root / 'script/dmg_settings.py'),
          settings={'create_hook': remember_mount}, defines={'root': str(root)}, callback=finish_background)

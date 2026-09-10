"""Deterministic Finder layout; no AppleScript or Finder preference mutation."""
from pathlib import Path

root = Path(defines['root'])
work = root / '.build-work'
format = 'UDZO'
filesystem = 'HFS+'
files = [str(work / 'OneBoard.app'), str(work / 'dmg-support' / '.support')]
symlinks = {'应用程序': '/Applications'}
icon = str(root / 'OneBoard/Resources/AppIcon.icns')
background = str(work / 'dmg-artwork' / 'installer.tiff')
# Leave room for Finder window chrome, including a user-enabled status bar.
window_rect = ((240, 160), (660, 460))
icon_locations = {'OneBoard.app': (180, 218), '应用程序': (480, 218)}
icon_size = 88
text_size = 13
# FinderInfo on the signed app would fail strict codesign verification.
hide_extensions = []
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
sidebar_width = 0
default_view = 'icon-view'
include_icon_view_settings = True
include_list_view_settings = False
arrange_by = None
show_icon_preview = False

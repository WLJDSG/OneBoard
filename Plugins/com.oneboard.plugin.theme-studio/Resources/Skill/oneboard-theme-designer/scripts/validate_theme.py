#!/usr/bin/env python3
"""Zero-dependency validator for OneBoard theme directories (schema v2)."""
from __future__ import annotations

import json
import os
import re
import sys
from pathlib import Path

HEX_RE = re.compile(r"^#(?:[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$")
COLOR_KEYS = (
    "backgroundHex",
    "backgroundEndHex",
    "borderColorHex",
    "textColorHex",
    "accentHex",
    "darkBackgroundHex",
    "darkBackgroundEndHex",
    "darkBorderColorHex",
    "darkTextColorHex",
    "darkAccentHex",
    "shadowColorHex",
    "topAccentHex",
)


def is_safe_relative(rel: str) -> bool:
    if not rel or rel.startswith("/") or "\\" in rel:
        return False
    parts = Path(rel).parts
    return ".." not in parts and "." not in parts


def check_file(base: Path, rel: str, label: str, errors: list[str]) -> None:
    if not is_safe_relative(rel):
        errors.append(f"Unsafe relative path for {label}: {rel!r}")
        return
    target = base / rel
    if target.is_symlink():
        errors.append(f"Symlink rejected for {label}: {rel!r}")
    elif not target.is_file():
        errors.append(f"Missing asset file for {label}: {rel!r}")


def is_opaque_hex(val: str) -> bool:
    if len(val) == 7:
        return True
    if len(val) == 9:
        return int(val[7:9], 16) >= 0xC0
    return False


def check_override(ov: dict, scope: str, errors: list[str], warnings: list[str]) -> None:
    if not isinstance(ov, dict):
        errors.append(f"Override at {scope} is not an object")
        return
    for key in COLOR_KEYS:
        val = ov.get(key)
        if val is not None and (not isinstance(val, str) or not HEX_RE.match(val)):
            errors.append(f"Invalid hex color at {scope}.{key}: {val!r}")
    bg = ov.get("backgroundHex")
    if isinstance(bg, str) and HEX_RE.match(bg) and is_opaque_hex(bg) and not ov.get("darkBackgroundHex"):
        if not scope.startswith("pageOverrides.sidebar"):
            warnings.append(
                f"Opaque backgroundHex {bg} at {scope} has no darkBackgroundHex; may look harsh in dark mode."
            )
    txt = ov.get("textColorHex")
    if isinstance(txt, str) and HEX_RE.match(txt) and is_opaque_hex(txt) and not ov.get("darkTextColorHex"):
        if not scope.startswith("pageOverrides.sidebar"):
            warnings.append(
                f"Opaque textColorHex {txt} at {scope} has no darkTextColorHex; may reduce contrast in dark mode."
            )


def validate_theme_dir(theme_dir: Path) -> int:
    errors: list[str] = []
    warnings: list[str] = []

    json_path = theme_dir / "theme.json"
    css_path = theme_dir / "style.css"
    if not json_path.is_file():
        print(f"ERROR: Missing {json_path}", file=sys.stderr)
        return 1

    try:
        data = json.loads(json_path.read_text(encoding="utf-8"))
    except Exception as exc:
        print(f"ERROR: Invalid JSON in {json_path}: {exc}", file=sys.stderr)
        return 1

    if not isinstance(data, dict):
        print("ERROR: theme.json root must be an object", file=sys.stderr)
        return 1

    if not css_path.is_file():
        warnings.append("Missing style.css; Live Theme Canvas CSS tab will regenerate it on load.")

    for req in ("id", "name", "light", "dark"):
        if req not in data:
            errors.append(f"Missing required field: {req}")

    for mode in ("light", "dark"):
        palette = data.get(mode)
        if isinstance(palette, dict):
            for k, v in palette.items():
                if isinstance(v, str) and not HEX_RE.match(v):
                    errors.append(f"Invalid hex in {mode}.{k}: {v!r}")

    bg = data.get("background") or {}
    if isinstance(bg, dict):
        for key in ("wallpaperRelativePath", "darkWallpaperRelativePath", "mascotRelativePath"):
            rel = bg.get(key)
            if rel:
                check_file(theme_dir, rel, f"background.{key}", errors)

    custom_icons = data.get("customIcons") or {}
    if isinstance(custom_icons, dict):
        for target_id, spec in custom_icons.items():
            if not isinstance(spec, dict):
                errors.append(f"customIcons.{target_id} must be an object")
                continue
            if spec.get("kind") == "image":
                check_file(theme_dir, spec.get("value", ""), f"customIcons.{target_id}", errors)
            color_hex = spec.get("colorHex")
            if color_hex and (not isinstance(color_hex, str) or not HEX_RE.match(color_hex)):
                errors.append(f"Invalid hex in customIcons.{target_id}.colorHex: {color_hex!r}")

    stickers = data.get("stickers") or []
    if isinstance(stickers, list):
        for st in stickers:
            if not isinstance(st, dict):
                continue
            sid = st.get("id", "<unknown>")
            if st.get("kind") == "image":
                check_file(theme_dir, st.get("value", ""), f"sticker[{sid}]", errors)
            if st.get("layer") == "aboveContent":
                warnings.append(
                    f"Sticker {sid!r} uses layer='aboveContent'; consider 'behindContent' to avoid overlapping controls."
                )

    for role, ov in (data.get("roleOverrides") or {}).items():
        if role == "pageHeaderBar" and isinstance(ov, dict) and ov.get("backgroundHex"):
            warnings.append("roleOverrides.pageHeaderBar sets backgroundHex; may show a harsh bar over wallpapers.")
        check_override(ov, f"roleOverrides.{role}", errors, warnings)

    for page_id, role_map in (data.get("pageOverrides") or {}).items():
        if isinstance(role_map, dict):
            for role, ov in role_map.items():
                check_override(ov, f"pageOverrides.{page_id}.{role}", errors, warnings)

    for elem_id, ov in (data.get("elementOverrides") or {}).items():
        check_override(ov, f"elementOverrides.{elem_id}", errors, warnings)

    for cls_id, cls_obj in (data.get("styleClasses") or {}).items():
        if isinstance(cls_obj, dict) and "override" in cls_obj:
            check_override(cls_obj["override"], f"styleClasses.{cls_id}", errors, warnings)

    print(
        f"Theme: {data.get('id')} ({data.get('name')}) | schema v{data.get('schemaVersion', 1)} "
        f"| {len(custom_icons)} customIcons | {len(stickers)} stickers"
    )
    for w in warnings:
        print(f"WARN: {w}")
    for e in errors:
        print(f"ERROR: {e}")

    if errors:
        print(f"FAILED: {len(errors)} error(s), {len(warnings)} warning(s).")
        return 1
    print(f"OK: 0 error(s), {len(warnings)} warning(s).")
    return 0


def main() -> int:
    if len(sys.argv) != 2:
        print("Usage: validate_theme.py <theme-directory>", file=sys.stderr)
        return 2
    path = Path(sys.argv[1]).expanduser().resolve()
    if not path.is_dir():
        print(f"ERROR: Not a directory: {path}", file=sys.stderr)
        return 2
    return validate_theme_dir(path)


if __name__ == "__main__":
    sys.exit(main())

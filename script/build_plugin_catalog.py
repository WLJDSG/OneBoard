#!/usr/bin/env python3
"""Package OneBoard plugin directories into .obplugin.zip archives and emit a v2 catalog.json."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
import zipfile
from pathlib import Path
from typing import Any


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def format_size(num_bytes: int) -> str:
    if num_bytes < 1024:
        return f"{max(1, num_bytes)} B"
    if num_bytes < 1024 * 1024:
        return f"{max(1, round(num_bytes / 1024))} KB"
    return f"{num_bytes / (1024 * 1024):.1f} MB"


def zip_plugin_directory(plugin_dir: Path, output_zip: Path) -> None:
    if output_zip.exists():
        output_zip.unlink()
    ditto = Path("/usr/bin/ditto")
    if ditto.exists():
        subprocess.run(
            [str(ditto), "-c", "-k", "--sequesterRsrc", "--keepParent", str(plugin_dir), str(output_zip)],
            check=True,
        )
        return
    with zipfile.ZipFile(output_zip, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        root_name = plugin_dir.name
        for file_path in sorted(plugin_dir.rglob("*")):
            if file_path.is_dir():
                continue
            rel = file_path.relative_to(plugin_dir)
            zf.write(file_path, arcname=str(Path(root_name) / rel))


def build_catalog(
    plugins_dir: Path,
    output_dir: Path,
    base_url: str,
    verified: bool,
    revoked: list[str],
) -> dict[str, Any]:
    output_dir.mkdir(parents=True, exist_ok=True)
    items: list[dict[str, Any]] = []

    for child in sorted(plugins_dir.iterdir()):
        if not child.is_dir():
            continue
        manifest_path = child / "manifest.json"
        if not manifest_path.is_file():
            continue

        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        plugin_id = manifest["id"]
        version = manifest["version"]
        archive_name = f"{plugin_id}-{version}.obplugin.zip"
        archive_path = output_dir / archive_name
        zip_plugin_directory(child, archive_path)

        digest = sha256_file(archive_path)
        size_label = format_size(archive_path.stat().st_size)
        download_url = f"{base_url.rstrip('/')}/{archive_name}" if base_url else archive_path.resolve().as_uri()

        item: dict[str, Any] = {
            "id": plugin_id,
            "name": manifest["name"],
            "version": version,
            "pluginApiVersion": manifest.get("pluginApiVersion", 2),
            "author": manifest.get("author", "OneBoard Official"),
            "summary": manifest.get("summary", ""),
            "category": manifest.get("category", "developer"),
            "kind": manifest.get("kind", "js"),
            "icon": manifest.get("icon", "puzzlepiece.extension.fill"),
            "sizeLabel": size_label,
            "verified": verified,
            "permissions": manifest.get("permissions", []),
            "downloadURL": download_url,
            "sha256": digest,
        }
        for optional_key in (
            "requiredPluginIDs",
            "systemPermissions",
            "providedCapabilities",
            "optionalCapabilities",
            "expectedTeamID",
        ):
            if optional_key in manifest and manifest[optional_key] is not None:
                item[optional_key] = manifest[optional_key]

        items.append(item)

    catalog = {
        "schemaVersion": 2,
        "revoked": revoked,
        "plugins": items,
    }
    catalog_path = output_dir / "catalog.json"
    catalog_path.write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return catalog


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Package OneBoard plugins and generate a v2 catalog.json")
    parser.add_argument("--plugins-dir", required=True, type=Path, help="Directory containing plugin subdirectories with manifest.json")
    parser.add_argument("--output-dir", required=True, type=Path, help="Output directory for .obplugin.zip archives and catalog.json")
    parser.add_argument("--base-url", default="", help="Base URL prefix for downloadURL (defaults to local file:// URI)")
    parser.add_argument("--verified", action="store_true", help="Mark emitted catalog items as official verified plugins")
    parser.add_argument("--revoked", action="append", default=[], help="Plugin ID to include in the revoked list (repeatable)")
    args = parser.parse_args(argv)

    if not args.plugins_dir.is_dir():
        print(f"error: plugins directory not found: {args.plugins_dir}", file=sys.stderr)
        return 1

    catalog = build_catalog(
        plugins_dir=args.plugins_dir,
        output_dir=args.output_dir,
        base_url=args.base_url,
        verified=args.verified,
        revoked=args.revoked,
    )
    print(f"Generated {args.output_dir / 'catalog.json'} with {len(catalog['plugins'])} plugin(s).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

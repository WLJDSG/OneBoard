#!/usr/bin/env python3
"""Package OneBoard plugin directories into .obplugin.zip archives and emit a signed v2 catalog.json.

Supports both full builds and incremental single-plugin updates via --plugin and --existing-catalog.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path
from typing import Any


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def sign_file_ed25519(path: Path, private_key_b64: str) -> str:
    raw_key = base64.b64decode(private_key_b64.strip())
    payload = path.read_bytes()
    try:
        from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

        key = Ed25519PrivateKey.from_private_bytes(raw_key)
        return base64.b64encode(key.sign(payload)).decode("ascii")
    except ImportError:
        swift_code = (
            "import CryptoKit\n"
            "import Foundation\n"
            "let env = ProcessInfo.processInfo.environment\n"
            "let keyData = Data(base64Encoded: env[\"OB_SIGN_KEY\"]!)!\n"
            "let payload = try Data(contentsOf: URL(fileURLWithPath: env[\"OB_SIGN_FILE\"]!))\n"
            "let key = try Curve25519.Signing.PrivateKey(rawRepresentation: keyData)\n"
            "print(try key.signature(for: payload).base64EncodedString())\n"
        )
        env = dict(os.environ)
        env["OB_SIGN_KEY"] = private_key_b64.strip()
        env["OB_SIGN_FILE"] = str(path)
        with tempfile.TemporaryDirectory(prefix="oneboard-ed25519-") as tmp:
            src = Path(tmp) / "sign.swift"
            bin_path = Path(tmp) / "sign"
            src.write_text(swift_code, encoding="utf-8")
            compile_cmd = ["xcrun", "swiftc", "-O"]
            sdk_26 = Path("/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")
            if sdk_26.is_dir():
                compile_cmd.extend(["-sdk", str(sdk_26)])
            compile_cmd.extend([str(src), "-o", str(bin_path)])
            subprocess.run(compile_cmd, check=True, capture_output=True, text=True)
            result = subprocess.run(
                [str(bin_path)],
                env=env,
                check=True,
                capture_output=True,
                text=True,
            )
            return result.stdout.strip()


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
    private_key_b64: str | None = None,
    selected_plugins: list[str] | None = None,
    existing_catalog_path: Path | None = None,
    remove_plugin_ids: list[str] | None = None,
    unrevoke_ids: list[str] | None = None,
) -> dict[str, Any]:
    output_dir.mkdir(parents=True, exist_ok=True)

    existing_items: dict[str, dict[str, Any]] = {}
    merged_revoked: list[str] = []
    if existing_catalog_path and existing_catalog_path.is_file():
        existing = json.loads(existing_catalog_path.read_text(encoding="utf-8"))
        for entry in existing.get("plugins", []):
            if isinstance(entry, dict) and "id" in entry:
                existing_items[entry["id"]] = entry
        for rev_id in existing.get("revoked", []):
            if rev_id not in merged_revoked:
                merged_revoked.append(rev_id)

    for rev_id in revoked:
        if rev_id not in merged_revoked:
            merged_revoked.append(rev_id)
    unrevoke_set = set(unrevoke_ids or [])
    if unrevoke_set:
        merged_revoked = [r for r in merged_revoked if r not in unrevoke_set]

    for removed_id in remove_plugin_ids or []:
        existing_items.pop(removed_id, None)

    target_dirs: list[Path] = []
    if selected_plugins:
        for name in selected_plugins:
            candidate = plugins_dir / name
            if not candidate.is_dir() or not (candidate / "manifest.json").is_file():
                raise FileNotFoundError(f"Selected plugin directory missing manifest.json: {candidate}")
            target_dirs.append(candidate)
    else:
        for child in sorted(plugins_dir.iterdir()):
            if child.name.startswith("_"):
                continue
            if child.is_dir() and (child / "manifest.json").is_file():
                target_dirs.append(child)

    built_items: dict[str, dict[str, Any]] = {}
    for child in target_dirs:
        manifest = json.loads((child / "manifest.json").read_text(encoding="utf-8"))
        plugin_id = manifest["id"]
        version = manifest["version"]
        archive_name = f"{plugin_id}-{version}.obplugin.zip"
        archive_path = output_dir / archive_name

        build_script = child / "build.sh"
        if build_script.is_file():
            with tempfile.TemporaryDirectory(prefix=f"oneboard-plugin-{plugin_id}-") as tmp:
                stage_dir = Path(tmp) / plugin_id
                stage_dir.mkdir(parents=True, exist_ok=True)
                subprocess.run(["/bin/bash", str(build_script), str(stage_dir)], check=True)
                shutil.copy2(child / "manifest.json", stage_dir / "manifest.json")
                entry_path = stage_dir / manifest["entry"]
                if not entry_path.exists():
                    raise FileNotFoundError(f"build.sh did not produce manifest entry: {entry_path}")
                zip_plugin_directory(stage_dir, archive_path)
        else:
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
        if private_key_b64:
            item["signature"] = sign_file_ed25519(archive_path, private_key_b64)
        for optional_key in (
            "requiredPluginIDs",
            "systemPermissions",
            "providedCapabilities",
            "optionalCapabilities",
            "expectedTeamID",
            "highlights",
            "usageSteps",
            "previewVideoURL",
        ):
            if optional_key in manifest and manifest[optional_key] is not None:
                item[optional_key] = manifest[optional_key]

        raw_previews = manifest.get("previewImages") or []
        resolved_previews: list[str] = []
        for idx, entry in enumerate(raw_previews, start=1):
            if not isinstance(entry, str) or not entry.strip():
                continue
            entry = entry.strip()
            if entry.startswith("http://") or entry.startswith("https://") or entry.startswith("file://"):
                resolved_previews.append(entry)
                continue
            local_img = child / entry
            if local_img.is_file():
                ext = local_img.suffix or ".png"
                asset_name = f"{plugin_id}-preview-{idx}{ext}"
                target_img = output_dir / asset_name
                shutil.copy2(local_img, target_img)
                img_url = f"{base_url.rstrip('/')}/{asset_name}" if base_url else target_img.resolve().as_uri()
                resolved_previews.append(img_url)
        if resolved_previews:
            item["previewImages"] = resolved_previews

        built_items[plugin_id] = item

    # Preserve untouched entries when doing incremental updates (--existing-catalog)
    merged_items = dict(existing_items)
    merged_items.update(built_items)
    items = [merged_items[k] for k in sorted(merged_items.keys())]

    catalog = {
        "schemaVersion": 2,
        "revoked": merged_revoked,
        "plugins": items,
    }
    catalog_path = output_dir / "catalog.json"
    catalog_path.write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return catalog


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Package OneBoard plugins and generate a signed v2 catalog.json")
    parser.add_argument("--plugins-dir", required=True, type=Path, help="Directory containing plugin subdirectories with manifest.json")
    parser.add_argument("--output-dir", required=True, type=Path, help="Output directory for .obplugin.zip archives and catalog.json")
    parser.add_argument("--base-url", default="", help="Base URL prefix for downloadURL (defaults to local file:// URI)")
    parser.add_argument("--verified", action="store_true", help="Mark emitted catalog items as official verified plugins")
    parser.add_argument("--plugin", action="append", default=[], help="Specific plugin subdirectory name to package (repeatable; defaults to all)")
    parser.add_argument("--existing-catalog", type=Path, default=None, help="Existing catalog.json to merge untouched plugin entries from")
    parser.add_argument("--remove-plugin", action="append", default=[], help="Plugin ID to remove from the merged catalog (repeatable)")
    parser.add_argument("--revoked", action="append", default=[], help="Plugin ID to include in the revoked list (repeatable)")
    parser.add_argument("--unrevoke", action="append", default=[], help="Plugin ID to remove from the revoked list (repeatable)")
    parser.add_argument("--private-key-file", type=Path, default=None, help="Path to Base64 raw Ed25519 private key file")
    parser.add_argument("--private-key-env", default="PLUGIN_SIGNING_PRIVATE_KEY", help="Env var holding Base64 raw Ed25519 private key")
    args = parser.parse_args(argv)

    if not args.plugins_dir.is_dir():
        print(f"error: plugins directory not found: {args.plugins_dir}", file=sys.stderr)
        return 1

    private_key_b64: str | None = None
    if args.private_key_file:
        private_key_b64 = args.private_key_file.read_text(encoding="utf-8").strip()
    elif args.private_key_env and os.environ.get(args.private_key_env):
        private_key_b64 = os.environ[args.private_key_env].strip()

    catalog = build_catalog(
        plugins_dir=args.plugins_dir,
        output_dir=args.output_dir,
        base_url=args.base_url,
        verified=args.verified,
        revoked=args.revoked,
        private_key_b64=private_key_b64,
        selected_plugins=args.plugin or None,
        existing_catalog_path=args.existing_catalog,
        remove_plugin_ids=args.remove_plugin,
        unrevoke_ids=args.unrevoke,
    )
    print(f"Generated {args.output_dir / 'catalog.json'} with {len(catalog['plugins'])} plugin(s).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

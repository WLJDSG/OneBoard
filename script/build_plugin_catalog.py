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
import plistlib
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path
from typing import Any


def check_bundle_metadata(manifest: dict[str, Any], info: dict[str, Any]) -> None:
    """Compare new official packages to the metadata included in their signed image."""
    if manifest.get("kind") != "nativeBundle":
        return
    identifier = manifest["id"]
    shared = identifier == "com.oneboard.plugin.screen-memory"
    image = "com.oneboard.plugin.local-intelligence" if shared else identifier
    if (info.get("CFBundleIdentifier") != image
            or info.get("CFBundleShortVersionString") != manifest["version"]
            or info.get("CFBundleExecutable") != Path(manifest["entry"]).stem
            or (shared and (manifest["entry"] != "LocalIntelligence.bundle"
                            or info.get("OneBoardIntelligenceABI") != "1"))):
        raise ValueError(f"Plugin bundle metadata mismatch: {identifier}")
    if ("automation" in manifest or "OneBoardAutomationVersion" in info or "OneBoardAutomationActions" in info):
        expected = {"contractVersion": info.get("OneBoardAutomationVersion"),
                    "actions": info.get("OneBoardAutomationActions")}
        if (manifest.get("automation") != expected or type(expected["contractVersion"]) is not int
                or type(manifest["automation"]["contractVersion"]) is not int
                or expected["contractVersion"] != 1 or not isinstance(expected["actions"], list)
                or not expected["actions"] or not all(isinstance(a, str) and a for a in expected["actions"])
                or len(set(expected["actions"])) != len(expected["actions"])):
            raise ValueError(f"Plugin automation metadata mismatch: {identifier}")


def check_packaged_entry(root: Path, manifest: dict[str, Any]) -> None:
    if manifest.get("kind") != "nativeBundle":
        return
    entry = root / manifest["entry"]
    if entry.is_symlink() or entry.resolve().parent != root.resolve():
        raise ValueError("Invalid plugin bundle location")
    info = entry / "Contents/Info.plist"
    if info.is_symlink() or info.resolve().parent != entry.resolve() / "Contents":
        raise ValueError("Invalid plugin metadata location")
    check_bundle_metadata(manifest, plistlib.loads(info.read_bytes()))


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


FILE_IDS = ("com.oneboard.plugin.finder-enhancements", "com.oneboard.plugin.file-staging")


PACKAGE_GROUPS = {
    "fileComponents": ("OneBoardFiles", FILE_IDS),
    "scheduleComponents": ("OneBoardSchedule", ("com.oneboard.plugin.calendar", "com.oneboard.plugin.todo")),
}


def package_components(items, output_dir, base_url, signing_key, folder, ids):
    """The legacy v2 links stay independently usable by older clients."""
    members = [items[plugin_id] for plugin_id in ids]
    if any(item["kind"] != "nativeBundle" for item in members):
        raise ValueError("Expected native components")
    name = folder + "-" + "-".join(item["version"] for item in members) + ".obplugin.zip"
    archive = output_dir / name
    with tempfile.TemporaryDirectory(prefix="oneboard-components-") as tmp:
        root = Path(tmp) / folder
        root.mkdir()
        for item in members:
            source = output_dir / f"{item['id']}-{item['version']}.obplugin.zip"
            subprocess.run(["/usr/bin/ditto", "-xk", source, root], check=True)
            if not (root / item["id"] / "manifest.json").is_file():
                raise ValueError("Missing component manifest")
        zip_plugin_directory(root, archive)
    shared = dict(downloadURL=f"{base_url.rstrip('/')}/{name}" if base_url else archive.resolve().as_uri(),
                  sha256=sha256_file(archive), signature=sign_file_ed25519(archive, signing_key),
                  sizeLabel=format_size(archive.stat().st_size))
    return [dict(item, **shared) for item in members]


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
    check_bundles: bool = False,
) -> dict[str, Any]:
    output_dir.mkdir(parents=True, exist_ok=True)

    existing_items: dict[str, dict[str, Any]] = {}
    merged_revoked: list[str] = []
    existing = {}
    if existing_catalog_path is not None:
        existing = json.loads(existing_catalog_path.read_text(encoding="utf-8"))
        if (not isinstance(existing, dict) or not isinstance(existing.get("plugins"), list)
                or not existing["plugins"] or existing.get("schemaVersion", 2) != 2):
            raise ValueError("Invalid previous plugin catalog")
        for entry in existing["plugins"]:
            plugin_id = entry.get("id") if isinstance(entry, dict) else None
            if not isinstance(plugin_id, str) or not plugin_id.strip() or plugin_id in existing_items:
                raise ValueError("Missing or duplicate previous plugin ID")
            existing_items[plugin_id] = entry
        revoked_ids = existing.get("revoked", [])
        if not isinstance(revoked_ids, list) or not all(isinstance(i, str) and i.strip() for i in revoked_ids):
            raise ValueError("Invalid previous revocations")
        for rev_id in revoked_ids:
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
                if check_bundles or verified:
                    check_packaged_entry(stage_dir, manifest)
                zip_plugin_directory(stage_dir, archive_path)
        else:
            if check_bundles:
                check_packaged_entry(child, manifest)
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
            "minHostVersion",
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
    # A single-component release switches just that ID to its standalone archive.
    # Never pick up an unselected sibling from a developer's working tree.
    for field, (folder, ids) in PACKAGE_GROUPS.items():
        components = [item for item in existing.get(field, []) if item["id"] in ids
                      and item["id"] in existing_items and item["id"] not in built_items]
        if verified and private_key_b64 and all(key in built_items for key in ids):
            components = package_components(built_items, output_dir, base_url, private_key_b64, folder, ids)
        if components:
            catalog[field] = components
    catalog_path = output_dir / "catalog.json"
    catalog_path.write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return catalog


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Package OneBoard plugins and generate a signed v2 catalog.json")
    parser.add_argument("--plugins-dir", required=True, type=Path, help="Directory containing plugin subdirectories with manifest.json")
    parser.add_argument("--output-dir", required=True, type=Path, help="Output directory for .obplugin.zip archives and catalog.json")
    parser.add_argument("--base-url", default="", help="Base URL prefix for downloadURL (defaults to local file:// URI)")
    parser.add_argument("--verified", action="store_true", help="Mark emitted catalog items as official verified plugins")
    parser.add_argument("--check-bundles", action="store_true", help="Check new official bundle metadata, including prebuilt inputs")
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
        check_bundles=args.check_bundles,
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

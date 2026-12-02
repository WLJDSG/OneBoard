#!/usr/bin/env python3
"""生成供 OneBoard 更新器直接读取的静态 releases.json 清单。"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import re
from typing import Any

SECTION_HEADER_RE = re.compile(
    r"^##\s+\[?v?([0-9]+(?:\.[0-9]+){0,2})\]?(?:\s*-\s*([0-9]{4}-[0-9]{2}-[0-9]{2}))?(?:\s|$)"
)


def normalize_version(raw: str) -> str:
    return raw.strip().lstrip("vV")


def parse_version_tuple(version: str) -> tuple[int, int, int]:
    parts = [int(p) for p in normalize_version(version).split(".") if p.isdigit()]
    while len(parts) < 3:
        parts.append(0)
    return (parts[0], parts[1], parts[2])


def parse_changelog_sections(changelog_text: str) -> list[dict[str, Any]]:
    sections: list[dict[str, Any]] = []
    current_version: str | None = None
    current_date: str | None = None
    collected: list[str] = []

    def flush() -> None:
        if current_version is None:
            return
        sections.append(
            {
                "version": current_version,
                "date": current_date,
                "body": "\n".join(collected).strip(),
            }
        )

    for line in changelog_text.splitlines():
        match = SECTION_HEADER_RE.match(line.strip())
        if match:
            flush()
            current_version = normalize_version(match.group(1))
            current_date = match.group(2)
            collected = []
            continue
        if current_version is not None:
            collected.append(line)

    flush()
    return sections


def default_assets(
    repo: str,
    version: str,
    dmg_size: int = 0,
    sha256_size: int = 0,
) -> list[dict[str, Any]]:
    tag = f"v{version}"
    base = f"https://github.com/{repo}/releases/download/{tag}"
    return [
        {
            "name": "OneBoard.dmg",
            "size": dmg_size,
            "browser_download_url": f"{base}/OneBoard.dmg",
        },
        {
            "name": "OneBoard.dmg.sha256",
            "size": sha256_size,
            "browser_download_url": f"{base}/OneBoard.dmg.sha256",
        },
    ]


def filter_release_assets(assets: list[dict[str, Any]]) -> list[dict[str, Any]]:
    filtered: list[dict[str, Any]] = []
    for asset in assets:
        name = str(asset.get("name", ""))
        lower = name.lower()
        if lower == "releases.json":
            continue
        if not (lower.endswith(".dmg") or lower.endswith(".sha256")):
            continue
        url = asset.get("browser_download_url")
        if not url:
            continue
        filtered.append(
            {
                "name": name,
                "size": int(asset.get("size") or 0),
                "browser_download_url": str(url),
            }
        )
    return filtered


def build_releases_manifest(
    changelog_text: str,
    repo: str,
    version: str,
    dmg_path: Path | None = None,
    sha256_path: Path | None = None,
    existing_releases: list[dict[str, Any]] | None = None,
    published_at: str | None = None,
) -> list[dict[str, Any]]:
    target_version = normalize_version(version)
    now_iso = published_at or datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    dmg_size = dmg_path.stat().st_size if dmg_path and dmg_path.is_file() else 0
    sha256_size = sha256_path.stat().st_size if sha256_path and sha256_path.is_file() else 0

    existing_by_version: dict[str, dict[str, Any]] = {}
    if existing_releases:
        for entry in existing_releases:
            if not isinstance(entry, dict):
                continue
            if entry.get("draft") or entry.get("prerelease"):
                continue
            tag = str(entry.get("tag_name") or "").strip()
            if not tag:
                continue
            ver = normalize_version(tag)
            existing_by_version[ver] = entry

    entries_by_version: dict[str, dict[str, Any]] = {}

    for ver, existing in existing_by_version.items():
        tag = str(existing.get("tag_name") or f"v{ver}")
        assets = filter_release_assets(existing.get("assets") or [])
        if not assets:
            assets = default_assets(repo, ver)
        entries_by_version[ver] = {
            "tag_name": tag,
            "name": str(existing.get("name") or f"OneBoard v{ver}"),
            "body": str(existing.get("body") or "").strip(),
            "published_at": existing.get("published_at"),
            "html_url": str(
                existing.get("html_url")
                or f"https://github.com/{repo}/releases/tag/{tag}"
            ),
            "draft": False,
            "prerelease": False,
            "assets": assets,
        }

    for section in parse_changelog_sections(changelog_text):
        ver = section["version"]
        tag = f"v{ver}"
        existing = existing_by_version.get(ver)
        body = section["body"]

        if ver == target_version:
            entries_by_version[ver] = {
                "tag_name": tag,
                "name": f"OneBoard v{ver}",
                "body": body,
                "published_at": now_iso,
                "html_url": f"https://github.com/{repo}/releases/tag/{tag}",
                "draft": False,
                "prerelease": False,
                "assets": default_assets(repo, ver, dmg_size=dmg_size, sha256_size=sha256_size),
            }
        elif existing is not None:
            current = entries_by_version[ver]
            if body:
                current["body"] = body
        else:
            date_str = section["date"]
            fallback_published = f"{date_str}T00:00:00Z" if date_str else None
            entries_by_version[ver] = {
                "tag_name": tag,
                "name": f"OneBoard v{ver}",
                "body": body,
                "published_at": fallback_published,
                "html_url": f"https://github.com/{repo}/releases/tag/{tag}",
                "draft": False,
                "prerelease": False,
                "assets": default_assets(repo, ver),
            }

    if target_version not in entries_by_version:
        raise ValueError(f"Version {target_version} not found in CHANGELOG.md")

    return sorted(
        entries_by_version.values(),
        key=lambda item: parse_version_tuple(str(item["tag_name"])),
        reverse=True,
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Build static releases.json manifest for OneBoard updates."
    )
    parser.add_argument("--changelog", type=Path, required=True)
    parser.add_argument("--repo", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--dmg-path", type=Path)
    parser.add_argument("--sha256-path", type=Path)
    parser.add_argument("--existing-releases", type=Path)
    parser.add_argument("--published-at")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args(argv)

    changelog_text = args.changelog.read_text(encoding="utf-8")

    existing_releases: list[dict[str, Any]] | None = None
    if args.existing_releases and args.existing_releases.is_file():
        try:
            loaded = json.loads(args.existing_releases.read_text(encoding="utf-8"))
            if isinstance(loaded, list):
                existing_releases = loaded
        except (OSError, json.JSONDecodeError):
            existing_releases = None

    manifest = build_releases_manifest(
        changelog_text=changelog_text,
        repo=args.repo,
        version=args.version,
        dmg_path=args.dmg_path,
        sha256_path=args.sha256_path,
        existing_releases=existing_releases,
        published_at=args.published_at,
    )

    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

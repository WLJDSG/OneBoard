#!/usr/bin/env python3
"""从 CHANGELOG.md 提取指定版本的更新日志段落。"""
from __future__ import annotations

import argparse
from pathlib import Path
import re
import sys

SECTION_HEADER_RE = re.compile(r"^##\s+\[?v?([0-9]+(?:\.[0-9]+){0,2})\]?(?:\s|$|-)")


def extract_changelog_section(changelog_text: str, version: str) -> str:
    target = version.strip().lstrip("vV")
    lines = changelog_text.splitlines()
    collecting = False
    collected: list[str] = []

    for line in lines:
        match = SECTION_HEADER_RE.match(line.strip())
        if match:
            found_version = match.group(1)
            if collecting:
                break
            if found_version == target:
                collecting = True
            continue
        if collecting:
            collected.append(line)

    if not collecting:
        raise ValueError(f"Version {target} not found in CHANGELOG.md")

    body = "\n".join(collected).strip()
    if not body:
        raise ValueError(f"Version {target} section in CHANGELOG.md is empty")
    return body + "\n"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Extract release notes for a version from CHANGELOG.md")
    parser.add_argument("--changelog", type=Path, required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args(argv)

    text = args.changelog.read_text(encoding="utf-8")
    section = extract_changelog_section(text, args.version)
    if args.output:
        args.output.write_text(section, encoding="utf-8")
    else:
        sys.stdout.write(section)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

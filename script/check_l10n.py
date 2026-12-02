#!/usr/bin/env python3
"""校验 OneBoard 本地化字典完整性与占位符一致性。"""

from __future__ import annotations

import argparse
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE_ROOTS = [
    ROOT / "OneBoard" / "App",
    ROOT / "OneBoard" / "Core",
    ROOT / "OneBoard" / "Modules",
    ROOT / "OneBoard" / "Shared",
]
SKIP_DIRS = {"Engine", "ProxyRuntime", "Runtime"}
ENGLISH_FILE = ROOT / "OneBoard" / "Core" / "Localization" / "English.swift"

TR_PATTERN = re.compile(r'L10n\.(?:tr|format)\(\s*"((?:[^"\\]|\\.)*)"')
DICT_ENTRY_PATTERN = re.compile(
    r'^\s*"((?:[^"\\]|\\.)*)"\s*:\s*"((?:[^"\\]|\\.)*)"\s*,?\s*$',
    re.MULTILINE,
)


def scan_used_keys() -> set[str]:
    used: set[str] = set()
    for base in SOURCE_ROOTS:
        if not base.exists():
            continue
        for dirpath, dirnames, filenames in os.walk(base):
            dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
            for fn in filenames:
                if not fn.endswith(".swift"):
                    continue
                path = Path(dirpath) / fn
                text = path.read_text(encoding="utf-8", errors="ignore")
                for match in TR_PATTERN.finditer(text):
                    used.add(match.group(1))
    return used


def scan_english_dict() -> tuple[dict[str, str], list[str]]:
    text = ENGLISH_FILE.read_text(encoding="utf-8")
    entries: dict[str, str] = {}
    duplicates: list[str] = []
    for match in DICT_ENTRY_PATTERN.finditer(text):
        key = match.group(1)
        if key in entries:
            duplicates.append(key)
        entries[key] = match.group(2)
    return entries, duplicates


def main() -> int:
    parser = argparse.ArgumentParser(description="校验 OneBoard L10n 文案")
    parser.add_argument(
        "--check-unused",
        action="store_true",
        help="列出未被静态字面量引用的英文词条（仅提示）",
    )
    args = parser.parse_args()

    used_keys = scan_used_keys()
    en_dict, duplicates = scan_english_dict()

    missing = sorted(used_keys - set(en_dict.keys()))
    unused = sorted(set(en_dict.keys()) - used_keys)
    placeholder_mismatches: list[tuple[str, str, int, int]] = []

    for key, val in en_dict.items():
        k_count = key.count("%@")
        v_count = val.count("%@")
        if k_count != v_count:
            placeholder_mismatches.append((key, val, k_count, v_count))

    print(f"L10n 使用词条：{len(used_keys)} 条")
    print(f"English.swift：{len(en_dict)} 条")
    print(f"重复词条：{len(duplicates)} 条")
    print(f"缺失英文翻译：{len(missing)} 条")
    print(f"占位符不匹配：{len(placeholder_mismatches)} 条")
    print(f"未静态引用词条：{len(unused)} 条")

    if duplicates:
        print("\n[重复词条]")
        for k in duplicates:
            print(f"  - {k}")

    if missing:
        print("\n[缺失翻译]")
        for k in missing:
            print(f"  - {k}")

    if placeholder_mismatches:
        print("\n[占位符数量不匹配]")
        for k, v, kc, vc in placeholder_mismatches:
            print(f"  - {k!r} ({kc}) -> {v!r} ({vc})")

    if args.check_unused and unused:
        print("\n[未静态引用词条]")
        for k in unused:
            print(f"  - {k}")

    if duplicates or missing or placeholder_mismatches:
        return 1
    print("全部通过。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

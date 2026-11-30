#!/usr/bin/env python3
"""校验文档结构：目录 README 覆盖、Markdown 相对链接、开发日志月份索引。

用法（仓库根目录）：
    python3 script/check_docs.py

只检查 Git 可见文件（已跟踪 + 未忽略的新文件），不会扫描 .build、build、
.codegraph、.workbuddy 等本地缓存。发现问题的退出码为 1。
"""
from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

SKIP_DIRS = {
    ".git",
    ".build",
    ".build-work",
    "build",
    ".codegraph",
    ".workbuddy",
    ".superpowers",
    "node_modules",
    "Pods",
}
# 保留上游结构的第三方目录，不要求逐级 README。
VENDOR_PREFIXES = (
    "OneBoard/Modules/MenuBarOrganizer/Engine/.github",
    "OneBoard/Modules/MenuBarOrganizer/Engine/Fuzzing",
    "OneBoard/Modules/MenuBarOrganizer/Engine/Thaw",
)
# 资源与 Xcode 工程容器不要求 README。
ASSET_SUFFIXES = (
    ".xcassets",
    ".imageset",
    ".colorset",
    ".appiconset",
    ".icon",
    ".xcworkspace",
    ".xcodeproj",
)

LINK_RE = re.compile(r"\[[^\]]*\]\(([^)]+)\)")
FENCE_RE = re.compile(r"^\s*(```|~~~)")


def git_files() -> list[Path]:
    try:
        tracked = subprocess.run(
            ["git", "-c", "core.quotepath=false", "ls-files"],
            cwd=ROOT,
            check=True,
            capture_output=True,
            text=True,
        ).stdout.splitlines()
        untracked = subprocess.run(
            [
                "git",
                "-c",
                "core.quotepath=false",
                "ls-files",
                "--others",
                "--exclude-standard",
            ],
            cwd=ROOT,
            check=True,
            capture_output=True,
            text=True,
        ).stdout.splitlines()
    except (OSError, subprocess.CalledProcessError) as error:
        print(f"无法读取 Git 文件列表：{error}", file=sys.stderr)
        raise SystemExit(2)
    return sorted({Path(p) for p in tracked + untracked if p})


def is_excluded(path: Path) -> bool:
    if any(part in SKIP_DIRS for part in path.parts):
        return True
    posix = path.as_posix()
    if any(posix.startswith(prefix) for prefix in VENDOR_PREFIXES):
        return True
    if any(part.endswith(ASSET_SUFFIXES) for part in path.parts):
        return True
    return False


def check_readme_coverage(files: list[Path], problems: list[str]) -> int:
    directories: set[Path] = set()
    for file in files:
        parent = file.parent
        while parent != Path("."):
            directories.add(parent)
            parent = parent.parent
    missing = 0
    for directory in sorted(directories):
        if is_excluded(directory):
            continue
        if not (ROOT / directory / "README.md").is_file():
            problems.append(f"缺少目录 README：{directory}/README.md")
            missing += 1
    return len(directories) - missing


def strip_code_fences(text: str) -> str:
    kept: list[str] = []
    in_fence = False
    for line in text.splitlines():
        if FENCE_RE.match(line):
            in_fence = not in_fence
            continue
        if not in_fence:
            kept.append(line)
    return "\n".join(kept)


def check_links(files: list[Path], problems: list[str]) -> int:
    checked = 0
    for file in files:
        if file.suffix.lower() != ".md" or is_excluded(file):
            continue
        checked += 1
        text = strip_code_fences((ROOT / file).read_text(encoding="utf-8", errors="replace"))
        for match in LINK_RE.finditer(text):
            target = match.group(1).strip()
            if (
                not target
                or target.startswith(("http://", "https://", "mailto:", "#", "<"))
                or target.startswith("data:")
            ):
                continue
            target = target.split("#", 1)[0].strip()
            if not target:
                continue
            resolved = (ROOT / file.parent / target).resolve()
            if not resolved.exists():
                problems.append(f"断链：{file} -> {target}")
    return checked


def check_log_indexes(files: list[Path], problems: list[str]) -> int:
    month_dirs = sorted(
        {
            file.parent
            for file in files
            if file.parent.parent.as_posix() == "docs/开发日志"
            and re.fullmatch(r"\d{4}-\d{2}", file.parent.name)
        }
    )
    for month in month_dirs:
        readme = ROOT / month / "README.md"
        if not readme.is_file():
            problems.append(f"缺少月份索引：{month}/README.md")
            continue
        linked = set()
        for match in LINK_RE.finditer(readme.read_text(encoding="utf-8")):
            target = match.group(1).strip().split("#", 1)[0]
            if not target or target.startswith(("http://", "https://", "mailto:")):
                continue
            candidate = (readme.parent / target).resolve()
            if candidate.parent == readme.parent.resolve() and candidate.suffix == ".md":
                linked.add(candidate.name)
        actual = {
            path.name
            for path in month.glob("*.md")
            if path.name != "README.md"
        }
        for name in sorted(actual - linked):
            problems.append(f"开发日志索引缺少：{month}/{name}")
    return len(month_dirs)


def main() -> int:
    files = [path for path in git_files() if not is_excluded(path)]
    problems: list[str] = []
    directories = check_readme_coverage(files, problems)
    markdown = check_links(files, problems)
    months = check_log_indexes(files, problems)

    print(f"目录 README：{directories} 个目录")
    print(f"Markdown 链接：{markdown} 个文件")
    print(f"开发日志索引：{months} 个月份")
    if problems:
        print(f"\n发现 {len(problems)} 个问题：")
        for problem in problems:
            print(f"- {problem}")
        return 1
    print("全部通过。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

import sys
from pathlib import Path
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from extract_changelog import extract_changelog_section


SAMPLE_CHANGELOG = """# 更新日志

## [1.0.2] - 2026-12-03

### 修复
- 修复某问题

## [1.0.1] - 2026-12-02

### 新增
- 初版更新系统
"""


class ExtractChangelogTests(unittest.TestCase):
    def test_extracts_target_version_only(self) -> None:
        section = extract_changelog_section(SAMPLE_CHANGELOG, "v1.0.2")
        self.assertIn("修复某问题", section)
        self.assertNotIn("初版更新系统", section)

    def test_extracts_older_version(self) -> None:
        section = extract_changelog_section(SAMPLE_CHANGELOG, "1.0.1")
        self.assertIn("初版更新系统", section)
        self.assertNotIn("修复某问题", section)

    def test_missing_version_raises(self) -> None:
        with self.assertRaises(ValueError):
            extract_changelog_section(SAMPLE_CHANGELOG, "9.9.9")


if __name__ == "__main__":
    unittest.main()

import sys
import tempfile
from pathlib import Path
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from build_releases_manifest import build_releases_manifest


SAMPLE_CHANGELOG = """# 更新日志

## [1.0.3] - 2026-12-03

### 优化
- 精简「更新日志」弹窗标题区

## [1.0.2] - 2026-12-03

### 优化
- 优化「关于」页面布局

## [1.0.1] - 2026-12-02

### 新增
- 初版更新系统
"""


class BuildReleasesManifestTests(unittest.TestCase):
    def test_generates_sorted_manifest_from_changelog_with_file_sizes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            dmg = tmp_path / "OneBoard.dmg"
            sha = tmp_path / "OneBoard.dmg.sha256"
            dmg.write_bytes(b"dmg-bytes")
            sha.write_bytes(b"sha-bytes")

            manifest = build_releases_manifest(
                changelog_text=SAMPLE_CHANGELOG,
                repo="WLJDSG/OneBoard-Releases",
                version="v1.0.3",
                dmg_path=dmg,
                sha256_path=sha,
                published_at="2026-12-03T02:00:00Z",
            )

        self.assertEqual([item["tag_name"] for item in manifest], ["v1.0.3", "v1.0.2", "v1.0.1"])
        latest = manifest[0]
        self.assertEqual(latest["published_at"], "2026-12-03T02:00:00Z")
        self.assertIn("精简「更新日志」弹窗标题区", latest["body"])
        self.assertEqual(
            latest["assets"],
            [
                {
                    "name": "OneBoard.dmg",
                    "size": 9,
                    "browser_download_url": "https://github.com/WLJDSG/OneBoard-Releases/releases/download/v1.0.3/OneBoard.dmg",
                },
                {
                    "name": "OneBoard.dmg.sha256",
                    "size": 9,
                    "browser_download_url": "https://github.com/WLJDSG/OneBoard-Releases/releases/download/v1.0.3/OneBoard.dmg.sha256",
                },
            ],
        )

    def test_merges_existing_releases_and_filters_draft_prerelease_and_manifest_asset(self) -> None:
        existing = [
            {
                "tag_name": "v1.0.4-rc1",
                "name": "RC",
                "body": "rc",
                "published_at": "2026-12-03T03:00:00Z",
                "html_url": "https://github.com/WLJDSG/OneBoard-Releases/releases/tag/v1.0.4-rc1",
                "draft": False,
                "prerelease": True,
                "assets": [],
            },
            {
                "tag_name": "v1.0.2",
                "name": "OneBoard v1.0.2",
                "body": "old body",
                "published_at": "2026-12-03T00:15:00Z",
                "html_url": "https://github.com/WLJDSG/OneBoard-Releases/releases/tag/v1.0.2",
                "draft": False,
                "prerelease": False,
                "assets": [
                    {
                        "name": "OneBoard.dmg",
                        "size": 71000000,
                        "browser_download_url": "https://github.com/WLJDSG/OneBoard-Releases/releases/download/v1.0.2/OneBoard.dmg",
                    },
                    {
                        "name": "releases.json",
                        "size": 1234,
                        "browser_download_url": "https://github.com/WLJDSG/OneBoard-Releases/releases/download/v1.0.2/releases.json",
                    },
                ],
            },
        ]

        manifest = build_releases_manifest(
            changelog_text=SAMPLE_CHANGELOG,
            repo="WLJDSG/OneBoard-Releases",
            version="1.0.3",
            existing_releases=existing,
            published_at="2026-12-03T02:00:00Z",
        )

        tags = [item["tag_name"] for item in manifest]
        self.assertEqual(tags, ["v1.0.3", "v1.0.2", "v1.0.1"])
        v102 = manifest[1]
        self.assertEqual(v102["published_at"], "2026-12-03T00:15:00Z")
        self.assertIn("优化「关于」页面布局", v102["body"])
        self.assertEqual([a["name"] for a in v102["assets"]], ["OneBoard.dmg"])
        self.assertEqual(v102["assets"][0]["size"], 71000000)


if __name__ == "__main__":
    unittest.main()

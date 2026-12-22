"""Validate MCP coverage bookkeeping without loading any application or plugin."""

import json
import runpy
import unittest
from pathlib import Path

catalog = runpy.run_path(
    str(Path(__file__).resolve().parents[1] / "check_action_catalog.py")
)
verify = catalog["verify_coverage"]
document = catalog["COVERAGE"].read_text()
baseline = json.loads(catalog["BASELINE"].read_text())


class ActionCatalogTests(unittest.TestCase):
    def test_new_native_packages_bind_id_version_image_and_contract(self):
        check = catalog["check_bundle_metadata"]
        manifest = {
            "id": "com.oneboard.plugin.example",
            "version": "1.0.2",
            "kind": "nativeBundle",
            "entry": "Sample.bundle",
            "automation": {"contractVersion": 1, "actions": ["example.read"]},
        }
        info = {
            "CFBundleIdentifier": manifest["id"],
            "CFBundleShortVersionString": manifest["version"],
            "CFBundleExecutable": "Sample",
            "OneBoardAutomationVersion": 1,
            "OneBoardAutomationActions": ["example.read"],
        }
        check(manifest, info)
        for key, value in [
            ("CFBundleIdentifier", "dev.example.unrelated"),
            ("CFBundleShortVersionString", "1.0.1"),
            ("CFBundleExecutable", "Another"),
            ("OneBoardAutomationVersion", True),
            ("OneBoardAutomationActions", ["example.write"]),
        ]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                check(manifest, {**info, key: value})
        del manifest["automation"]
        with self.assertRaises(ValueError):
            check(manifest, info)
        del info["OneBoardAutomationVersion"], info["OneBoardAutomationActions"]
        check(manifest, info)
        info["CFBundleIdentifier"] = "com.oneboard.plugin.local-intelligence"
        manifest["id"] = "com.oneboard.plugin.screen-memory"
        with self.assertRaises(ValueError):
            check(manifest, info)
        info["OneBoardIntelligenceABI"] = "1"
        with self.assertRaises(ValueError):
            check(manifest, info)
        manifest["entry"] = "LocalIntelligence.bundle"
        info["CFBundleExecutable"] = "LocalIntelligence"
        check(manifest, info)

    def test_each_host_surface_and_plugin_is_required(self):
        verify(baseline, document=document)
        rows = [line for line in document.splitlines() if line.startswith("| `")]
        self.assertTrue(rows)
        for line in rows:
            with self.subTest(module=line.split("|")[1]), self.assertRaises(ValueError):
                verify(baseline, document=document.replace(line, ""))

    def test_new_actions_do_not_imply_automatic_coverage(self):
        for section in ("plugins", "host"):
            with self.subTest(section=section), self.assertRaises(ValueError):
                verify(
                    {**baseline, section: {**baseline[section], "fixture": {}}},
                    document=document,
                )

    def test_claims_and_incomplete_or_stale_rows_are_rejected(self):
        row = next(
            line for line in document.splitlines() if line.startswith("| `host.access`")
        )
        fields = row.split("|")
        for index, value in (
            (1, " `obsolete` "),
            (2, ""),
            (3, ""),
            (4, ""),
            (5, "已通过"),
            (6, ""),
        ):
            replacement = list(fields)
            replacement[index] = value
            with self.subTest(field=index), self.assertRaises(ValueError):
                verify(baseline, document=document.replace(row, "|".join(replacement)))
        for duplicate in (row, row.replace("host.access", "obsolete")):
            with self.assertRaises(ValueError):
                verify(baseline, document=document + "\n" + duplicate)


if __name__ == "__main__":
    unittest.main()

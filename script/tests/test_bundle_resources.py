import pathlib
import plistlib
import shutil
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from bundle_resources import REQUIRED_BUNDLES, copy_resources, validate_resources


class BundleResourcesTests(unittest.TestCase):
    def test_both_layouts_relocate_required_resources_and_exclude_test_bundles(self):
        for contents_layout in (False, True):
            with self.subTest(contents_layout=contents_layout), tempfile.TemporaryDirectory() as directory:
                root = pathlib.Path(directory)
                products = root / "构建 products"
                app = root / "搬离目录" / "OneBoard Smoke.app"
                host_bundles = {"GRDB_GRDB.bundle", "KeyboardShortcuts_KeyboardShortcuts.bundle", "LaunchAtLogin_LaunchAtLogin.bundle"}
                for name in host_bundles:
                    bundle = products / name
                    resource_root = bundle / "Contents/Resources" if contents_layout else bundle
                    resource_root.mkdir(parents=True)
                    info = bundle / "Contents/Info.plist" if contents_layout else bundle / "Info.plist"
                    info.write_bytes(plistlib.dumps({"CFBundleIdentifier": "test." + name}))
                    localized = resource_root / "en.lproj/Localizable.strings"
                    localized.parent.mkdir()
                    localized.write_text('"record_shortcut" = "Record Shortcut";')
                (products / "UnrelatedTests.bundle").mkdir()
                copied = copy_resources(products, app)
                self.assertEqual({bundle.name for bundle in copied}, host_bundles)
                # A previously built plugin must not change the host package.
                (products / "mlx-swift_Cmlx.bundle").mkdir()
                copy_resources(products, app)
                self.assertFalse((app / "Contents/Resources/mlx-swift_Cmlx.bundle").exists())
                self.assertFalse((app / "Contents/Resources/UnrelatedTests.bundle").exists())
                for bundle in copied:
                    self.assertTrue(bundle.is_relative_to(app.resolve()))
                    localized = bundle / ("Contents/Resources/en.lproj/Localizable.strings" if contents_layout else "en.lproj/Localizable.strings")
                    self.assertIn("Record Shortcut", localized.read_text())
                shutil.rmtree(app / "Contents/Resources" / REQUIRED_BUNDLES[1])
                with self.assertRaises(ValueError):
                    validate_resources(app)  # 原构建资源仍在，不能回退并误报成功。
                shutil.rmtree(products / REQUIRED_BUNDLES[1])
                with self.assertRaises(ValueError):
                    copy_resources(products, app)

    def test_external_resource_symlink_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            app = root / "App.app"
            resources = app / "Contents/Resources"
            resources.mkdir(parents=True)
            external = root / "outside.bundle"
            external.mkdir()
            (external / "Info.plist").write_bytes(plistlib.dumps({}))
            (resources / REQUIRED_BUNDLES[0]).symlink_to(external, target_is_directory=True)
            with self.assertRaises(ValueError):
                validate_resources(app)


if __name__ == "__main__":
    unittest.main()

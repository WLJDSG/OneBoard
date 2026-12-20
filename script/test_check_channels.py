"""Negative fixtures alter an in-memory plan, never the working tree."""
import json
import unittest

from check_channels import PLAN, ROOT, audit, check_imports, store_manifest


class ChannelAuditTests(unittest.TestCase):
    def test_binary_boundaries(self):
        check_imports("MouseScrolling.bundle", "_CGEventTapCreate")
        check_imports("OneBoard", "")
        for name in ("OneBoard", "Launcher.bundle", "MouseScrolling.bundle"):
            for symbol in ("_CGEventPostToPid", "_CGEventTapPostEvent", "_AXUIElementGetPid",
                           "_AXObserverCreate", "_AXIsProcessTrusted", "_OBJC_CLASS_$_NSTask"):
                with self.subTest(name=name, symbol=symbol), self.assertRaises(ValueError):
                    check_imports(name, "_CGEventTapCreate " + symbol if name == "MouseScrolling.bundle" else symbol)
        with self.assertRaises(ValueError):
            check_imports("OneBoard", "_CGEventTapCreate")
        with self.assertRaises(ValueError):
            check_imports("MouseScrolling.bundle", "")

    def test_store_permissions(self):
        for name in json.loads(PLAN.read_text())["plugins"]:
            source = ROOT / "Plugins" / ("com.oneboard.plugin." + name) / "manifest.json"
            original = json.loads(source.read_text())
            manifest = store_manifest(original)
            self.assertEqual(original, json.loads(source.read_text()))
            permissions = set(manifest["permissions"]) | {p["kind"] for p in manifest["systemPermissions"]}
            self.assertFalse(permissions & {"accessibility", "gatewayHelper", "automation",
                                            "appManagement", "fullDiskAccess", "localNetwork"})
            if name in ("screenshot", "local-intelligence"):
                self.assertIn("screenRecording", permissions)

    def test_reject_drift(self):
        for reason, change in (
            ("事件范围", lambda d: d["plugins"]["mouse-scrolling"]["storeEventMask"].append("keyDown")),
            ("事件范围", lambda d: d["plugins"]["todo"].update(storeEventMask=["scrollWheel"])),
            ("官方插件", lambda d: d["plugins"].pop("todo")),
            ("功能标识", lambda d: d["featureIDs"].pop()),
            ("系统权限", lambda d: d["plugins"]["clipboard"]["systemPermissions"].append("unknown")),
            ("依赖", lambda d: d["plugins"]["todo"]["requiredPluginIDs"].append("missing")),
            ("宿主模块", lambda d: d["host"].pop()),
            ("商店实验权限", lambda d: d["storeEntitlements"].append("network.server")),
            ("商店实验权限", lambda d: d["storeEntitlements"].remove("device.audio-input")),
            ("SwiftPM 依赖", lambda d: d["dependencies"].pop()),
            ("渠道适配", lambda d: d["adapters"].pop()),
            ("商店装配", lambda d: d["plugins"]["todo"].update(store="silent")),
            ("官网装配", lambda d: d["plugins"]["todo"].update(entry="Wrong.bundle")),
            ("超出实验权限", lambda d: d["plugins"]["local-intelligence"]["systemPermissions"].append("accessibility")),
            ("超出实验权限", lambda d: d["plugins"]["gateway"].update(store="embedded", permissions=["network"])),
        ):
            with self.subTest(reason=reason):
                plan = json.loads(PLAN.read_text())
                change(plan)
                self.assertTrue(any(reason in error for error in audit(plan)))


if __name__ == "__main__":
    unittest.main()

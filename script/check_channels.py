"""Check the shared source tree. Never install, publish or run the app."""
import argparse
import ctypes
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / ".build-work/mas"
PLAN = ROOT / "script/channels.json"


REVIEWED_PERMISSIONS = {
    "ai-hub": [[], []],
    "app-uninstaller": [[], ["appManagement", "fullDiskAccess"]],
    "calendar": [["network"], ["calendar", "location"]],
    "clipboard": [["accessibility", "pasteboard"], ["accessibility"]],
    "file-processing": [["filesystem.selected"], []],
    "file-staging": [["accessibility", "localNetwork"], []],
    "gateway": [[], ["gatewayHelper!"]],
    "launcher": [["accessibility"], []],
    "local-intelligence": [["screenRecording", "fullDiskAccess", "automation"], ["automation", "fullDiskAccess", "screenRecording"]],
    "mouse-scrolling": [[], ["accessibility!"]],
    "network-capture": [["network"], []],
    "screenshot": [["screenRecording", "accessibility"], ["accessibility", "screenRecording!"]],
    "system-status": [["notifications"], []],
    "text-tools": [[], []],
    "theme-studio": [[], []],
    "todo": [["notifications"], ["notifications", "reminders"]],
}


def audit(plan):
    errors = []

    def check(ok, reason):
        if not ok:
            errors.append(reason)

    def match(expected, actual, name):
        diff = set(expected) ^ set(actual)
        check(not diff, f"{name} 未同步 {sorted(diff)}")

    host = ROOT / "OneBoard"
    package = (host / "Package.swift").read_text()
    check('sources: ["App", "Core", "Modules", "Shared"]' in package
          and "ONEBOARD_MAC_APP_STORE" not in package, "共享宿主源码入口改变")
    match(plan["host"], (str(p.relative_to(host)) for area in ("Modules", "Shared", "Core")
                         for p in (host / area).iterdir() if p.is_dir()), "宿主模块")
    registry = (host / "Core/Plugins/FeaturePluginRegistry.swift").read_text()
    ids = registry.split("public enum OneBoardPluginID {", 1)[1].split("}", 1)[0]
    match(plan["featureIDs"], re.findall(r'"com\.oneboard\.plugin\.([^"]+)"', ids), "功能标识")
    match(plan["adapters"], (str(p.relative_to(ROOT)) for folder in ("OneBoard", "Plugins")
                             for p in (ROOT / folder).rglob("*.swift")
                             if not any(x.startswith(".") for x in p.relative_to(ROOT).parts)
                             and "Tests" not in p.parts and "ONEBOARD_MAC_APP_STORE" in p.read_text()), "渠道适配")
    match(plan["dependencies"], [x["identity"] for x in json.loads(
        (host / "Package.resolved").read_text())["pins"]], "SwiftPM 依赖")
    resources = host / "Resources"
    check(plistlib.loads((resources / "Info.plist").read_bytes())["CFBundleIdentifier"] == "com.oneboard.mac",
          "官网标识已改变")
    match(plan["websiteEntitlements"], plistlib.loads((resources / "OneBoard.entitlements").read_bytes()), "官网权限")
    match(("app-sandbox", "files.user-selected.read-write", "files.bookmarks.app-scope",
           "network.client", "personal-information.calendars", "personal-information.location", "device.audio-input"),
          plan["storeEntitlements"], "商店实验权限")
    store = (ROOT / "script/build_store_probe.sh").read_text()
    check("-DONEBOARD_MAC_APP_STORE" in store and "script/channels.json" in store
          and "--package-path OneBoard" in store, "商店构建配置缺失")
    for script in ("build_app_bundle.sh", "package_app.sh", "release_plugins.sh"):
        check("ONEBOARD_MAC_APP_STORE" not in (ROOT / "script" / script).read_text(), f"{script} 混入商店标志")
    docs = (ROOT / "docs/开发与发布/MacAppStore.md").read_text()
    plugins = ROOT / "Plugins"
    prefix = "com.oneboard.plugin."
    match([prefix + n for n in plan["plugins"]],
          [p.name for p in plugins.iterdir() if p.is_dir() and
           (p.name.startswith(prefix) or (p / "manifest.json").exists())], "官方插件")
    for name, row in plan["plugins"].items():
        directory = plugins / (prefix + name)
        path = directory / "manifest.json"
        if not path.is_file():
            errors.append(f"{name} 无清单")
            continue
        manifest = json.loads(path.read_text())
        check(re.fullmatch("[a-z0-9-]+", name) and manifest["id"] == directory.name
              and manifest["kind"] == "nativeBundle" and manifest["entry"] == row["entry"]
              and (directory / "build.sh").is_file(), f"{name} 官网装配不一致")
        match(row["permissions"], manifest.get("permissions", []), name + " 权限")
        match(row["requiredPluginIDs"], manifest.get("requiredPluginIDs", []), name + " 依赖")
        match(row["systemPermissions"], [item["kind"] + ("!" if item.get("isRequired") else "")
                                          for item in manifest.get("systemPermissions", [])], name + " 系统权限")
        check(row["store"] in ("pending", "embedded"), f"{name} 未声明商店装配")
        evidence = next((line for line in docs.splitlines() if line.startswith(f'|{name} {manifest["version"]}|')), "")
        check(len(evidence.split("|")) == 6 and all(evidence.split("|")[1:-1]), f"{name} 版本、影响或验收未登记")
        allowed_events = ["scrollWheel"] if name == "mouse-scrolling" else []
        check(row.get("storeEventMask", []) == allowed_events, name + " 事件范围未审核")
        if name == "mouse-scrolling":
            service = (directory / "Sources/MouseScrollService.swift").read_text()
            block = service.partition("private func installWheelFilter()")[2].partition("private func removeWheelFilter()")[0]
            check(block.count("CGEvent.tapCreate(") == 1 and "CGPreflightPostEventAccess()" in block
                  and "eventsOfInterest: 1 << CGEventType.scrollWheel.rawValue," in block
                  and "options: .defaultTap" in block and "return nil" not in block, "滚轮事件过滤范围改变")
        if row["store"] == "embedded":
            for dependency in row["requiredPluginIDs"]:
                check(plan["plugins"].get(dependency.removeprefix(prefix), {}).get("store") == "embedded",
                      f"{name} 未装配依赖 {dependency}")
            permissions = [row["permissions"], row["systemPermissions"]]
            check("--store-probe" in (directory / "build.sh").read_text(), f"{name} 缺少渠道编译参数")
            check(not manifest.get("helperEntry") and permissions == REVIEWED_PERMISSIONS.get(name)
                  and re.fullmatch(r'\w+\.bundle', row["entry"]), f"{name} 超出实验权限")
            for source in (directory / "Sources").rglob("*.swift"):
                if name == "local-intelligence" and source.parent.name == "_SDK":
                    source = plugins / "_SDK" / source.name
                code = re.sub(r"#if ONEBOARD_MAC_APP_STORE(.*?)#else.*?#endif", r"\1", source.read_text(), flags=re.S)
                check(not re.search(r'\b(Process|dlopen|NSAppleScript|CGEvent|AXUIElement\w*)\s*\(', code),
                      f"{name} 需审查受限调用 {source.name}")
    return errors


def store_manifest(original):
    blocked = {"accessibility", "appManagement", "automation", "fullDiskAccess", "gatewayHelper", "localNetwork"}
    result = dict(original)
    result["permissions"] = [p for p in original.get("permissions", []) if p not in blocked]
    result["systemPermissions"] = [p for p in original.get("systemPermissions", []) if p["kind"] not in blocked]
    return result


def check_imports(name, imports):
    if re.search(r"_AXUIElement|_AXIsProcessTrusted|_AXObserver|_CGEventPost|_CGEventTapPostEvent|_OBJC_CLASS_\$_NSTask", imports):
        raise ValueError(f"{name} 仍链接跨应用辅助功能、事件投递或外部进程")
    if ("_CGEventTapCreate" in imports) != (name == "MouseScrolling.bundle"):
        raise ValueError(f"{name} 事件过滤器与审核范围不符")


def verify_probe(app, plan):
    contents = app / "Contents"
    preflight = ctypes.CDLL(None).dlopen_preflight
    preflight.argtypes = [ctypes.c_char_p]
    preflight.restype = ctypes.c_bool
    subprocess.run(["codesign", "--verify", "--strict", "--deep", app], check=True)
    host = contents / "MacOS/OneBoard"
    imports = subprocess.check_output(["nm", "-u", host], text=True)
    check_imports("OneBoard", imports)
    entitlements = subprocess.check_output(["codesign", "-d", "--entitlements", "-", "--xml", app])
    if plistlib.loads(entitlements) != {"com.apple.security." + key: True for key in plan["storeEntitlements"]}:
        sys.exit("实际签名权限与渠道清单不符")
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    if info["CFBundleIdentifier"] != "invalid.oneboard.storeprobe" or any(
            key in info for key in ("CFBundleURLTypes", "NSServices", "OneBoardPluginMarketplacePublicKey")):
        sys.exit("实验包标识或系统入口未隔离")
    for key in ("NSMicrophoneUsageDescription", "NSScreenCaptureUsageDescription", "NSLocationUsageDescription",
                "NSCalendarsFullAccessUsageDescription", "NSRemindersFullAccessUsageDescription"):
        if not info.get(key, "").strip():
            sys.exit(f"实验包缺少用途说明 {key}")
    expected = {row["entry"]: "com.oneboard.plugin." + name for name, row in plan["plugins"].items()
                if row["store"] == "embedded"}
    if sorted(info.get("OneBoardOptInModules", [])) != sorted(expected.values()):
        sys.exit("缺少内置模块首次启用保护")
    root = contents / "PlugIns"
    if set(expected) != {item.name for item in root.iterdir()}:
        sys.exit("内置模块与清单不符")
    for path in contents.rglob("*"):
        if path.is_symlink() or path.suffix.lower() in {".zip", ".sh", ".app", ".dmg", ".pkg"}:
            sys.exit(f"实验包包含未批准的文件 {path.name}")
    for entry, plugin_id in expected.items():
        directory = root / entry / "Contents"
        metadata = plistlib.loads((directory / "Info.plist").read_bytes())
        manifest = json.loads((directory / "Resources/manifest.json").read_text())
        original = json.loads((ROOT / "Plugins" / plugin_id / "manifest.json").read_text())
        original = store_manifest(original)
        if manifest != original or metadata["CFBundleIdentifier"] != plugin_id:
            sys.exit(f"{entry} 实际打包清单或标识错误")
        binary = directory / "MacOS" / metadata["CFBundleExecutable"]
        if not binary.is_file() or binary.is_symlink():
            sys.exit(f"{entry} 原生入口缺失")
        if not preflight(os.fsencode(binary.absolute())):
            sys.exit(f"{entry} dyld 预检失败")
        if not metadata.get("NSPrincipalClass"):
            sys.exit(f"{entry} 缺少入口类")
        imports = subprocess.check_output(["nm", "-u", binary], text=True)
        linked = subprocess.check_output(["otool", "-L", binary], text=True).splitlines()[1:]
        for line in linked:
            library = line.strip().split(" (", 1)[0]
            if not library.startswith(("/usr/lib/", "/System/Library/Frameworks/")) and library not in (
                    "@rpath/libLocalIntelligence.dylib", "@rpath/libswiftCompatibilitySpan.dylib"):
                sys.exit(f"{entry} 存在未审核的动态依赖 {library}")
        if entry == "LocalIntelligence.bundle":
            metal = directory / "Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
            if not metal.is_file() or not metal.stat().st_size:
                sys.exit("本地智能缺少 Metal 资源")
        check_imports(entry, imports)
    print("实验包模块、清单与受限符号检查通过", sorted(expected))


def fingerprint():
    digest = hashlib.sha256()
    paths = subprocess.check_output(["git", "ls-files", "-co", "--exclude-standard", "-z"]).split(b"\0")
    for raw in sorted(set(paths) - {b""}):
        path = Path(os.fsdecode(raw))
        if path.parts[0] in ("OneBoard", "Plugins", "CoreRust", "script") and path.is_file() and not path.is_symlink():
            digest.update(raw + b"\0")
            with path.open("rb") as source:
                for chunk in iter(lambda: source.read(1048576), b""):
                    digest.update(chunk)
    return digest.hexdigest()


def run_scenarios(store):
    output = CACHE / ("store-scenarios" if store else "website-scenarios")
    plugins = ROOT / "Plugins"
    # Match the SDK selected by the screenshot build, including SwiftUI macro support.
    sdk = Path("/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")
    if not sdk.is_dir():
        sdk = Path(subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip())
    command = ["nice", "-n", "10", "xcrun", "swiftc", "-sdk", sdk, "-Onone", "-j", "4", "-swift-version", "5", "-parse-as-library",
               "-target", os.uname().machine + "-apple-macosx15.0", "-module-cache-path", CACHE / "modules"]
    if store:
        command.append("-DONEBOARD_MAC_APP_STORE")
    command.extend([plugins / "_SDK/OneBoardPluginSDK.swift", plugins / "_SDK/VideoExport.swift",
                    *sorted((plugins / "com.oneboard.plugin.screenshot/Sources").glob("*.swift")),
                    plugins / "com.oneboard.plugin.mouse-scrolling/Sources/MouseScrollConfiguration.swift",
                    plugins / "com.oneboard.plugin.mouse-scrolling/Sources/MouseScrollService.swift",
                    plugins / "com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services/ScreenMemoryWindowPolicy.swift",
                    plugins / "com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services/ScreenMemoryFileVault.swift",
                    ROOT / "script/tests/channel_plugin_scenarios.swift", "-o", output])
    compiled = subprocess.run(command)
    return compiled if compiled.returncode else subprocess.run([output])


def run_checks(plan, release, wait):
    CACHE.mkdir(parents=True, exist_ok=True)
    before = fingerprint()
    print("源码", subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(), before, flush=True)
    failures = []
    for flag, label in ((["-Xswiftc", "-DONEBOARD_MAC_APP_STORE"], "商店"), ([], "官网")):
        args = ["--package-path", "OneBoard", "--scratch-path", str(CACHE / ("host" if flag else "website")),
                "-j", "4", "--disable-automatic-resolution"] + flag
        build = ["bash", "script/build_store_probe.sh"] if flag else ["nice", "-n", "10", "swift", "build", *args, "--product", "OneBoard"]
        for task, command in (("构建", build), ("插件场景", None), ("共享测试", ["nice", "-n", "10", "swift", "test", *args,
                                                        "--filter", "ChannelPolicyTests|QuickLaunchModifierAndSecureInputTests" + ("" if flag else "|ProcessRunnerTests|AppUpdateCoordinatorTests|AppUpdateInstallerTests")])):
            deadline = time.monotonic() + wait
            while subprocess.run(["pgrep", "-x", "xcodebuild|swift-build|swift-test|cargo|swift-frontend"],
                                 stdout=subprocess.DEVNULL).returncode != 1:
                if time.monotonic() >= deadline:
                    break
                time.sleep(2)
            else:
                if fingerprint() != before:
                    sys.exit("等待期间源码改变，剩余项目未验")
                if command is None:
                    result = run_scenarios(bool(flag))
                else:
                    result = subprocess.run(command, env=dict(os.environ, ONEBOARD_PROBE_WAIT=str(wait)))
                print(label, task, "失败" if result.returncode else "通过", flush=True)
                if result.returncode:
                    failures.append(label + task + "失败")
                if fingerprint() != before:
                    sys.exit("源码改变，剩余项目未验")
                continue
            print(label, task, "未验，另有构建或测试")
            failures.append(label + task + "未验")

    pending = [k for k, v in plan["plugins"].items() if v["store"] != "embedded"]
    print("商店待装配", pending)
    if failures:
        print("未通过项目", failures)
    if release:
        sys.exit("发布门禁未通过，官网发行签名、商店正式签名、双渠道真机回归与资源基准未验")
    if failures:
        sys.exit(1)


if __name__ == "__main__":
    os.chdir(ROOT)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--full", action="store_true")
    parser.add_argument("--build", action="store_true", help="串行开发构建与共享测试")
    parser.add_argument("--probe", type=Path, help="核对实验包实际装配")
    parser.add_argument("--wait", type=int, default=0, help="每步等待空闲的最长秒数")
    args = parser.parse_args()
    data = json.loads(PLAN.read_text())
    issues = audit(data)
    if issues:
        sys.exit("\n".join(issues))
    print("静态清单一致，插件", len(data["plugins"]), "商店内置", sum(
        v["store"] == "embedded" for v in data["plugins"].values()), "构建、签名和运行另验", flush=True)
    if args.probe:
        verify_probe(args.probe, data)
    if args.full or args.build:
        run_checks(data, args.full, args.wait)

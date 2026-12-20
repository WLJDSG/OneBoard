"""Shared simulator selection and isolated XCUITest / launch checks for OneBoardMobile."""
import argparse
from contextlib import contextmanager
import fcntl
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from uuid import UUID

ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / ".build-work/remote"
MODELS = {"iphone": "iPhone-16", "ipad": "iPad-Pro-11-inch-M4-16GB"}
RUNTIME = "com.apple.CoreSimulator.SimRuntime.iOS-18-2"
BUNDLE = "com.oneboard.mobile"
STAGE = Path(f"/private/tmp/OneBoardInteraction-{os.getuid()}")
SMOKE = Path(f"/private/tmp/oneboard-remote-sim-{os.getuid()}")


def physical(path):
    if not str(path).isascii() or path.resolve(strict=True) != path:
        raise RuntimeError("Expected a physical ASCII path without symlinks")
    return path


def owned_file(path):
    info = physical(path).stat()
    if not path.is_file() or info.st_uid != os.getuid() or info.st_nlink != 1 or info.st_mode & 0o022:
        raise RuntimeError("Unexpected test file owner, permissions or hard link")
    return path


def prepare(folder):
    folder.mkdir(mode=0o700, exist_ok=True)
    info = physical(folder).stat()
    if info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise RuntimeError("Expected a private simulator directory")


def command(*args, timeout=90, log=None, check=True, quiet=False):
    if not all(str(a).isascii() for a in args):
        raise RuntimeError("Use ASCII paths for simulator commands")
    # simctl can emit warnings on stderr alongside a successful UUID or JSON response.
    return subprocess.run(args, text=True, check=check, timeout=timeout, stdout=log or subprocess.PIPE,
                          stderr=subprocess.STDOUT if log else subprocess.DEVNULL if quiet else None)


class Devices:
    """Xcode needs the standard set. The prebuilt smoke test uses its own private set."""
    def __init__(self, smoke):
        self.work = SMOKE if smoke else STAGE
        self.root = self.work / "Devices" if smoke else Path.home() / "Library/Developer/CoreSimulator/Devices"
        self.name = "OneBoard Remote Smoke " if smoke else "OneBoard Remote Icon Test "
        self.suffix = ".smoke-id" if smoke else ".icon-id"
        self.args = ["--set", str(self.root)] if smoke else []
        prepare(self.work)
        if smoke:
            prepare(self.root)
        self.lock = os.open(self.work / ".lock", os.O_CREAT | os.O_WRONLY | os.O_NOFOLLOW, 0o600)
        try:
            fcntl.flock(self.lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            sys.exit("Another OneBoard simulator test is running.")
        os.chdir(self.work)
        os.environ["PWD"] = str(self.work)
        physical(Path.home())
        for key in ("HOME", "TMPDIR", "DEVELOPER_DIR"):
            if os.environ.get(key):
                os.environ[key] = str(physical(Path(os.environ[key]).resolve(strict=True)))
        os.environ["PATH"] = os.pathsep.join(entry for entry in os.get_exec_path()
                                             if entry.isascii() and os.path.isabs(entry))
        for key in tuple(os.environ):
            if (key in ("OLDPWD", "SIMULATOR_DEVICE_SET_PATH") or key.startswith("SIMCTL_CHILD_")
                    or not os.environ[key].isascii()):
                os.environ.pop(key)

    def sim(self, *args, timeout=90):
        return command("/usr/bin/xcrun", "simctl", *self.args, *args, timeout=timeout).stdout.strip()

    def exact_device(self, kind, verifying=None):
        name = self.name + kind
        alternate = name + " (managed)"
        model = "com.apple.CoreSimulator.SimDeviceType." + MODELS[kind]
        marker = self.work / (kind + self.suffix)
        data = json.loads(self.sim("list", "--json"))
        if not any(r["identifier"] == RUNTIME and r["isAvailable"] for r in data["runtimes"]):
            raise RuntimeError("Install the iOS 18.2 simulator runtime in Xcode.")
        if not any(t["identifier"] == model for t in data["devicetypes"]):
            raise RuntimeError("Missing simulator device type " + model)
        if marker.is_symlink():
            raise RuntimeError("Refusing a simulator marker symlink")
        creating = not marker.exists()
        if not creating:
            uid = str(UUID(owned_file(marker).read_text().strip())).upper()
            if verifying and uid != verifying:
                raise RuntimeError("Dedicated simulator marker changed during the test")
        else:
            if verifying:
                raise RuntimeError("Missing simulator marker after shutdown")
            names = {d["name"] for group in data["devices"].values() for d in group}
            # Never adopt an unmarked device, even if its model and name match.
            if alternate in names:
                raise RuntimeError("Unmarked managed simulator already exists. Check the ownership marker.")
            uid = str(UUID(self.sim("create", alternate if name in names else name, model, RUNTIME))).upper()
            with marker.open("x") as output:
                output.write(uid)
            data["devices"] = json.loads(self.sim("list", "devices", "--json"))["devices"]
        for attempt in range(15):
            matches = [(runtime, d) for runtime, group in data["devices"].items()
                       for d in group if d["udid"].upper() == uid]
            if not matches and creating and attempt < 14:
                time.sleep(1)
                data["devices"] = json.loads(self.sim("list", "devices", "--json"))["devices"]
                continue
            if len(matches) != 1:
                raise RuntimeError("Missing or ambiguous marked simulator. No other device will be used.")
            runtime, d = matches[0]
            if (runtime != RUNTIME or d["name"] not in (name, alternate)
                    or d.get("deviceTypeIdentifier") != model or not d.get("isAvailable", True)):
                raise RuntimeError("Marked simulator has an unexpected runtime, name or model")
            if d["state"] == "Shutdown":
                expected = self.root / uid / "data"
                if physical(Path(d["dataPath"])) != expected or expected.stat().st_uid != os.getuid():
                    raise RuntimeError("Unexpected simulator data directory")
                return uid
            if d["state"] not in ("Creating", "Shutting Down") or attempt == 14:
                raise RuntimeError("Dedicated simulator is busy. It will not be interrupted.")
            time.sleep(1)
            data["devices"] = json.loads(self.sim("list", "devices", "--json"))["devices"]

    @contextmanager
    def running(self, kind):
        uid = self.exact_device(kind)
        self.sim("boot", uid)
        try:
            self.sim("bootstatus", uid, timeout=240)
            yield uid
        finally:
            self.sim("shutdown", uid)
            self.exact_device(kind, verifying=uid)


def build(inputs):
    # Each snapshot starts empty. Only relative framework links inside this snapshot are allowed.
    mobile = Path("OneBoardMobile")
    paths = [mobile / name for name in ("Sources", "Tests", "UITests", "Assets.xcassets", "project.yml",
                                       "Info.plist", "OneBoardMobile.entitlements")]
    plugin = Path("Plugins/com.oneboard.plugin.remote-desktop")
    paths += [plugin / p for p in ("Engine/Shared", "Engine/Cloud", "Verification/MobileFixture.swift")]
    paths += [Path("CoreRust/crates/oneboard-remote/include"),
              Path(".build-work/remote/Vendor/WebRTC.xcframework"),
              Path(".build-work/remote/Rust/aarch64-apple-ios-sim/release/liboneboard_remote.a")]
    for rel in paths:
        source, dest = ROOT / rel, inputs / rel
        if source.resolve(strict=True) != source:
            raise RuntimeError("Unexpected link in simulator build inputs")
        dest.parent.mkdir(exist_ok=True, parents=True)
        if source.is_dir():
            subprocess.run(["/usr/bin/ditto", source, dest], check=True, timeout=60)
        else:
            shutil.copy2(source, dest)
    for child in inputs.rglob("*"):
        resolved = child.resolve(strict=True)
        if not str(child).isascii() or not str(resolved).isascii() or not resolved.is_relative_to(inputs):
            raise RuntimeError("Invalid staging path or link")
    derived = STAGE / "DerivedData"
    derived.mkdir(exist_ok=True)
    physical(derived)
    mobile = inputs / mobile
    command("xcodegen", "generate", "--spec", mobile / "project.yml")
    command("nice", "-n", "10", "xcodebuild", "-quiet", "-scheme", "RemoteInteraction",
            "-project", mobile / "OneBoardMobile.xcodeproj", "-configuration", "Debug",
            "-destination", "generic/platform=iOS Simulator", "-derivedDataPath", derived,
            "-disableAutomaticPackageResolution", "-jobs", "4", "ARCHS=arm64", "ONLY_ACTIVE_ARCH=YES",
            "SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG ONEBOARD_REMOTE_UI_TESTS",
            "REMOTE_USE_CLOUD=NO", "build-for-testing", log=sys.stdout, timeout=420)
    products = physical(derived / "Build/Products")
    source, = products.glob("RemoteInteraction_*.xctestrun")
    spec = plistlib.loads(physical(source).read_bytes())
    spec["RemoteUITests"]["PreferredScreenCaptureFormat"] = "screenshots"
    spec["RemoteUITests"]["SystemAttachmentLifetime"] = "deleteOnSuccess"
    target = products / "Interaction.xctestrun"
    with tempfile.NamedTemporaryFile(dir=products, delete=False) as output:
        output.write(plistlib.dumps(spec))
    os.replace(output.name, target)
    return target


def events(devices, uid):
    # During the first run the app may not have been installed yet.
    result = command("/usr/bin/xcrun", "simctl", *devices.args, "get_app_container", uid, BUNDLE, "data",
                     check=False, quiet=True)
    if result.returncode:
        return None, b""
    container = physical(Path(result.stdout.strip()))
    if container.parent != devices.root / uid / "data/Containers/Data/Application":
        raise RuntimeError("Unexpected OneBoardMobile data container")
    path = container / "Library/Caches/OneBoardTestEvents.jsonl"
    if not path.exists():
        return None, b""
    info = owned_file(path).stat()
    if info.st_size > 512 * 1024:
        raise RuntimeError("Invalid fixture log size")
    return info.st_ino, path.read_bytes()


def execute(devices, kind, inputs, runfile, cases):
    stamp = kind + "-ui-" + str(int(time.time()))
    result = STAGE / (stamp + ".xcresult")
    screens = STAGE / (stamp + "-screens")
    if any(p.exists() or p.is_symlink() for p in (result, screens)):
        raise RuntimeError("Previous test output already exists")
    report = CACHE / stamp
    report.mkdir()
    print("Starting", stamp, flush=True)
    fresh = not (STAGE / (kind + devices.suffix)).exists()
    with devices.running(kind) as uid:
        seeded = STAGE / (kind + ".seeded")
        if seeded.exists() or seeded.is_symlink():
            owned_file(seeded)
        if fresh or not seeded.exists():
            photo = physical(inputs / "OneBoardMobile/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
            devices.sim("addmedia", uid, str(photo))
            if not seeded.exists():
                seeded.touch(exist_ok=False)
        previous, prefix = events(devices, uid)
        with (report / "tests.log").open("w") as log:
            test = command("nice", "-n", "10", "xcodebuild", "test-without-building",
                           "-xctestrun", runfile, "-destination", "platform=iOS Simulator,id=" + uid,
                           "-jobs", "4", "-parallel-testing-enabled", "NO", "-collect-test-diagnostics", "never",
                           "-resultBundlePath", result,
                           *["-only-testing:" + value for value in cases or ["RemoteUITests"]],
                           log=log, timeout=1080, check=False)
        inode, latest = events(devices, uid)
        if previous == inode and latest.startswith(prefix):
            latest = latest[len(prefix):]
        if latest:
            (report / "events.jsonl").write_bytes(latest)
        if result.exists():
            command("xcrun", "xcresulttool", "export", "attachments", "--path", physical(result),
                    "--output-path", screens, timeout=90)
            shutil.move(physical(screens), report / "screens")
            shutil.move(result, report / "results.xcresult")
        print(kind, "exit", test.returncode, flush=True)
        return test.returncode if test.returncode >= 0 else 1


def smoke(devices, kind, source, stage):
    if source.suffix != ".app" or not (source / "Info.plist").is_file():
        sys.exit("Build OneBoardMobile for iphonesimulator first, or provide the .app path.")
    app = stage / "OneBoardMobile.app"
    shutil.copytree(source, app, symlinks=True)
    if any(p.is_symlink() or not str(p).isascii() for p in app.rglob("*")):
        sys.exit("Simulator staging requires a physical ASCII tree without symlinks.")
    info = plistlib.loads((physical(app) / "Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != BUNDLE or info.get("DTPlatformName") != "iphonesimulator":
        sys.exit("Expected the OneBoardMobile simulator app.")
    for key in ("CFBundleIcons", "CFBundleIcons~ipad"):
        primary = info.get(key, {}).get("CFBundlePrimaryIcon", {})
        if primary.get("CFBundleIconName") != "AppIcon" or not primary.get("CFBundleIconFiles"):
            sys.exit("Missing primary app icon: " + key)
    if not (app / "Assets.car").is_file():
        sys.exit("Missing compiled asset catalog.")
    for binary in [app / "OneBoardMobile", *app.glob("*.debug.dylib")]:
        deps = command("/usr/bin/otool", "-L", binary, timeout=15).stdout
        if not deps.isascii() or "liboneboard_remote.dylib" in deps or "/Users/" in deps:
            sys.exit("Rebuild the simulator app with the static Rust archive.")
    with devices.running(kind) as uid:
        devices.sim("install", uid, str(app), timeout=120)
        if os.environ.get("ONEBOARD_SIM_HOME") == "1":
            time.sleep(4)
            home = stage / "Home.png"
            devices.sim("io", uid, "screenshot", str(home))
            with tempfile.NamedTemporaryFile(dir=CACHE, delete=False) as output:
                output.write(physical(home).read_bytes())
            os.replace(output.name, CACHE / ("Home-" + kind + ".png"))
        launch = devices.sim("launch", uid, BUNDLE)
        match = re.fullmatch(re.escape(BUNDLE) + r": ([1-9][0-9]*)", launch)
        if not match:
            sys.exit("No OneBoardMobile PID returned by simctl.")
        pid = match.group(1)
        time.sleep(5)
        process = command("/bin/ps", "-p", pid, "-o", "comm=", timeout=5)
        if Path(process.stdout.strip()).name != "OneBoardMobile":
            sys.exit("OneBoardMobile exited or its PID was reused.")
    print(f"PASS {kind} OneBoardMobile PID {pid} alive after 5s, test device shut down.")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--smoke", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("device", type=str.lower, choices=["iphone", "ipad", "both"])
    parser.add_argument("cases", nargs="*", help="RemoteUITests/Class/testMethod")
    args = parser.parse_args()
    if args.smoke and (args.device == "both" or len(args.cases) > 1):
        parser.error("Usage: bash test-simulator.sh [iphone|ipad] [OneBoardMobile.app]")
    if not args.smoke and any(not re.fullmatch(r"RemoteUITests(?:/\w+){0,2}(?:\(\))?", case, re.ASCII)
                              for case in args.cases):
        parser.error("Use RemoteUITests, RemoteUITests/Class or RemoteUITests/Class/testMethod")
    source = (Path(args.cases[0]).resolve() if args.smoke and args.cases else
              CACHE / "DerivedData/Build/Products/Debug-iphonesimulator/OneBoardMobile.app")
    os.umask(0o077)
    CACHE.mkdir(parents=True, exist_ok=True)
    if CACHE.resolve(strict=True) != CACHE:
        parser.error("Unexpected project cache link")
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    devices = Devices(args.smoke)
    with tempfile.TemporaryDirectory(prefix="Inputs-", dir=devices.work) as snapshot:
        inputs = physical(Path(snapshot))
        if args.smoke:
            return smoke(devices, args.device, source, inputs)
        runfile = build(inputs)
        targets = MODELS if args.device == "both" else [args.device]
        return max(execute(devices, kind, inputs, runfile, args.cases) for kind in targets)


if __name__ == "__main__":
    sys.exit(main())

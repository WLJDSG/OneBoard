"""Compile only reviewed fixture entry points. No executable, path or operation comes from an RPC."""

import json
import os
import platform
import plistlib
import re
import shutil
import subprocess as sp
from contextlib import contextmanager
from functools import lru_cache
from pathlib import Path

from swift_test_host import link_host

from . import scope

SRC = Path(__file__).resolve().parent
TESTS = SRC.parent
ROOT = TESTS.parents[1]
WORK = ROOT / ".build-work"
PLUGINS = ROOT / "Plugins"
SDK = PLUGINS / "_SDK"
PREFIX = "com.oneboard.plugin."
NICE = ["nice", "-n", "10"]
SWIFT = NICE + [
    "xcrun",
    "swiftc",
    "-j",
    "4",
    "-swift-version",
    "5",
    "-target",
    f"{platform.machine()}-apple-macosx15.0",
]
PLUGIN_SDK = Path("/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")
if PLUGIN_SDK.exists():
    SWIFT.extend(["-sdk", PLUGIN_SDK])
WIRE = [TESTS / "mcp_stdio.swift", SRC / "CoverageWire.swift"]


def run(command, *, cwd=None, timeout=180):
    sp.run(command, cwd=cwd, check=True, timeout=timeout)


def sign(path):
    run(["codesign", "--force", "--sign", "-", path], timeout=30)


def sources(plugin):
    return PLUGINS / (PREFIX + plugin) / "Sources"


def bundle_info(path, identifier, principal, extra):
    info = dict(
        CFBundleIdentifier=identifier,
        CFBundleVersion="1",
        CFBundleExecutable="Receiver",
        CFBundlePackageType="BNDL",
        NSPrincipalClass=principal,
        **extra,
    )
    binary = path / "Contents/MacOS/Receiver"
    binary.parent.mkdir(parents=True)
    (path / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
    return binary


def plugin_root(home):
    return home / "Library/Application Support/OneBoard/Plugins"


def install_probe(home, identifier, principal, *, launcher=False, shared=None):
    folder = plugin_root(home) / identifier
    bundle = folder / "Receiver.bundle"
    folder.mkdir(parents=True)
    manifest = dict(
        id=identifier,
        name=identifier,
        version="1.0.0",
        pluginApiVersion=2,
        kind="nativeBundle",
        entry="Receiver.bundle",
        permissions=[],
    )
    if identifier == "dev.fixture.receiver":
        manifest.update(
            permissions=["filesystem.selected"],
            features=[
                dict(id="pair", title="Pair", action="receive", finderSelection=True),
                dict(id="current", title="Current", action="execute", shortcut=True, menu=True),
            ],
        )
    if identifier == PREFIX + "screen-memory":
        shutil.copytree(shared, bundle)
    else:
        combined = identifier == PREFIX + "local-intelligence"
        extra = {"OneBoardIntelligenceABI": "1"} if combined else {}
        binary = bundle_info(bundle, identifier, principal, extra)
        if launcher:
            run(
                SWIFT
                + [
                    "-emit-library",
                    "-module-name",
                    "RouteLauncher",
                    SDK / "OneBoardPluginSDK.swift",
                    SDK / "OneBoardPluginSQLite.swift",
                    *sorted(sources("launcher").glob("*.swift")),
                    SRC / "LauncherRoutes.swift",
                    "-lsqlite3",
                    "-o",
                    binary,
                ]
            )
        else:
            run(
                NICE
                + [
                    "xcrun",
                    "clang",
                    "-bundle",
                    "-fobjc-arc",
                    "-DRECEIVER=" + principal,
                    *(["-DCOMBINED_IMAGE"] if combined else []),
                    SRC / "DispatchReceiver.m",
                    "-framework",
                    "Foundation",
                    "-o",
                    binary,
                ]
            )
        sign(bundle)
    (folder / "manifest.json").write_text(json.dumps(manifest))
    return bundle


def routes(home):
    shared = install_probe(home, PREFIX + "local-intelligence", "OneBoardLocalIntelligencePluginEntry")
    install_probe(home, PREFIX + "screen-memory", "OneBoardScreenMemoryPluginEntry", shared=shared)
    install_probe(home, "dev.fixture.receiver", "ThirdPartyProbe")
    for n, plugin in enumerate(
        [
            "calendar",
            "todo",
            "file-staging",
            "text-tools",
            "app-uninstaller",
            "gateway",
            "ai-hub",
            "screenshot",
        ]
    ):
        install_probe(home, PREFIX + plugin, f"RouteReceiver{n}")
    install_probe(home, PREFIX + "launcher", "LauncherRouteProbe", launcher=True)


def surfaces(home):
    catalog = json.loads((ROOT / "script/action_catalog.json").read_text())
    (home / "surface.json").write_text(
        json.dumps(
            dict(
                host=catalog["host"],
                calls=catalog["calls"],
                aliases=catalog["aliasProviders"],
                providers=sorted(catalog["plugins"]),
            )
        )
    )
    shared = install_probe(home, PREFIX + "local-intelligence", "OneBoardLocalIntelligencePluginEntry")
    install_probe(home, PREFIX + "screen-memory", "OneBoardScreenMemoryPluginEntry", shared=shared)
    for n, plugin in enumerate(sorted(set(catalog["plugins"]) - {"local-intelligence", "screen-memory"})):
        install_probe(home, PREFIX + plugin, f"SurfaceReceiver{n}")


def host(home):
    binary = link_host(
        home,
        SRC / "HostRoutes.swift",
        "CoverageHost",
        testable=True,
        extra_sources=[
            *WIRE,
            SRC / "HostSurfaces.swift",
            SRC / "HostData.swift",
            SRC / "HostServices.swift",
            SRC / "HostTheme.swift",
            "-package-name",
            "oneboard",
        ],
    )
    sign(binary.parents[2])
    return binary


def core(home):
    library = ROOT / "CoreRust/target/debug/liboneboard_ffi.dylib"
    if not library.exists():
        raise RuntimeError("Run cargo build --locked -p oneboard-ffi in CoreRust first")
    shutil.copyfile(library, home / library.name)


@lru_cache
def temp():
    return Path(sp.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()).resolve()


@lru_cache
def cache_root():
    return Path(sp.check_output(["getconf", "DARWIN_USER_CACHE_DIR"], text=True).strip()).resolve()


@contextmanager
def device_cache(home, binary):
    # Metal uses confstr(DARWIN_USER_CACHE_DIR) even with CFFIXED_USER_HOME. Redirect only
    # this newly signed fixture's own cache. Never reuse, replace or grant write access to a real cache.
    bundle_id = plistlib.loads((binary.parents[1] / "Info.plist").read_bytes())["CFBundleIdentifier"]
    with scope.cache_redirect(home, cache_root(), bundle_id):
        yield


def policy(home, binary, name):
    # File reads are restricted even for an inherited absolute path or a symlink.
    def quoted(value):
        return json.dumps(str(value), ensure_ascii=False)

    assert home in binary.resolve().parents
    assert re.fullmatch(r"Coverage[A-Za-z0-9]{1,32}", binary.name)
    executables = [binary]
    if name in {"theme", "sdk_package", "sdk_rollback"}:
        executables.append("/usr/bin/ditto")
    if name == "archives":
        executables.extend(binary.parent / item for item in ("oneboard-files", "7zz"))
    if name == "lease":
        executables.extend(
            binary.parents[1] / "Helpers" / item for item in ("oneboard-capture-guardian", "NetworkSettings")
        )
    if name == "finder":
        (home / "blocked").mkdir()
        executables.append("/usr/bin/zip")
    processes = " ".join("(literal " + quoted(p) + ")" for p in executables)
    # A full volume can reject the video copy but still accept tiny thumbnails and metadata.
    failure = '(deny file-write* (regex #"/recording[.]mp4$"))' if name == "recording_full" else ""
    if name == "recording_meta":
        failure = '(deny file-write* (regex #"/meta[.]json$"))'
    if name == "finder":
        failure = f"(deny file-write* (subpath {quoted(home / 'blocked')}))"
    if name == "staging":
        protected = home / "access-lost.txt"
        protected.write_bytes(b"abc")
        failure = f"(deny file-read* (literal {quoted(protected)}))"
    # Foundation .atomic stages beside other NSIRD directories. Never allow the whole TemporaryItems tree.
    scratch = re.escape(str(temp() / "TemporaryItems" / ("NSIRD_" + binary.name + "_")))
    if name == "lease":
        guardian = re.escape(str(temp() / "TemporaryItems" / "NSIRD_oneboard-capture-guardian_"))
        failure = f'(allow file-write* file-read-data (regex #"^{guardian}[a-zA-Z0-9]+(/.*)?$"))'
    return f"""(version 1)
(allow default)
(deny network*)
(deny process-exec*)
(allow process-exec* {processes})
(deny signal (target others))
(deny file-write*)
(allow file-write* (subpath {quoted(home)}) (literal "/dev/null"))
(deny file-read-data (require-all (vnode-type REGULAR-FILE) (require-any
    (subpath {quoted(Path.home())}) (subpath {quoted(home.parent)}) (subpath {quoted(temp())})
    (subpath {quoted(cache_root())}))))
(allow file-read-data (subpath {quoted(home)}))
(allow file-write* file-read-data (regex #"^{scratch}[a-zA-Z0-9]+(/.*)?$"))
{failure}
(deny file-read* (subpath {quoted(Path.home() / "Library/Application Support/OneBoard")})
                 (subpath {quoted(Path.home() / "Library/Group Containers")})
                 (subpath {quoted(Path.home() / "Library/Preferences")}))
(deny mach-lookup (global-name "com.apple.securityd") (global-name "com.apple.cfprefsd.agent")
    (global-name "com.apple.cfprefsd.daemon") (global-name "com.apple.cloudd")
    (global-name "com.apple.CalendarAgent") (global-name "com.apple.pboard")
    (global-name "com.apple.usernotifications.usernotificationservice"))
(deny user-preference-write)
(deny user-preference-read (preference-domain "com.oneboard.mac"))"""


def environment(home, name=None):
    env = dict(
        HOME=str(home),
        TMPDIR=str(home / "tmp") + "/",
        CFFIXED_USER_HOME=str(home),
        PATH="/usr/bin:/bin",
        LANG="en_US.UTF-8",
    )
    if name == "lease":
        env["ONEBOARD_TEST_NETWORKSETUP"] = str(home / "CoverageNetwork.app/Contents/Helpers/NetworkSettings")
        env["ONEBOARD_TEST_STATE"] = str(home / "settings.json")
    return env


def prepare(home):
    assert not home.is_symlink() and home.resolve().parent.parent == WORK.resolve()
    assert home.name.startswith("ob-case-") and not list(home.iterdir())
    os.chmod(home, 0o700)
    (home / "tmp").mkdir()
    (home / "Library/Preferences").mkdir(parents=True)
    (home / "Library/Caches").mkdir()
    (home / "Library/Application Support").mkdir()
    (home / "external").symlink_to(home.parent / "outside")

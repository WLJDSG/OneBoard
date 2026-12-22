"""Link temporary test applications against existing OneBoard SwiftPM objects."""
import os
import pathlib
import platform
import plistlib
import shlex
import subprocess

root = pathlib.Path(__file__).resolve().parents[2]


def products(configuration="debug"):
    return pathlib.Path(subprocess.check_output(
        ["nice", "-n", "10", "swift", "build", "--package-path", str(root / "OneBoard"),
         "-j", "4", "-c", configuration, "--show-bin-path"], text=True).strip()).resolve()


def link_host(home, source, name, *, configuration="debug", testable=False, extra_sources=()):
    build = products(configuration)
    app = home / (name + ".app")
    contents = app / "Contents"
    binary = contents / "MacOS" / name
    binary.parent.mkdir(parents=True)
    with (contents / "Info.plist").open("wb") as file:
        identifier = "com.oneboard.settings-smoke" if name == "SettingsSmoke" else "dev.fixture." + name
        plistlib.dump({"CFBundleIdentifier": identifier, "CFBundleName": name, "CFBundleExecutable": name,
                       "CFBundlePackageType": "APPL", "LSUIElement": True}, file)
    link_file = build / "OneBoard.product/Objects.LinkFileList"
    if link_file.exists():
        objects = shlex.split(link_file.read_text())
        objects = [path for path in objects if "/OneBoard.build/" not in path]
        modules = build / "Modules"
        crypto_module = build / "CryptoBridge.build/module.modulemap"
    else:
        # Xcode 27 默认 Swift Build 将各库合并为 Products 下的 .o，模块也位于该目录。
        intermediates = build.parent.parent / "Intermediates.noindex"
        link_file = (intermediates / "OneBoard.build" / configuration.capitalize() /
                     "OneBoard-p.build/Objects-normal" / platform.machine() / "OneBoard.LinkFileList")
        objects = shlex.split(link_file.read_text())
        objects = [path for path in objects if "/OneBoard-p.build/" not in path]
        modules = build
        crypto_module = intermediates / "GeneratedModuleMaps/CryptoBridge.modulemap"
    crypto = pathlib.Path(os.environ.get("ONEBOARD_OPENSSL_ROOT",
        str(root / (".build-work/openssl-3.6.3-" + platform.machine())))) / "lib/libcrypto.a"
    command = ["nice", "-n", "10", "swiftc", "-j", "4", str(source), *extra_sources, "-I", str(modules),
               "-Xcc", "-fmodule-map-file=" + str(crypto_module),
               "-I", str(root / "OneBoard/.build/checkouts/GRDB.swift/Sources/CSQLite"),
               "-target", platform.machine() + "-apple-macosx15.0", "-o", str(binary), "-lsqlite3",
               "-framework", "AppKit", "-framework", "LocalAuthentication", "-framework", "Security"] + objects + [str(crypto)]
    # swiftc 单独调用时可能选用比 SwiftPM 构建模块更旧的 Command Line Tools SDK。
    sdk = subprocess.check_output(
        ["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
    if testable:
        command.append("-parse-as-library")
    subprocess.run(command, check=True, env=dict(os.environ, SDKROOT=sdk), timeout=120)
    return binary

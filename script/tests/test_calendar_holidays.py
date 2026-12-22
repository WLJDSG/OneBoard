"""Run the Calendar panel offscreen against an isolated, mutable HTTP fixture."""
from pathlib import Path
import os
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
PLUGIN = ROOT / "Plugins/com.oneboard.plugin.calendar"


def run(*args, **kwargs):
    subprocess.run(args, check=True, timeout=240, **kwargs)


def main():
    work = ROOT / ".build-work"
    work.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        folder = Path(tmp)
        lib = folder / "liboneboard_weather.a"
        exe = folder / "CalendarHolidayTests"
        lunar = folder / "LunarSwift.o"
        sdk = Path("/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")
        if not sdk.exists():
            sdk = Path(subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip())
        compiler = ["nice", "-n", "10", "xcrun", "swiftc", "-j", "4", "-parse-as-library",
                    "-swift-version", "5", "-sdk", sdk, "-target", os.uname().machine + "-apple-macosx15.0"]
        run("bash", PLUGIN / "weather-cargo.sh", "build", lib)
        run(*compiler, "-module-name", "LunarSwift", "-whole-module-optimization", "-emit-module",
            "-emit-module-path", folder / "LunarSwift.swiftmodule", "-emit-object", "-o", lunar,
            *sorted((PLUGIN / "Vendor/LunarSwift").rglob("*.swift")))
        run(*compiler, "-I", folder, ROOT / "Plugins/_SDK/OneBoardPluginSDK.swift",
            ROOT / "OneBoard/Core/Resources/ResourceManager.swift", *sorted((PLUGIN / "Sources").glob("*.swift")),
            PLUGIN / "Tests/CalendarHolidayTests.swift", lunar, lib, "-o", exe)
        run(exe, ROOT / "calendar-holidays/cn/v1", folder,
            env=dict(os.environ, HOME=tmp, CFFIXED_USER_HOME=tmp, TMPDIR=tmp))


if __name__ == "__main__":
    main()

"""Exercise calendar, reminders, weather and notification state without user data."""
from pathlib import Path
import os
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main():
    calendar = ROOT / "Plugins/com.oneboard.plugin.calendar"
    todo = ROOT / "Plugins/com.oneboard.plugin.todo/Sources"
    work = ROOT / ".build-work"
    work.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        lib = Path(tmp) / "liboneboard_weather.a"
        exe = Path(tmp) / "services"
        sdk = Path("/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")
        if not sdk.exists():
            sdk = Path(subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip())
        subprocess.run(["bash", calendar / "weather-cargo.sh", "build", lib], check=True, timeout=240)
        subprocess.run(["nice", "-n", "10", "xcrun", "swiftc", "-j", "4", "-parse-as-library",
                        "-swift-version", "5", "-sdk", sdk, "-target", os.uname().machine + "-apple-macosx15.0",
                        ROOT / "Plugins/_SDK/OneBoardPluginSDK.swift", ROOT / "Plugins/_SDK/OneBoardPluginSQLite.swift",
                        ROOT / "OneBoard/Core/Resources/ResourceManager.swift", *sorted(todo.glob("*.swift")),
                        *(calendar / "Sources" / (name + ".swift") for name in
                          ["AppleCalendarSyncService", "CalendarRecurrence", "CalendarWeather", "CalendarWeatherLocation"]),
                        Path(__file__).with_name("schedule_services.swift"), "-lsqlite3", lib, "-o", exe],
                       check=True, timeout=180)
        subprocess.run([exe], env=dict(os.environ, HOME=tmp, CFFIXED_USER_HOME=tmp), check=True, timeout=20)


if __name__ == "__main__":
    main()

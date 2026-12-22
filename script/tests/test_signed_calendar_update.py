"""Exercise the actual signed Calendar bundle in an offscreen, offline fixture process."""
from pathlib import Path
from datetime import datetime, timedelta
import json
import plistlib
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def run(*args, **options):
    subprocess.run(args, check=True, timeout=60, **options)


def main():
    work = ROOT / ".build-work"
    work.mkdir(exist_ok=True)
    source = Path.home() / "Library/Application Support/OneBoard/Plugins/com.oneboard.plugin.calendar/Calendar.bundle"
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        home = Path(tmp).resolve()
        bundle = home / "Calendar.bundle"
        run("ditto", source, bundle)
        run("codesign", "--verify", "--strict", "--deep", bundle)
        info = subprocess.check_output(["codesign", "-dv", bundle], stderr=subprocess.STDOUT, text=True, timeout=10)
        if not {"TeamIdentifier=2P7R7KYFWG", "Identifier=com.oneboard.plugin.calendar"}.issubset(info.splitlines()):
            raise ValueError("Unexpected Calendar identity")
        exe = home / "CalendarFixture"
        run("nice", "-n", "10", "xcrun", "swiftc", "-j", "4", "-parse-as-library",
            Path(__file__).with_name("calendar_signed_update.swift"), "-o", exe)
        temp = Path(subprocess.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()).resolve()
        profile = f'''(version 1)
(allow default)
(deny network-outbound (remote ip "*:*"))
(deny file-write*)
(allow file-write* (subpath "{home}") (literal "/dev/null"))
(allow file-write* (subpath "{temp}/TemporaryItems"))
(deny file-read* (subpath "{Path.home()}/Library/Application Support/OneBoard"))
(deny mach-lookup (global-name "com.apple.cfprefsd.agent"))'''
        cache = home / "Library/Application Support/OneBoard/Calendar/Holidays/cn/v1"
        current = cache / f"{datetime.now().year}.plist"
        for phase in ("update", "offline", "unchanged", "corrected"):
            if phase in ("unchanged", "corrected"):
                # Age only the test timestamps, leaving the ETag and signed plugin intact.
                for path in cache.glob("*.plist"):
                    meta = plistlib.loads(path.read_bytes())
                    meta["checked"] -= timedelta(hours=25)
                    path.write_bytes(plistlib.dumps(meta, fmt=plistlib.FMT_BINARY))
            run("sandbox-exec", "-p", profile, exe, home, phase,
                env=dict(HOME=tmp, CFFIXED_USER_HOME=tmp, TMPDIR=tmp, PATH="/usr/bin:/bin"))
            saved = plistlib.loads(current.read_bytes())
            assert saved["etag"] == '"round-trip"'
            data = json.loads(saved["data"])
            assert data["revision"] == (100000 if phase == "corrected" else 99999)
            assert len(data["days"]) == (1 if phase == "corrected" else 28)
        run("codesign", "--verify", "--strict", "--deep", bundle)


if __name__ == "__main__":
    main()

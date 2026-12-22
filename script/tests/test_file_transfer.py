"""Run the staging server on loopback with a local signed Finder bundle."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main():
    bundle = Path(sys.argv[1]).resolve()
    subprocess.run(["codesign", "--verify", "--deep", "--strict", bundle], check=True)
    info = subprocess.run(["codesign", "-dv", bundle], check=True, text=True, capture_output=True)
    if "TeamIdentifier=2P7R7KYFWG" not in info.stderr.splitlines():
        raise ValueError("Unexpected Finder signer")
    plugins = ROOT / "Plugins"
    work = ROOT / ".build-work"
    work.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        home = Path(tmp)
        inbox = home / "inbox"
        inbox.mkdir()
        binary = home / "check"
        sdk = Path("/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")
        if not sdk.exists():
            sdk = Path(subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip())
        subprocess.run(["nice", "-n", "10", "xcrun", "swiftc", "-j", "4", "-swift-version", "5",
                        "-sdk", sdk, "-parse-as-library", "-D", "ONEBOARD_LANDROP_TEST", "-lsqlite3",
                        "-target", os.uname().machine + "-apple-macosx15.0",
                        plugins / "_SDK/OneBoardPluginSDK.swift", plugins / "_SDK/OneBoardPluginSQLite.swift",
                        *sorted((plugins / "com.oneboard.plugin.file-staging/Sources").glob("*.swift")),
                        Path(__file__).with_name("file_transfer.swift"), "-o", binary], check=True, timeout=180)
        subprocess.run([binary, inbox, bundle], check=True, timeout=30,
                       env=dict(os.environ, HOME=tmp, CFFIXED_USER_HOME=tmp))


if __name__ == "__main__":
    main()

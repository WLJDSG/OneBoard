"""Explicit T11 recording regression. Requires an idle, unlocked Mac with one display."""

import argparse
import json
import os
import re
import shutil
import signal
import subprocess as sp
import sys
import tempfile
import time
from pathlib import Path

import test_mcp_local_access as live
from swift_test_host import link_host

PLUGIN = "com.oneboard.plugin.screenshot"
SCENES = ("active", "paused", "resumed")


def build(d):
    identity = os.environ.get("ONEBOARD_CODESIGN_IDENTITY")
    if not identity or identity == "-":
        raise ValueError("A local development signing identity is required")
    sp.run(
        [
            "nice",
            "-n",
            "10",
            "swift",
            "build",
            "--package-path",
            live.ROOT / "OneBoard",
            "-j",
            "4",
            "--disable-automatic-resolution",
        ],
        check=True,
        timeout=1200,
        stdout=sp.DEVNULL,
    )
    binary = link_host(
        d, live.TESTS / "mcp_recording_host.swift", "RecordCheck", testable=True
    )
    host = binary.parents[2]
    result = sp.run(
        ["codesign", "--force", "--timestamp=none", "-s", identity, host],
        capture_output=True,
        timeout=60,
    )
    if result.returncode:
        raise RuntimeError("Could not sign the recording probe")
    main = d / "main.swift"
    shutil.copyfile(live.SOURCE / "controls.swift", main)
    sp.run(
        [
            "nice",
            "-n",
            "10",
            "xcrun",
            "swiftc",
            "-j",
            "4",
            "-swift-version",
            "5",
            "-D",
            "ONEBOARD_RECORDING_FIXTURE",
            main,
            live.SOURCE / "recording.swift",
            "-o",
            d / "keys",
        ],
        check=True,
        timeout=75,
    )
    return host


def profile(home):
    # ScreenRecordingEngine writes a system-temporary UUID movie before publishing history.
    prefix = re.escape(str(live.TEMP / "OneBoard-Recording-")).replace(r"\-", "-")
    uuid = "-".join("[A-F0-9]" * n for n in (8, 4, 4, 4, 12))
    policy = live.host_policy(home, home / "tmp")
    policy += f'\n(allow file-write* (regex #"^{prefix}{uuid}[.]mp4$"))'
    for existing in live.TEMP.glob("OneBoard-Recording-*.mp4"):
        policy += (
            f"\n(deny file-read* file-write* (literal {json.dumps(str(existing))}))"
        )
    policy += '\n(deny network-inbound (local ip "*:*"))'
    return policy


def verify_movie(meta, scale):
    info = json.loads(meta.read_bytes())
    movie = meta.with_name("recording.mp4")
    assert movie.resolve() == movie and movie.is_file() and not meta.is_symlink()
    assert info["mediaType"] == "recording" and info["videoPath"] == str(movie)
    size = (500 * scale, 300 * scale)
    assert (info["pixelWidth"], info["pixelHeight"]) == size, (info["pixelWidth"], info["pixelHeight"], size)
    for key in ("base.png", "rendered.png"):
        with meta.with_name(key).open("rb") as thumb:
            assert thumb.read(8) == b"\x89PNG\r\n\x1a\n"
    report = json.loads(
        sp.check_output(
            [
                "ffprobe",
                "-v",
                "error",
                "-show_streams",
                "-show_frames",
                "-show_entries",
                "frame=best_effort_timestamp_time:stream=codec_name,duration,width,height,nb_frames",
                "-of",
                "json",
                movie,
            ],
            timeout=12,
        )
    )
    (stream,) = report["streams"]
    assert (
        stream["codec_name"] == "h264" and (stream["width"], stream["height"]) == size
    )
    stamps = [float(v["best_effort_timestamp_time"]) for v in report["frames"]]
    assert len(stamps) == int(stream["nb_frames"]) and len(stamps) >= 4
    assert all(a < b for a, b in zip(stamps, stamps[1:]))
    duration = float(stream["duration"])
    assert 0.7 < duration < 9 and abs(duration - info["durationSeconds"]) < 0.6
    # Emit only the mean of each frame and discard it immediately after the color checks.
    rgb = sp.check_output(
        [
            "ffmpeg",
            "-nostdin",
            "-v",
            "error",
            "-xerror",
            "-threads",
            "2",
            "-i",
            movie,
            "-vf",
            "scale=1:1",
            "-fps_mode",
            "passthrough",
            "-pix_fmt",
            "rgb24",
            "-f",
            "rawvideo",
            "-",
        ],
        timeout=18,
    )
    assert len(rgb) == 3 * len(stamps)
    assert min(rgb[::3]) < 95 and max(rgb[::3]) > 170
    assert all(85 < v < 175 for v in rgb[1::3]), (
        "unexpected contents in synthetic region"
    )
    return len(stamps), round(duration, 3), size


def await_line(proc, log, expected, timeout=8):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        line = log.readline()
        if not line:
            if proc.poll() is not None:
                raise RuntimeError(f"Probe exited waiting for {expected}")
            time.sleep(0.04)
            continue
        if not line.startswith("RECORD "):
            continue
        fields = line.split()
        if fields[1] != expected:
            if fields[1] == "FAIL" and fields[-1].isalpha():
                raise RuntimeError(f"Recording probe failed in {fields[-1]}")
            raise RuntimeError(f"Unexpected step waiting for {expected}")
        return fields[2:]
    raise TimeoutError(expected)


def exercise(d, home, scene, proc, log):
    window, scale = await_line(proc, log, "READY", 12)
    assert window.isdecimal() and scale in ("1", "2")
    (d / "source-window").write_text(window)

    def control(request, expected):
        proc.stdin.write((request + "\n").encode())
        proc.stdin.flush()
        await_line(proc, log, expected)

    def ui(action):
        live.ax(d, "record=" + action)
        print("Recording", scene, action, flush=True)

    def maps():
        return sp.check_output(
            ["lsof", "-wnP", "-p", str(proc.pid), "-Fn"], text=True, timeout=7
        ).splitlines()

    paths = maps()
    assert not any(path.startswith("n" + str(live.PLUGINS)) for path in paths)
    assert any(
        path.startswith("n" + str(home)) and "/Screenshot.bundle/" in path
        for path in paths
    )
    control("start", "select")
    time.sleep(0.8)
    ui("select")
    time.sleep(1.55)
    (recording,) = [
        Path(line[1:])
        for line in maps()
        if line.startswith("n/")
        and re.fullmatch("OneBoard-Recording-[A-F0-9-]+[.]mp4", Path(line[1:]).name)
    ]
    assert (
        recording.parent in {live.TEMP, home / "tmp"} and recording.stat().st_size > 0
    )
    if scene != "active":
        ui("pause")
        time.sleep(0.85)
        if scene == "resumed":
            ui("resume")
            time.sleep(1.35)
    control("disable", "disabled")
    folder = home / "Library/Application Support/OneBoard/screenshot-history"
    for _ in range(80):
        if list(folder.glob("*/meta.json")) and not recording.exists():
            break
        time.sleep(0.1)
    assert not recording.exists()
    control("check", "closed")
    (meta,) = list(folder.glob("*/meta.json"))
    results = verify_movie(meta, int(scale))
    control("enable", "enabled")
    control("exit", "done")
    assert proc.wait(timeout=8) == 0
    assert list(folder.glob("*/meta.json")) == [meta]
    return results


def run(args, host, scene):
    with tempfile.TemporaryDirectory(dir=live.WORK, prefix="mcp-live-") as tmp:
        d = Path(tmp)
        home = live.prepare(d, args.app)
        source = args.plugins / PLUGIN
        manifest = json.loads((source / "manifest.json").read_bytes())
        assert manifest == json.loads(
            (live.ROOT / "Plugins" / PLUGIN / "manifest.json").read_bytes()
        )
        assert not source.is_symlink() and manifest["entry"] == "Screenshot.bundle"
        target = home / "Library/Application Support/OneBoard/Plugins" / PLUGIN
        target.mkdir()
        for entry in ("manifest.json", manifest["entry"]):
            assert not (source / entry).is_symlink()
            live.ditto(source / entry, target / entry)
        app = home / host.name
        live.ditto(host, app)
        team = live.check_signature(home / "OneBoard.app", "com.oneboard.mac")
        assert team == live.check_signature(target / manifest["entry"], PLUGIN)
        assert team == live.check_signature(app, "dev.fixture.RecordCheck")
        print("Signed screenshot plugin", manifest["version"], flush=True)
        shutil.copyfile(host.parent / "keys", d / "keys")
        (d / "keys").chmod(0o700)
        policy = profile(home)
        env = {
            "HOME": str(home),
            "CFFIXED_USER_HOME": str(home),
            "TMPDIR": str(home / "tmp") + "/",
            "PATH": "/usr/bin:/bin",
        }
        live.assert_isolated(home, policy, env)
        with (d / "probe.log").open("wb") as output, (d / "probe.log").open("r") as log:
            proc = sp.Popen(
                ["sandbox-exec", "-p", policy, app / "Contents/MacOS/RecordCheck"],
                stdin=sp.PIPE,
                stdout=output,
                stderr=sp.DEVNULL,
                cwd=home,
                env=env,
            )
            try:
                (d / "host-pid").write_text(str(proc.pid))
                count, duration, size = exercise(d, home, scene, proc, log)
            finally:
                if proc.poll() is None:
                    proc.stdin.close()
                    try:
                        proc.wait(timeout=5)
                    except sp.TimeoutExpired:
                        proc.terminate()
                        proc.wait(timeout=5)
        print(
            f"PASS {scene} {size[0]}x{size[1]} silent H264 {count} frames {duration} s",
            flush=True,
        )


def main():
    if not __debug__:
        raise RuntimeError("Run with assertions enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--live", action="store_true", required=True)
    parser.add_argument("--app", type=Path, default=Path("/Applications/OneBoard.app"))
    parser.add_argument("--plugins", type=Path, default=live.PLUGINS)
    parser.add_argument("--scenes", choices=SCENES, nargs="+", default=SCENES)
    args = parser.parse_args()
    os.umask(0o077)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    assert shutil.which("ffprobe") and shutil.which("ffmpeg")
    live.WORK.mkdir(exist_ok=True)
    assert live.WORK.resolve() == live.WORK
    before = live.fingerprints()
    with tempfile.TemporaryDirectory(prefix="record-test-", dir=live.WORK) as tmp:
        host = build(Path(tmp))
        for scene in args.scenes:
            run(args, host, scene)
    assert live.fingerprints() == before, (
        "Concurrent configuration change, left untouched"
    )


if __name__ == "__main__":
    main()

"""Run with the built FileProcessing.bundle path. All inputs live in a temporary fixture."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

worker = Path(sys.argv[1]).resolve() / "Contents/MacOS/oneboard-files"

def run(action, paths, fail=False, **kwargs):
    job = Path(tempfile.mkdtemp(dir=root))
    payload = dict(action=action, paths=list(map(str, paths)), **kwargs)
    result = subprocess.run([worker], cwd=job, input=json.dumps(payload).encode(),
                            stdout=subprocess.PIPE, timeout=60, check=True)
    reply = json.loads(result.stdout)
    assert ("error" in reply) == fail, (action, paths, reply)
    if not fail:
        if action in ("list", "rename"):
            return reply["items"]
        return [job / name for name in reply["items"]]

with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    folder = root / "资料 @A"
    folder.mkdir()
    (folder / "空目录").mkdir()
    names = ["报价 1.txt", "报价 2.txt"]
    for name in names:
        (folder / name).write_text(name)
    for fmt in ("zip", "7z", "tar", "tar.xz", "tar.gz", "tar.bz2", "tar.zst"):
        package, = run("pack", [folder], format=fmt)
        entries = run("list", [package])
        assert f"{folder.name}/{names[1]}" in entries, entries
        target, = run("extract", [package])
        assert (target / names[0]).read_text() == names[0]
        assert (target / "空目录").is_dir()
        part, = run("extract", [package], member=f"{folder.name}/{names[1]}")
        assert (part / names[1]).read_text() == names[1]
        assert not (part / names[0]).exists()
        print(fmt, "ok")
    relative = root / "relative.tar.gz"
    subprocess.run(["/usr/bin/tar", "-czf", relative, "-C", folder, "."], check=True)
    target, = run("extract", [relative])
    assert (target / names[0]).read_text() == names[0]
    (folder / "data.bin").write_bytes(os.urandom(1200000))
    for fmt in ("zip", "7z"):
        password = "local-fixture"
        split = run("pack", [folder], format=fmt, volume=1, password=password)
        assert len(split) == 2 and split[0].name.endswith(".001")
        run("extract", split[:1], fail=True, password="wrong")
        target, = run("extract", split[:1], password=password)
        assert (target / "data.bin").read_bytes() == (folder / "data.bin").read_bytes()
        print(fmt, "AES + volumes ok")
    unsafe = root / "unsafe.zip"
    with zipfile.ZipFile(unsafe, "w") as z:
        z.writestr("../escape", "fixture")
    run("extract", [unsafe], fail=True)
    assert not (root / "escape").exists()
    assert run("rename", [folder / n for n in names], find=r"\d+", regex=True, pattern="{name}{n}", start=7) == [
        "报价 007.txt", "报价 008.txt"]
    run("rename", [folder / n for n in names], pattern="same", fail=True)
    print("validation and rename ok")

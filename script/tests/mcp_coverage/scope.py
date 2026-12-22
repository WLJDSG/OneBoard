"""Private run directory and recovery of its own interrupted fixture caches."""

import fcntl
import json
import os
import re
import shutil
import stat
import tempfile
from contextlib import contextmanager
from pathlib import Path

RUN = re.compile(r"ob-run-[a-z0-9_]{8}")
CASE = re.compile(r"ob-case-[a-z0-9_]{8}")
CACHE = re.compile(r"dev\.fixture\.Coverage[A-Za-z0-9]{1,32}\.[0-9a-f]{32}")
MARKER = ".oneboard-mcp-test-v1"
ACTIVE = {}


def _identity(root):
    info = root.lstat()
    if (
        not RUN.fullmatch(root.name)
        or not stat.S_ISDIR(info.st_mode)
        or info.st_uid != os.getuid()
        or stat.S_IMODE(info.st_mode) != 0o700
    ):
        return None
    return json.dumps([root.name, info.st_dev, info.st_ino]).encode()


def _private_file(path):
    info = path.lstat()
    return (
        stat.S_ISREG(info.st_mode)
        and info.st_nlink == 1
        and info.st_uid == os.getuid()
        and info.st_size <= 192
        and stat.S_IMODE(info.st_mode) == 0o600
    )


def _detach(cache, target):
    if cache.is_symlink() and os.readlink(cache) == str(target):
        cache.unlink()


@contextmanager
def cache_redirect(home, cache_root, bundle_id):
    """Only create a fresh fixture symlink. Never replace a pre-existing cache."""
    if not CACHE.fullmatch(bundle_id):
        yield
        return
    assert home.parent in ACTIVE and CASE.fullmatch(home.name)
    journal = home.parent / (".cache-" + home.name)
    with journal.open("xb") as out:
        os.fchmod(out.fileno(), 0o600)
        out.write(bundle_id.encode())
    cache = cache_root / bundle_id
    target = home / "Library/Caches"
    try:
        cache.symlink_to(target, target_is_directory=True)
        try:
            yield
        finally:
            _detach(cache, target)
    finally:
        journal.unlink(missing_ok=True)


def recover(work, cache_root):
    """Only reclaim marked directories of the same uid and inode, never follow a user's path."""
    if work.is_symlink() or not shutil.rmtree.avoids_symlink_attacks:
        raise RuntimeError("Unsafe test workspace")
    recovered = 0
    for root in work.glob("ob-run-*"):
        marker = root / MARKER
        if root in ACTIVE:
            continue
        try:
            wanted = _identity(root)
            if wanted is None or not _private_file(marker):
                continue
            fd = os.open(marker, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                if (
                    os.read(fd, 193) != wanted
                    or _identity(root) != wanted
                    or not os.path.samestat(os.fstat(fd), marker.lstat())
                ):
                    continue
                for journal in root.glob(".cache-ob-case-*"):
                    case = journal.name.removeprefix(".cache-")
                    if not CASE.fullmatch(case) or not _private_file(journal):
                        continue
                    entry = journal.read_bytes().decode("ascii", errors="replace")
                    if CACHE.fullmatch(entry):
                        _detach(cache_root / entry, root / case / "Library/Caches")
                shutil.rmtree(root)
                recovered += 1
            finally:
                os.close(fd)
        except (FileNotFoundError, BlockingIOError):
            continue
    return recovered


@contextmanager
def directory(work, cache_root):
    work.mkdir(exist_ok=True)
    recover(work, cache_root)
    with tempfile.TemporaryDirectory(prefix="ob-run-", dir=work) as name:
        run = Path(name).resolve()
        assert run.parent == work.resolve()
        identity = _identity(run)
        assert identity
        marker = run / MARKER
        with marker.open("xb") as out:
            os.fchmod(out.fileno(), 0o600)
            fcntl.flock(out, fcntl.LOCK_EX)
            out.write(identity)
            out.flush()
            # Give the fixture a separate, read-only shared lock. It protects a running
            # child if its parent is interrupted before that child has seen stdin EOF.
            fcntl.flock(out, fcntl.LOCK_SH)
            with marker.open("rb") as lease:
                fcntl.flock(lease, fcntl.LOCK_SH)
                ACTIVE[run] = lease.fileno()
                try:
                    yield run
                finally:
                    ACTIVE.pop(run)
                    marker.unlink(missing_ok=True)

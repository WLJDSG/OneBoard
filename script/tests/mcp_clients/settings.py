"""Drive the production configuration UI with receipts and files in the disposable home."""

import time

from desktop import ep, assert_config, ax, config, remove, wait
from fixtures import home, locations


def change(action, name):
    ax("press=access." + action + "." + name, "wait=0.35")


for name, path in locations.items():
    target = home / path
    initial = (home / (name + ".before")).read_bytes()
    config(name)
    wait("暂无连接")
    assert (ep / "stdio").is_socket()
    installed = target.read_bytes()
    change("diagnose", name)
    wait("已配置，未连接")
    change("diagnose", name)
    # Simulate a user editing the managed command. None of the destructive operations may appear.
    modified = installed.replace(b"OneBoardMCP", b"CustomMCP")
    assert modified != installed
    target.write_bytes(modified)
    ax("press=access.scan")
    wait("同名配置受保护")
    view = ax("dump=access.")
    for action in ("remove", "configure", "undo"):
        assert f"access.{action}.{name}" not in view
    assert target.read_bytes() == modified
    # Simulate losing just the managed entry. Repair and undo should be exact inverses.
    target.write_bytes(initial)
    ax("press=access.scan")
    wait("配置缺失")
    change("configure", name)
    wait("access.remove." + name)
    assert target.read_bytes() == installed
    change("undo", name)
    wait("配置缺失")
    assert_config(name, False)
    change("configure", name)
    wait("access.remove." + name)
    remove(name)
    change("undo", name)
    wait("access.remove." + name)
    assert target.read_bytes() == installed
    remove(name)
    time.sleep(0.6)
    assert not (ep / "stdio").exists()
    print(name, "diagnostics, conflict, repair, undo, auto-listen and auto-stop passed", flush=True)

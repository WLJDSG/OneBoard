import select
import sqlite3
import subprocess as sp
import time

from desktop import app, ax, home


def see(s):
    for _ in range(22):
        if s in ax("dump=" + s):
            return
        time.sleep(0.18)
    raise ValueError("missing " + s)


def check(q):
    with sqlite3.connect(
        "file:"
        + str(home / "Library/Application Support/OneBoard/oneboard.db")
        + "?mode=ro",
        uri=True,
    ) as db:
        return db.execute(q).fetchall()


def count():
    return check("SELECT count(*) FROM todos")[0][0]


def verify(executable, title, foreign=None):
    baseline = count()
    proc = sp.Popen(
        [home / executable, app], stdin=sp.PIPE, stdout=sp.PIPE, stderr=sp.PIPE, text=True
    )
    try:
        while True:
            assert select.select([proc.stdout], [], [], 14)[0], "client timeout"
            step = proc.stdout.readline().strip()
            print(step.split(" ")[0] or "EOF", flush=True)
            if not step or step == "passed":
                break
            if step == "manage":
                see("身份已验证")
                ax("press=access.manage")
                if foreign:
                    see("此客户端还没有创建待办")
                ax(
                    "press=access.tool.todo.get",
                    "press=access.tool.todo.set_completed",
                    "press=access.grant",
                )
            elif step == "deny-create":
                see("access.allowOnce")
                see("access.allowSession")
                assert count() == baseline
                ax("press=access.refuse")
            elif step == "cancel-create":
                see("access.allowOnce")
                assert count() == baseline
            elif step in ("preview-create", "allow-create"):
                see("access.allowOnce")
                assert count() == baseline
                see(title)
                assert "m3-changed-not-approved" not in ax(
                    "dump=m3-changed-not-approved"
                )
                if step == "allow-create":
                    ax("press=access.allowOnce")
            elif step in ("deny-changed", "expire-changed"):
                see("access.allowOnce")
                see("m3-changed-not-approved")
                if step == "expire-changed":
                    start = time.monotonic()
                    # Leave the production countdown untouched. All I/O is against the test instance.
                    time.sleep(55)
                    while "access.allowOnce" in ax("dump=access.allowOnce"):
                        assert time.monotonic() - start < 67
                        time.sleep(0.3)
                    elapsed = time.monotonic() - start
                    assert 56 <= elapsed <= 68
                    print(
                        "Write preview expired in",
                        round(elapsed, 1),
                        "seconds",
                        flush=True,
                    )
                else:
                    ax("press=access.refuse")
                assert count() == baseline + 1
                assert check(
                    "SELECT count(*) FROM todos WHERE text='m3-changed-not-approved'"
                ) == [(0,)]
            elif step == "select-item":
                assert count() == baseline + 1
                ax(
                    "press=access.manage",
                    "press=access.tool.todo.create",
                    "press=access.tool.todo.get",
                    "press=access.tool.todo.set_completed",
                )
                see("所有由该客户端创建的待办（需确认）")
                ax("pick=" + title)
                see(title)
                ax("press=access.grant")
            elif step == "allow-read":
                see("access.allowOnce")
                see("access.allowSession")
                ax("press=access.allowSession")
            elif step == "allow-change":
                see("access.allowOnce")
                assert "access.allowSession" not in ax("dump=access.allowSession")
                ax("press=access.allowOnce")
            elif step == "revoke-while-pending":
                see("access.allowOnce")
                ax("press=access.revoke")
            else:
                raise ValueError("client stage")
            proc.stdin.write("go\n")
            if step == "select-item" and foreign:
                proc.stdin.write(foreign + "\n")
            proc.stdin.flush()
        assert proc.wait(timeout=5) == 0
        assert step == "passed" and count() == baseline + 1
        assert check(
            "SELECT t.isCompleted,a.revision FROM todos t JOIN todo_automation_records a ON a.todoID=t.id ORDER BY t.id DESC LIMIT 1"
        ) == [(1, 2)]
        print(
            "verified signed identity, scope, one write, completion and pending revocation",
            flush=True,
        )
    finally:
        if proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=3)
        if proc.returncode:
            print("signed client failed", proc.stderr.read().strip(), flush=True)


verify("mcp-signed", "m3-temporary-authorization-item")
see("暂无连接")
[(item,)] = check("SELECT publicID FROM todo_automation_records")
verify("mcp-signed-peer", "m3-peer-authorization-item", item)
assert check(
    "SELECT count(*),count(DISTINCT subject),count(DISTINCT domain) FROM todo_automation_records"
    " WHERE revision=2"
) == [(2, 2, 1)]
print(
    "Same reported name, distinct signed identities, foreign list/read/write denied",
    flush=True,
)

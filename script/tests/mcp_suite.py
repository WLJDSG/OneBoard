"""Run the MCP contract, isolated, integration and opt-in live suites serially on macOS."""

import argparse
import hashlib
import json
import os
import re
import signal
import subprocess as sp
import sys
import tempfile
import time
from collections import Counter
from pathlib import Path

from mcp_coverage import evidence
from test_mcp_coverage import PLAN, f, metadata

GROUPS = {
    "contract": ("inventory", "catalog", "evidence", "runner", "rust"),
    "isolated": ("stdio", "js", "guardian"),
    "integration": ("modules", "providers", "delivery", "artifacts"),
    "live": ("desktop", "access"),
}
CLIENTS = ("codex", "workbuddy", "antigravity", "deepseek")
M3 = ("sdk", "signed", "settings", *CLIENTS, "lifetime")
OUTCOMES = ("pass", "fail", "blocked", "skipped")
SCRIPTS = {
    "catalog": "test_action_catalog.py",
    "evidence": "test_mcp_evidence.py",
    "runner": "test_mcp_suite.py",
    "stdio": "test_mcp_isolated.py",
    "js": "test_mcp_sdk.py",
    "guardian": "test_capture_guardian.py",
    "modules": "test_mcp_coverage.py",
    "providers": "test_mcp_plugins.py",
    "delivery": "test_plugin_release.py",
    "desktop": "test_mcp_interaction.py",
    "access": "test_mcp_local_access.py",
}


def command(case, options):
    if case == "inventory":
        return [sys.executable, "-Bu", evidence.INVENTORY]
    if case == "rust":
        return [
            "cargo",
            "test",
            "--locked",
            "--offline",
            "--manifest-path",
            f.ROOT / "CoreRust/Cargo.toml",
            "-j",
            "4",
            "-p",
            "oneboard-contracts",
            "-p",
            "oneboard-ffi",
        ]
    args = [sys.executable, "-Bu", f.TESTS / SCRIPTS[case]]
    if case == "providers":
        if not options.previous_plugins or not options.previous_plugins.is_dir():
            raise FileNotFoundError("previous_plugins")
        args.extend(
            [
                "--plugins",
                options.plugins,
                "--previous-plugins",
                options.previous_plugins,
                "--application",
                options.app,
            ]
        )
    elif case == "delivery":
        args.append(options.plugins)
    elif case == "desktop":
        args.extend(["--app", options.app, "--plugins", options.plugins, "--live"])
    elif case == "access":
        if not options.previous_app or not options.previous_app.is_dir():
            raise FileNotFoundError("previous_app")
        args.extend(
            [
                "--app",
                options.app,
                "--previous-app",
                options.previous_app,
                "--cases",
                *M3,
            ]
        )
    return args


def checked_modules(report, meta):
    path = report.absolute()
    if (
        path.parent != f.WORK
        or path.is_symlink()
        or not re.fullmatch(r"mcp-ob-run-[\w-]+\.json", path.name)
    ):
        raise ValueError("Unexpected local report")
    data = json.loads(path.read_text(), object_pairs_hook=evidence.unique)
    verified = evidence.check_report(data, PLAN, meta)
    return {
        "report": path.name,
        "sha256": evidence.digest(path),
        "assertions": verified["assertions"],
        "scenarios": verified["scenarios"],
        "modules": len(verified["modules"]),
    }


def runner_digest():
    """Include the desktop and client drivers in the suite's evidence, separately from M4."""
    inputs = {
        Path(__file__).resolve(),
        f.TESTS / "mcp_artifacts.py",
        *(f.TESTS / name for name in SCRIPTS.values()),
        *(f.TESTS / "mcp_clients").glob("*.py"),
        *(f.TESTS / "mcp_clients").glob("*.swift"),
        *f.TESTS.glob("mcp_*.swift"),
        *f.TESTS.glob("mcp_*.rs"),
    }
    digest = hashlib.sha256()
    for path in sorted(inputs):
        digest.update(str(path.relative_to(f.ROOT)).encode())
        digest.update(bytes.fromhex(evidence.digest(path)))
    return digest.hexdigest()


def failed_step(case, text):
    """Do not save client logs, paths, short codes or AX labels on a failure."""
    if case == "desktop":
        from test_mcp_interaction import GROUPS as desktop

        for name in desktop:
            if "Desktop check failed in " + name in text:
                return name
        if "Concurrent configuration change" in text:
            return "configuration_changed"
        if all(f"PASS {name} complete" in text for name in desktop):
            return "images_or_cleanup"
    if case == "access":
        steps = re.findall(r"^BEGIN ([\w-]+)$", text, re.M)
        for name in M3:
            if f"FAILED {name} " in text:
                return name
        if steps and steps[-1] in M3:
            return steps[-1] if "PASS " + steps[-1] not in text else "audit_or_rollback"
    return case


def details(case, text, meta):
    """Only known counters, public versions and fixed markers can enter the report."""

    def requires(*markers):
        if not all(marker in text for marker in markers):
            raise ValueError("Incomplete evidence")

    if case == "inventory":
        requires("M0 OK", "zero default exports")
        return {"classified": meta["inventory"]["classified"]}
    if case in {"catalog", "evidence", "runner"}:
        match = re.search(r"Ran ([1-9]\d*) tests? in ", text)
        if not match or not re.search(r"^OK$", text, re.M):
            raise ValueError("Missing unittest result")
        return {"tests": int(match[1])}
    if case == "rust":
        counts = re.findall(
            r"test result: ok\. ([1-9]\d*) passed; 0 failed; 0 ignored;", text
        )
        if len(counts) < 2:
            raise ValueError("Missing Rust test suite")
        return {"tests": sum(map(int, counts))}
    if case == "modules":
        reports = re.findall(
            r"^Report (\.build-work/mcp-ob-run-[\w-]+\.json)$", text, re.M
        )
        if len(reports) != 1:
            raise ValueError("Missing coverage result")
        return checked_modules(f.ROOT / reports[0], meta)
    if case == "providers":
        requires(
            "Verified packaged automation library, build " + meta["build"],
            "Signed calls OK",
            "T08 previous signed packages",
            "T07 committed write survived EOF",
            "T09 real timeout",
            "T04/T09 replay at 1,000 receipts",
            "T09 32 connection cycles",
        )
        match = re.search(r"RSS KiB before/full/idle (\d+)/(\d+)/(\d+)", text)
        if not match:
            raise ValueError("Missing queue observations")
        return {"rssKiB": list(map(int, match.groups()))}
    if case == "delivery":
        count = len(meta["inventory"]["plugins"])
        requires(
            f"Offline release passed for {count} plugins, two groups, one update and five failure paths"
        )
        return {"plugins": count, "groups": 2, "negativeCases": 5}
    if case == "desktop":
        from test_mcp_interaction import GROUPS as desktop

        requires(
            "T11 finished, no active listener or profile changes",
            "PASS 17 independent images",
            *(f"PASS {name} complete" for name in desktop),
        )
        return {"groups": desktop}
    if case == "access":
        requires(
            "M3 local access suite passed",
            "T12 disabled after restart",
            "T12 verified two isolated subjects, records and revisions",
            "T12 signed creation restored after restart, peer limited to basic access",
            "Unsigned peer, manual access, group revocation and explicit restore passed",
            "Developer arguments and private fixture tools refused 2",
        )
        passed = re.findall(r"^PASS ([\w-]+)$", text, re.M)
        if tuple(passed) != M3:
            raise ValueError("Missing live cases")
        calls = re.findall(r"^Verified format calls ([\w-]+) (\d+)$", text, re.M)
        if calls != [(name, "2") for name in ("sdk", *CLIENTS)]:
            raise ValueError("Missing per-client calls")
        if "Concurrent change in real configuration" in text:
            raise ValueError("Concurrent configuration change requires recheck")
        versions = dict(re.findall(r"^(\w+) version ([\w.+-]{1,48})$", text, re.M))
        history = re.search(r"^T12 rollback and upgrade (\d+) (\d+) (\d+)$", text, re.M)
        if (
            set(versions) != set(CLIENTS)
            or not history
            or history[1] != history[3]
            or history[1] != meta["build"]
            or int(history[2]) >= int(history[1])
        ):
            raise ValueError("Missing client or rollback evidence")
        return {
            "cases": passed,
            "clients": versions,
            "builds": list(history.groups()),
            "formatCalls": {key: int(count) for key, count in calls},
            "concurrentChange": False,
        }
    markers = {
        "stdio": ("MCP fixture passed: 5 tools",),
        "js": ("SDK fixture passed:",),
        "guardian": (
            "PASS host EOF",
            "PASS concurrent external",
            "PASS abandoned",
            "PASS engine exit",
        ),
    }
    requires(*markers[case])
    return {"checks": len(markers[case])}


def run(case, args, meta):
    if case == "artifacts":
        from mcp_artifacts import release_images

        return release_images(args.app.absolute(), args.plugins.absolute(), meta)
    if case == "modules" and args.coverage_report:
        return checked_modules(args.coverage_report, meta)
    if case in {"modules", "providers", "access"} and os.environ.get(
        "ONEBOARD_CODESIGN_IDENTITY", "-"
    ) in ("", "-"):
        raise FileNotFoundError("development_signature")
    cmd = ["nice", "-n", "10", *command(case, args)]
    with tempfile.TemporaryFile(dir=f.WORK) as output:
        proc = sp.Popen(
            cmd,
            cwd=f.ROOT,
            stdout=output,
            stderr=sp.STDOUT,
            start_new_session=True,
            env={**os.environ, "PYTHONDONTWRITEBYTECODE": "1"},
        )
        try:
            status = proc.wait(
                timeout=1800 if case in {"modules", "access", "providers"} else 1000
            )
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=25)
                except sp.TimeoutExpired:
                    os.killpg(proc.pid, signal.SIGKILL)
                    proc.wait(timeout=10)
        if output.tell() > 16 * 1024 * 1024:
            raise ValueError("Log budget exceeded")
        output.seek(0)
        text = output.read().decode(errors="replace")
        if status:
            raise sp.CalledProcessError(status, failed_step(case, text))
        return details(case, text, meta)


def summary(selected, rows):
    if (
        not selected
        or set(selected) - set(GROUPS)
        or len(set(selected)) != len(selected)
    ):
        raise ValueError("Invalid group selection")
    requested = {n for group in selected for n in GROUPS[group]}
    if not set(rows) <= requested:
        raise ValueError("Unrequested case")
    states = {}
    for cases in GROUPS.values():
        for case in cases:
            if case not in rows:
                states[case] = "blocked" if case in requested else "skipped"
                continue
            row = rows[case]
            if row.get("status") not in {"pass", "fail", "blocked"}:
                raise ValueError("Unknown outcome")
            if row["status"] == "pass" and (
                not row.get("evidence") or row.get("error")
            ):
                raise ValueError("Missing evidence")
            states[case] = row["status"]
    counts = Counter(states.values())
    result = next(
        (key for key in ("fail", "blocked") if counts[key]),
        "partial" if counts["skipped"] else "pass",
    )
    return {
        "result": result,
        "counts": {key: counts[key] for key in OUTCOMES},
        "cases": states,
    }


def save(path, record):
    record["summary"] = summary(record["selected"], record["cases"])
    with tempfile.NamedTemporaryFile("w", dir=f.WORK, delete=False) as tmp:
        json.dump(record, tmp, indent=2, sort_keys=True, ensure_ascii=False)
        tmp.write("\n")
    os.replace(tmp.name, path)


def main():
    if not __debug__:
        raise RuntimeError("Assertions must be enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--groups", nargs="+", choices=list(GROUPS), default=["contract", "isolated"]
    )
    parser.add_argument(
        "--coverage-report",
        type=Path,
        help="Recheck this full, local M4 run instead of repeating it",
    )
    parser.add_argument("--app", type=Path, default=Path("/Applications/OneBoard.app"))
    parser.add_argument(
        "--plugins",
        type=Path,
        default=Path.home() / "Library/Application Support/OneBoard/Plugins",
    )
    parser.add_argument(
        "--previous-app", type=Path, help="For live rollback in a disposable home"
    )
    parser.add_argument(
        "--previous-plugins",
        type=Path,
        help="Signed pre-MCP Todo and TextTools directory",
    )
    args = parser.parse_args()
    if len(set(args.groups)) != len(args.groups) or (
        args.coverage_report and "integration" not in args.groups
    ):
        parser.error(
            "Choose distinct groups and only supply module evidence for integration"
        )
    os.umask(0o077)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    f.WORK.mkdir(exist_ok=True)
    if f.WORK.resolve() != f.WORK:
        raise ValueError("Unexpected output directory")
    meta = metadata()
    record = {**meta, "drivers": runner_digest(), "selected": args.groups, "cases": {}}
    with tempfile.NamedTemporaryFile(
        dir=f.WORK, prefix="mcp-suite-", suffix=".json", delete=False
    ) as out:
        path = Path(out.name)
    print("Suite", path.relative_to(f.ROOT), flush=True)
    save(path, record)
    for group, names in GROUPS.items():
        if group not in args.groups:
            continue
        for name in names:
            print("BEGIN", group, name, flush=True)
            start = time.monotonic()
            row = {"status": "blocked"}
            try:
                row.update(status="pass", evidence=run(name, args, meta))
            except FileNotFoundError as exc:
                row["error"] = (
                    str(exc)
                    if str(exc)
                    in {"development_signature", "previous_plugins", "previous_app"}
                    else "missing_input"
                )
            except sp.CalledProcessError as exc:
                row.update(
                    status="fail",
                    error="nonzero_exit",
                    code=exc.returncode,
                    step=exc.cmd,
                )
            except Exception as exc:
                row.update(status="fail", error=type(exc).__name__)
            finally:
                row["seconds"] = round(time.monotonic() - start, 3)
                record["cases"][name] = row
                if row["status"] == "pass" and (
                    meta != metadata() or record["drivers"] != runner_digest()
                ):
                    row.update(status="fail", error="inputs_changed")
                save(path, record)
                print(
                    row["status"].upper(),
                    name,
                    row["seconds"],
                    row.get("error", ""),
                    row.get("step", ""),
                    flush=True,
                )
    print("MCP suite", record["summary"]["result"], record["summary"]["counts"])
    if record["summary"]["result"] not in {"pass", "partial"}:
        raise SystemExit(1)


if __name__ == "__main__":
    main()

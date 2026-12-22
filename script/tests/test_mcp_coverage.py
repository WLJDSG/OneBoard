"""Isolated developer MCP regressions. Run serially with project dependencies cached, without python -O."""

import argparse
import hashlib
import json
import os
import shutil
import signal
import subprocess as sp
import sys
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path

from mcp_coverage import evidence, plugins, scope, sdk
from mcp_coverage import fixtures as f
from test_mcp_isolated import CATALOG, Client

DYNAMIC = {
    "host/FinderServices.swift manifest.id action": "finder",
    'host/HostCapabilityRouter.swift "com.oneboard.plugin.ai-hub" mapped': "active_ai-hub",
    'host/HostCapabilityRouter.swift "com.oneboard.plugin.launcher" mapped': "active_launcher",
    'host/HostCapabilityRouter.swift "com.oneboard.plugin.screenshot" mapped': "active_screenshot",
    "host/MenuBarManager+Menus.swift $0 $1": "calendar_fallback",
    "host/MenuPanelLayout.swift info.plugin action": "panel_owner",
    "host/OneBoardPluginsBootstrap.swift pluginID action": "bridge",
    "host/QuickLaunchBindings.swift plugin action": "shortcut",
    "host/SystemCapabilityViewModel.swift OneBoardPluginID.appUninstaller action": "uninstaller_async",
    "host/SystemCapabilityViewModel.swift OneBoardPluginID.gateway asyncAction": "gateway_async",
    "host/SystemCapabilityViewModel.swift OneBoardPluginID.gateway fallbackSyncAction": "gateway_legacy",
    "launcher/LauncherPluginSupport.swift OneBoardPluginID.localIntelligence action": "launcher_search",
    "launcher/LauncherPluginSupport.swift pluginID action": "launcher_forward",
}

BUILDERS = {
    "sdk_native": (sdk.sdk_host, sdk.sdk_files),
    "sdk_trust": (sdk.sdk_host, sdk.sdk_files),
    "lifecycle": (sdk.sdk_host, sdk.sdk_files),
    "sdk_package": (sdk.sdk_host, sdk.sdk_files),
    "sdk_rollback": (sdk.sdk_host, sdk.sdk_files),
    "knowledge": (plugins.intelligence, None),
    "memory": (plugins.intelligence, None),
    "facts": (plugins.intelligence, None),
    "archive": (plugins.intelligence, None),
    "leases": (plugins.intelligence, None),
    "models": (plugins.ai, None),
    "accounts": (plugins.ai, None),
    "remote": (plugins.remote, None),
    "capture": (plugins.capture, None),
    "lease": (plugins.capture, None),
    "finder": (plugins.finder, None),
    "staging": (plugins.staging, None),
    "island": (plugins.staging, None),
    "transfer": (plugins.staging, None),
    "files": (plugins.processing, plugins.media),
    "archives": (plugins.processing, plugins.archives),
    "screenshot": (plugins.screenshot, None),
    "recording": (plugins.screenshot, None),
    "recording_full": (plugins.screenshot, None),
    "recording_meta": (plugins.screenshot, None),
    "workflow": (plugins.workflow, None),
    "calendar": (plugins.schedule, plugins.holidays),
    "schedule": (plugins.schedule, None),
    "todo": (plugins.schedule, None),
    "clipboard": (plugins.clipboard, None),
    "launcher": (plugins.launcher, None),
    "uninstaller": (plugins.systems, None),
    "gateway": (plugins.systems, None),
    "theme": (f.host, None),
    "mouse": (plugins.devices, None),
    "status": (plugins.devices, None),
    "text": (plugins.text_tools, plugins.text_core),
    "text_fallback": (plugins.text_tools, None),
    "access": (f.host, f.core),
    "services": (f.host, None),
    "updates": (f.host, None),
    "storage": (f.host, None),
    "sync": (f.host, None),
    "surfaces": (f.host, f.surfaces),
    "widgets": (f.host, None),
    "routes": (f.host, f.routes),
}

PLAN = evidence.read_plan(CATALOG, BUILDERS)
CASES = {name: (*inputs, PLAN["checks"][name]) for name, inputs in BUILDERS.items()}


class CaseClient(Client):
    def __init__(self, home, binary, name, log):
        self.buffer = b""
        self.serial = 0
        self.case_timeout = 90 if name == "workflow" else 35
        self.home = home
        read_fd, grant = os.pipe()
        try:
            self.process = sp.Popen(
                [
                    "sandbox-exec",
                    "-p",
                    f.policy(home, binary, name),
                    binary,
                    str(read_fd),
                ],
                cwd=home,
                env=f.environment(home, name),
                pass_fds=(read_fd, scope.ACTIVE[home.parent]),
                stdin=sp.PIPE,
                stdout=sp.PIPE,
                stderr=log,
                bufsize=0,
                start_new_session=True,
            )
            os.write(grant, (home.name + "\n" + name).encode())
        finally:
            os.close(read_fd)
            os.close(grant)

    def receive(self, timeout=None):
        return super().receive(self.case_timeout if timeout is None else timeout)

    def __exit__(self, error, *_):
        p = self.process
        p.stdin.close()
        try:
            p.wait(timeout=5)
            if error is None:
                assert p.returncode == 0 and not self.buffer and not p.stdout.read(1)
        finally:
            if p.poll() is None:
                os.killpg(p.pid, signal.SIGKILL)
                p.wait()
            p.stdout.close()

    def run_case(self, name, required):
        self.start()
        tool = "fixture_" + name
        entries = self.rpc("tools/list")["tools"]
        assert [v["name"] for v in entries] == [tool]
        assert entries[0]["inputSchema"] == {
            "type": "object",
            "properties": {},
            "additionalProperties": False,
        }
        for unknown in [
            "oneboard_plugin_list",
            "fixture_reset",
            "fixture_" + name + "_other",
        ]:
            self.rpc("tools/call", {"name": unknown}, error=-32602)
        for arg in ["source", "identity", "path", "mode", "cleanup", "grant", "fault"]:
            result = self.rpc("tools/call", {"name": tool, "arguments": {arg: True}})
            assert (
                result["isError"]
                and json.loads(result["content"][0]["text"])["code"] == "INVALID_INPUT"
            )
        payload = {"name": tool, "arguments": {}}
        result = self.rpc("tools/call", payload)
        if result["isError"]:
            error = json.loads(result["content"][0]["text"])
            raise AssertionError(
                {
                    k: error[k]
                    for k in ("code", "step", "line", "completedChecks")
                    if k in error
                }
            )
        outcome = result["structuredContent"]
        assert (
            json.loads(result["content"][0]["text"]) == outcome
            and outcome["contract"] == 1
        )
        counts = outcome["checks"]
        evidence.verify_counts(counts, required)
        assert self.rpc("tools/list")["tools"] == []
        repeated = self.rpc("tools/call", payload)
        assert (
            repeated["isError"]
            and json.loads(repeated["content"][0]["text"])["code"] == "DENIED"
        )
        if name == "routes":
            assert set(DYNAMIC) == set(CATALOG["dynamic"])
            assert set(DYNAMIC.values()) <= counts.keys()
            assert counts["legacy_roundtrip"] == len(CATALOG["host"]["legacyAliases"])
            assert (
                counts["alias_owner"]
                == counts["alias_denied"]
                == len(CATALOG["aliasProviders"])
            )
        if name == "surfaces":
            for key, entry in [
                ("page_route", "settings"),
                ("destination", "destinations"),
                ("finder_kind", "finder"),
                ("menu_placement", "menu"),
                ("shortcut_owner", "shortcut"),
                ("shortcut_stopped", "shortcut"),
            ]:
                expected = (
                    len(set(CATALOG["host"][entry]) - {"staging"})
                    if entry == "menu"
                    else len(CATALOG["host"][entry])
                )
                assert counts[key] == expected, (entry, counts[key])
            assert (
                counts["link_target"] == counts["link_stopped"] == len(CATALOG["calls"])
            )
            assert counts["alias_identity"] == len(CATALOG["aliasProviders"])
        if name == "widgets":
            assert (
                counts["reload"]
                == counts["snapshot_read"]
                == len(CATALOG["host"]["widgets"])
            )
        if name == "access":
            assert (
                counts["client_protect"]
                == counts["client_remove_restore"]
                == counts["client_repair"]
                == 4
            )
        return counts


@contextmanager
def workspace():
    with scope.directory(f.WORK, f.cache_root()) as run:
        (run / "outside").write_bytes(b"fixture-secret")
        yield run
        assert (run / "outside").read_bytes() == b"fixture-secret"


def startup_denials(home, binary, name):
    """Reject broken launch contracts before initializing even a developer plugin."""
    expected = evidence.STARTUP_DENIALS
    for control, code in expected.items():
        profile, env = f.policy(home, binary, name), f.environment(home, name)
        if control == "regular":
            descriptor = os.open(os.devnull, os.O_RDONLY)
        else:
            root = "ob-case-foreign" if control == "foreign" else home.name
            case = "production" if control == "unknown" else name
            descriptor, writer = os.pipe()
            try:
                os.write(writer, (root + "\n" + case).encode())
            finally:
                os.close(writer)
        try:
            if control == "tmp":
                env["TMPDIR"] = str(home / "Library") + "/"
            if control == "readable_sibling":
                # Only the disposable marker is made visible. No real path is unblocked.
                marker = json.dumps(str(home.parent / "outside"), ensure_ascii=False)
                profile += f"\n(allow file-read-data (literal {marker}))"
            launch = sp.run(
                ["sandbox-exec", "-p", profile, binary, str(descriptor)],
                cwd=home,
                env=env,
                pass_fds=(descriptor, scope.ACTIVE[home.parent]),
                input=b"",
                capture_output=True,
                timeout=12,
            )
            assert launch.returncode == code and not launch.stdout, (
                control,
                launch.returncode,
            )
            assert (home.parent / "outside").read_bytes() == b"fixture-secret"
        finally:
            os.close(descriptor)
    return expected


def run_case(root, binaries, name, stage):
    builder, setup, required = CASES[name]
    if builder not in binaries:
        build = root / builder.__name__
        build.mkdir()
        binaries[builder] = None
        binaries[builder] = builder(build)
    source = binaries[builder]
    if source is None:
        raise RuntimeError("Required fixture target failed to build")
    with tempfile.TemporaryDirectory(dir=root, prefix="ob-case-") as directory:
        home = Path(directory)
        f.prepare(home)
        app = source.parents[2]
        shutil.copytree(app, home / app.name, symlinks=True)
        binary = home / source.relative_to(app.parent)
        stage["step"] = "prepare"
        if setup:
            setup(home)
        stage["step"] = "protocol"
        with f.device_cache(home, binary), tempfile.TemporaryFile(dir=root) as log:
            if name == "sdk_native":
                stage["startup_denials"] = startup_denials(home, binary, name)
            with CaseClient(home, binary, name, log) as client:
                counts = client.run_case(name, required)
            stage["step"] = "cleanup"
            assert log.tell() < 2 * 1024 * 1024
            log.seek(0)
            trace = log.read()
            summary = json.dumps(counts, ensure_ascii=False).encode()
            for marker in (
                b"fixture-secret",
                b"ONEBOARD 4826",
                "译文夹具4826".encode(),
                str(home).encode(),
            ):
                assert marker not in trace and marker not in summary
        assert (root / "outside").read_bytes() == b"fixture-secret"
        return counts


def metadata():
    version = sp.check_output(
        [
            "plutil",
            "-extract",
            "CFBundleVersion",
            "raw",
            f.ROOT / "OneBoard/Resources/Info.plist",
        ],
        text=True,
    ).strip()
    code = [
        Path(__file__).resolve(),
        *f.WIRE,
        *f.SRC.glob("*.py"),
        *f.SRC.glob("*.swift"),
        *f.SRC.glob("*.m"),
        f.TESTS / "swift_test_host.py",
        f.TESTS / "test_mcp_isolated.py",
        evidence.INVENTORY,
        f.ROOT / "script/build_plugin_catalog.py",
        f.SDK / "Testing/PluginTestSupport.swift",
    ]
    digest = hashlib.sha256()
    for source in sorted(set(code)):
        digest.update(str(source.relative_to(f.ROOT)).encode())
        digest.update(bytes.fromhex(evidence.digest(source)))
    return {
        "build": version,
        "contract": 1,
        "protocol": "2025-11-25",
        "inventory": evidence.inventory(CATALOG),
        "catalog": evidence.digest(f.ROOT / "script/action_catalog.json"),
        "sources": evidence.source_digest(f.ROOT),
        "plan": evidence.digest(evidence.PLAN),
        "tests": digest.hexdigest(),
    }


def prepare_products(selected):
    # link_host uses existing SwiftPM objects. Refresh them before observing any behavior.
    builders = {CASES[name][0] for name in selected}
    if builders & {f.host, sdk.sdk_host}:
        f.run(
            f.NICE
            + [
                "swift",
                "build",
                "--disable-automatic-resolution",
                "--disable-sandbox",
                "-j",
                "4",
            ],
            cwd=f.ROOT / "OneBoard",
            timeout=900,
        )
    if {"text", "access"} & set(selected):
        f.run(
            f.NICE
            + [
                "cargo",
                "build",
                "--locked",
                "--offline",
                "-j",
                "4",
                "-p",
                "oneboard-ffi",
            ],
            cwd=f.ROOT / "CoreRust",
            timeout=600,
        )
    if sdk.sdk_host in builders:
        f.run(
            f.NICE
            + [
                "cargo",
                "build",
                "--locked",
                "--offline",
                "--release",
                "-j",
                "4",
                "-p",
                "oneboard-ffi",
            ],
            cwd=f.ROOT / "CoreRust",
            timeout=900,
        )


def main():
    if not __debug__:
        raise RuntimeError("Assertions must be enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--cases", nargs="+", choices=sorted(CASES))
    mode.add_argument(
        "--verify-report",
        type=Path,
        help="Require all modules and exactly the reviewed assertions",
    )
    args = parser.parse_args()
    f.run([sys.executable, f.ROOT / "script/check_action_catalog.py"])
    meta = metadata()
    if args.verify_report:
        saved = json.loads(
            args.verify_report.read_text(), object_pairs_hook=evidence.unique
        )
        result = evidence.check_report(saved, PLAN, meta)
        print(
            "Verified",
            len(result["modules"]),
            "modules,",
            result["assertions"],
            "assertions",
        )
        return
    selected = args.cases or list(CASES)
    assert selected and len(selected) == len(set(selected))
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    prepare_products(selected)
    report = {**meta, "selected": selected, "cases": {}}
    with workspace() as root:
        output = f.WORK / ("mcp-" + root.name + ".json")
        print("Report", output.relative_to(f.ROOT), flush=True)
        binaries = {}
        for name in selected:
            start = time.monotonic()
            stage = report["cases"][name] = {"step": "build"}
            try:
                stage["checks"] = run_case(root, binaries, name, stage)
                stage.update(step="done", result="pass")
                print("PASS", name, sum(stage["checks"].values()), flush=True)
            except Exception as exc:
                failed = (
                    "blocked"
                    if stage["step"] == "build" or isinstance(exc, FileNotFoundError)
                    else "fail"
                )
                stage.update(result=failed, error=type(exc).__name__)
                if (
                    isinstance(exc, AssertionError)
                    and exc.args
                    and isinstance(exc.args[0], dict)
                ):
                    details = exc.args[0]
                    if details.get("step") in PLAN["checks"][name]:
                        stage["check"] = details["step"]
                print(
                    failed.upper(),
                    name,
                    stage["step"],
                    type(exc).__name__,
                    stage.get("check", ""),
                    flush=True,
                )
            finally:
                stage.setdefault("result", "blocked")
                stage["seconds"] = round(time.monotonic() - start, 3)
                report["summary"] = evidence.summary(PLAN, selected, report["cases"])
                with tempfile.NamedTemporaryFile(
                    mode="w", dir=root, delete=False
                ) as file:
                    json.dump(
                        report, file, ensure_ascii=False, indent=2, sort_keys=True
                    )
                    file.write("\n")
                os.replace(file.name, output)
        passed = sum(stage["result"] == "pass" for stage in report["cases"].values())
        print(
            f"Developer MCP {passed}/{len(selected)}",
            report["summary"]["result"],
            flush=True,
        )
        if passed != len(selected):
            raise SystemExit(1)
        if len(selected) == len(CASES):
            evidence.check_report(
                json.loads(output.read_text(), object_pairs_hook=evidence.unique),
                PLAN,
                metadata(),
            )


if __name__ == "__main__":
    main()

"""Negative controls for the MCP report and recovery protocol. No installed app is accessed."""

import copy
import json
import signal
import subprocess as sp
import sys
import tempfile
import unittest
from pathlib import Path

from mcp_coverage import evidence, scope
from test_mcp_coverage import BUILDERS, CATALOG, PLAN


class EvidenceTests(unittest.TestCase):
    def test_sources_invalidate_results_but_caches_do_not(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name in ("OneBoard", "Plugins", "CoreRust"):
                (root / name).mkdir()
            source = root / "Plugins/Example.swift"
            source.write_text("let version = 1")
            before = evidence.source_digest(root)
            (root / "CoreRust/target").mkdir()
            (root / "CoreRust/target/generated.rs").write_text("fn build() {}")
            self.assertEqual(before, evidence.source_digest(root))
            source.write_text("let version = 2")
            self.assertNotEqual(before, evidence.source_digest(root))
            (root / "OneBoard/Link.swift").symlink_to(source)
            with self.assertRaises(ValueError):
                evidence.source_digest(root)

    def test_all_reviewed_counts_required(self):
        for case, expected in PLAN["checks"].items():
            for key, number in expected.items():
                with self.subTest(case=case, key=key):
                    missing = dict(expected)
                    del missing[key]
                    with self.assertRaises(ValueError):
                        evidence.verify_counts(missing, expected)
                    with self.assertRaises(ValueError):
                        evidence.verify_counts({**expected, key: number + 1}, expected)
        for actual in [{}, None, {"k": True}, {"k": 1, "other": 3}, {"k": 0}]:
            with self.assertRaises(ValueError):
                evidence.verify_counts(actual, {"k": 1})

    def test_no_unmapped_untested_or_duplicate_cases(self):
        source = json.loads(evidence.PLAN.read_text())
        for key in source["modules"]:
            changed = copy.deepcopy(source)
            del changed["modules"][key]
            with self.subTest(key=key), self.assertRaises(ValueError):
                evidence.read_plan(CATALOG, BUILDERS, json.dumps(changed))
        changed = copy.deepcopy(source)
        changed["checks"]["lifecycle"] = {}
        with self.assertRaises(ValueError):
            evidence.read_plan(CATALOG, BUILDERS, json.dumps(changed))
        with self.assertRaises(ValueError):
            evidence.read_plan(
                {**CATALOG, "plugins": {**CATALOG["plugins"], "unknown": {}}}, BUILDERS
            )
        with self.assertRaises(ValueError):
            evidence.read_plan(CATALOG, {**BUILDERS, "undefined": None})
        with self.assertRaises(ValueError):
            json.loads('{"k":1,"k":2}', object_pairs_hook=evidence.unique)

    def test_missing_failed_partial_and_obsolete_reports_cannot_pass(self):
        # Synthetic counters are used only for testing the verifier. Never write a report.
        plan = {
            "modules": {"test": ["one", "two"]},
            "checks": {"one": {"input": 1}, "two": {"result": 2}},
        }
        results = {
            k: {"result": "pass", "step": "done", "seconds": 1.0, "checks": v}
            for k, v in plan["checks"].items()
        }
        selected = list(results)
        meta = {"contract": 1}
        source = {
            **meta,
            "cases": results,
            "selected": selected,
            "summary": evidence.summary(plan, selected, results),
        }
        self.assertEqual(evidence.check_report(source, plan, meta)["assertions"], 3)
        for changed in [
            {**source, "contract": 0},
            {**source, "summary": {}},
            {**source, "cases": {}},
            {**source, "selected": []},
            {**source, "selected": ["two", "two"]},
        ]:
            with self.assertRaises(ValueError):
                evidence.check_report(changed, plan, meta)
        partial = {"one": results["one"]}
        self.assertEqual(evidence.summary(plan, ["one"], partial)["result"], "partial")
        self.assertEqual(evidence.summary(plan, selected, partial)["result"], "blocked")
        for state in ["fail", "blocked", "skipped", "unknown"]:
            changed = copy.deepcopy(source)
            changed["cases"]["two"]["result"] = state
            with self.assertRaises(ValueError):
                evidence.check_report(changed, plan, meta)
        sdk = {"modules": {}, "checks": {"sdk_native": {"ok": 1}}}
        with self.assertRaises(ValueError):
            evidence.summary(
                sdk,
                ["sdk_native"],
                {
                    "sdk_native": {
                        "result": "pass",
                        "step": "done",
                        "seconds": 0.1,
                        "checks": {"ok": 1},
                    }
                },
            )


class RecoveryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(
            prefix="fixture-recovery-",
            dir=Path(__file__).resolve().parents[2] / ".build-work",
        )
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name).resolve()
        self.work = root / "work"
        self.cache = root / "cache"
        self.work.mkdir()
        self.cache.mkdir()
        self.sentinel = root / "external"
        self.sentinel.write_bytes(b"preserve")
        self.child_env = dict(
            HOME=str(root),
            CFFIXED_USER_HOME=str(root),
            TMPDIR=str(root) + "/",
            PATH="/usr/bin:/bin",
            PYTHONDONTWRITEBYTECODE="1",
        )

    def test_owned_interrupted_run_only(self):
        child_source = """
from pathlib import Path
import os, sys, time
from mcp_coverage import scope
work, cache, outside = map(Path, sys.argv[1:])
with scope.directory(work, cache) as run:
    home = run / "ob-case-12345678"
    home.mkdir()
    (home / "link").symlink_to(outside)
    with scope.cache_redirect(home, cache, "dev.fixture.CoverageProbe." + "a"*32):
        print("ready", flush=True)
        time.sleep(30)
"""
        # An unrelated, unmarked directory and a root symlink must survive both runs.
        foreign = self.work / "ob-run-88888888"
        foreign.mkdir(mode=0o700)
        (foreign / "data").write_bytes(b"unrelated")
        link = self.work / "ob-run-99999999"
        link.symlink_to(foreign)
        with sp.Popen(
            [sys.executable, "-c", child_source, self.work, self.cache, self.sentinel],
            cwd=Path(__file__).resolve().parent,
            env=self.child_env,
            stdout=sp.PIPE,
        ) as child:
            try:
                self.assertEqual(child.stdout.readline(), b"ready\n")
                self.assertEqual(scope.recover(self.work, self.cache), 0)
                self.assertEqual(len(list(self.cache.iterdir())), 1)
            finally:
                child.kill()
                child.wait(timeout=5)
            self.assertEqual(child.returncode, -signal.SIGKILL)
        self.assertEqual(scope.recover(self.work, self.cache), 1)
        self.assertEqual(scope.recover(self.work, self.cache), 0)
        self.assertEqual(list(self.cache.iterdir()), [])
        self.assertEqual((foreign / "data").read_bytes(), b"unrelated")
        self.assertTrue(link.is_symlink())
        self.assertEqual(self.sentinel.read_bytes(), b"preserve")

    def test_cache_collision_and_replacement(self):
        bundle_id = "dev.fixture.CoverageTest." + "b" * 32
        link = self.cache / bundle_id
        with scope.directory(self.work, self.cache) as run:
            home = run / "ob-case-abcdefgh"
            home.mkdir()
            link.write_bytes(b"existing")
            with (
                self.assertRaises(FileExistsError),
                scope.cache_redirect(home, self.cache, bundle_id),
            ):
                self.fail("existing cache")
            self.assertEqual(link.read_bytes(), b"existing")
            link.unlink()
            with scope.cache_redirect(home, self.cache, bundle_id):
                link.unlink()
                link.symlink_to(self.sentinel)
        self.assertTrue(link.is_symlink())
        self.assertEqual(link.read_bytes(), b"preserve")
        self.assertEqual(list(self.work.iterdir()), [])


if __name__ == "__main__":
    unittest.main()

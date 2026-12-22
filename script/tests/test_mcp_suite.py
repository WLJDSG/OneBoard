"""Check that the serial MCP runner fails closed without launching a desktop client."""

import argparse
import tempfile
import unittest
from pathlib import Path

import mcp_artifacts
import mcp_suite as suite


class SuiteTests(unittest.TestCase):
    def test_release_rejects_test_handles_and_indirect_files(self):
        with tempfile.TemporaryDirectory() as directory:
            binary = Path(directory) / "Example"
            binary.write_bytes(b"client executable")
            self.assertRegex(mcp_artifacts.scan(binary), "^[0-9a-f]{64}$")
            link = Path(directory) / "Link"
            link.symlink_to(binary)
            with self.assertRaises(ValueError):
                mcp_artifacts.scan(link)
            for marker in mcp_artifacts.MARKERS:
                binary.write_bytes(b"binary" + marker + b"data")
                with self.assertRaises(ValueError):
                    mcp_artifacts.scan(binary)

    def test_failure_names_are_fixed_and_private_output_is_discarded(self):
        private = "private-fixture"
        for case, raw, expected in (
            ("desktop", "Desktop check failed in hover", "hover"),
            ("access", "FAILED codex ValueError", "codex"),
            ("access", "BEGIN " + private, "access"),
            ("desktop", "Desktop check failed in " + private, "desktop"),
        ):
            self.assertEqual(suite.failed_step(case, raw + "\n" + private), expected)
        self.assertRegex(suite.runner_digest(), "^[0-9a-f]{64}$")

    def test_missing_and_skipped_are_distinct(self):
        row = {"status": "pass", "evidence": {"tests": 1}}
        selected = ["isolated"]
        rows = {case: row for case in suite.GROUPS["isolated"]}
        self.assertEqual(suite.summary(selected, rows)["result"], "partial")
        del rows["stdio"]
        result = suite.summary(selected, rows)
        self.assertEqual(result["result"], "blocked")
        self.assertEqual(result["cases"]["stdio"], "blocked")
        self.assertEqual(result["cases"]["access"], "skipped")
        rows["stdio"] = {"status": "fail"}
        self.assertEqual(suite.summary(selected, rows)["result"], "fail")
        for status in ("pass", "unknown", "skipped"):
            rows["stdio"] = {"status": status}
            with self.assertRaises(ValueError):
                suite.summary(selected, rows)

    def test_empty_duplicate_and_unrequested_are_rejected(self):
        for names in ([], ["absent"], ["contract", "contract"]):
            with self.assertRaises(ValueError):
                suite.summary(names, {})
        with self.assertRaises(ValueError):
            suite.summary(["contract"], {"access": {"status": "fail"}})

    def test_rollback_requires_actual_inputs(self):
        opts = argparse.Namespace(previous_app=None, previous_plugins=None)
        for case in ("access", "providers"):
            with self.assertRaises(FileNotFoundError):
                suite.command(case, opts)
        for case in (
            "inventory",
            "catalog",
            "rust",
            "stdio",
            "modules",
            "access",
            "providers",
            "guardian",
        ):
            with self.assertRaises(ValueError):
                suite.details(case, "", {"build": "42"})

    def test_client_verdict_requires_individual_calls_and_older_build(self):
        lines = [
            "M3 local access suite passed",
            "T12 disabled after restart",
            "T12 verified two isolated subjects, records and revisions",
            "T12 signed creation restored after restart, peer limited to basic access",
            "Unsigned peer, manual access, group revocation and explicit restore passed",
            "Developer arguments and private fixture tools refused 2",
            "T12 rollback and upgrade 42 41 42",
            *(f"Verified format calls {key} 2" for key in ("sdk", *suite.CLIENTS)),
            *(f"PASS {key}" for key in suite.M3),
            *(f"{client} version 1.0" for client in suite.CLIENTS),
        ]

        def parse(items):
            return suite.details("access", "\n".join(items), {"build": "42"})

        for index in range(len(lines)):
            with self.subTest(index=index), self.assertRaises(ValueError):
                parse(lines[:index] + lines[index + 1 :])
        with self.assertRaises(ValueError):
            parse([s.replace("42 41 42", "42 42 42") for s in lines])
        with self.assertRaises(ValueError):
            parse([*lines, "Concurrent change in real configuration"])
        with self.assertRaises(ValueError):
            parse([s.replace("calls codex 2", "calls codex 3") for s in lines])
        self.assertNotIn("private-fixture", str(parse([*lines, "private-fixture"])))
        self.assertEqual(set(parse(lines)["clients"]), set(suite.CLIENTS))


if __name__ == "__main__":
    unittest.main()

"""Checked-in MCP assertion inventory. Reports contain keys and counters, never fixture payloads."""

import hashlib
import json
import math
import os
import re
import runpy
from collections import Counter
from pathlib import Path

PLAN = Path(__file__).with_name("coverage.json")
INVENTORY = PLAN.parents[2] / "check_action_catalog.py"
STARTUP_DENIALS = {
    "regular": 9,
    "foreign": 11,
    "unknown": 11,
    "tmp": 25,
    "readable_sibling": 13,
}
STATUSES = ("pass", "fail", "blocked", "skipped")


def unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("Duplicate field in inventory or evidence")
    return result


def read_plan(catalog, builders, raw=None):
    """Keep host and plugin requirements in the same place as the documented inventory."""
    required = runpy.run_path(str(INVENTORY))["coverage_keys"](catalog)
    plan = json.loads(
        PLAN.read_text() if raw is None else raw, object_pairs_hook=unique
    )
    modules = plan["modules"]
    if (
        plan["schema"] != 1
        or set(modules) != required
        or set(plan["checks"]) != set(builders)
    ):
        raise ValueError("Catalog, module or scenario mismatch")
    for names in modules.values():
        if not isinstance(names, list) or not names or len(set(names)) != len(names):
            raise ValueError("Missing or duplicate scenario")
    if {name for names in modules.values() for name in names} != set(builders):
        raise ValueError("Unmapped scenario")
    checks = {}
    for name, groups in plan["checks"].items():
        expected = {}
        for number, keys in groups.items():
            if (
                not re.fullmatch(r"[1-9]\d{0,5}", number)
                or not isinstance(keys, list)
                or not keys
            ):
                raise ValueError("Invalid count or empty group")
            for key in keys:
                if not re.fullmatch(r"[A-Za-z][\w.-]{0,80}", key) or key in expected:
                    raise ValueError("Invalid or ambiguous check name")
                expected[key] = int(number)
        if not expected:
            raise ValueError("Empty scenario")
        checks[name] = expected
    return {"modules": modules, "checks": checks}


def verify_counts(counts, expected):
    if (
        not isinstance(counts, dict)
        or not counts
        or not all(type(n) is int and n > 0 for n in counts.values())
    ):
        raise ValueError("Empty or invalid assertion counts")
    if counts != expected:
        changed = sorted(k for k in expected if counts.get(k) != expected[k])
        # Do not echo unexpected keys from the tested process.
        raise ValueError(
            f"Missing or changed assertions {changed[:6]}, extra keys {len(counts.keys() - expected.keys())}"
        )


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def source_digest(root):
    """Bind even a dirty working tree to the report, excluding build outputs and local settings."""
    extensions = {
        ".swift",
        ".h",
        ".m",
        ".mm",
        ".c",
        ".cpp",
        ".rs",
        ".plist",
        ".sql",
        ".js",
        ".sh",
    }
    inputs = {
        "manifest.json",
        "Cargo.lock",
        "Cargo.toml",
        "Package.resolved",
        "module.modulemap",
    }
    paths = []
    for source in ("OneBoard", "Plugins", "CoreRust"):
        tree = root / source
        if tree.is_symlink() or not tree.is_dir():
            raise ValueError("Source root missing or linked")
        for directory, children, files in os.walk(tree):
            parent = Path(directory)
            children[:] = [
                child
                for child in children
                if not child.startswith(".")
                and child not in {"target", "node_modules", "build"}
            ]
            for file in files:
                path = parent / file
                if file in inputs or path.suffix in extensions:
                    if path.is_symlink() or not path.is_file():
                        raise ValueError("Unexpected source link")
                    paths.append(path)
    value = hashlib.sha256()
    for file in sorted(paths):
        value.update(str(file.relative_to(root)).encode() + b"\0")
        with file.open("rb") as handle:
            data = hashlib.sha256()
            for chunk in iter(lambda: handle.read(128 * 1024), b""):
                data.update(chunk)
            value.update(data.digest())
    return value.hexdigest()


def inventory(catalog):
    # check_action_catalog.inventory() independently compares this with the current sources.
    by_policy = Counter()
    for plugin in catalog["plugins"].values():
        by_policy.update(
            {group: len(names) for group, names in plugin["actions"].items()}
        )
    return {
        "classified": sum(by_policy.values()),
        "byPolicy": dict(by_policy),
        "staticCalls": len(catalog["calls"]),
        "dynamicDispatch": len(catalog["dynamic"]),
        "requiresConsent": len(catalog["requiresConsent"]),
        "defaultExports": len(catalog["exportedTools"]),
        "plugins": {name: item["version"] for name, item in catalog["plugins"].items()},
    }


def summary(plan, selected, results):
    if (
        not selected
        or len(set(selected)) != len(selected)
        or not set(selected) <= plan["checks"].keys()
    ):
        raise ValueError("Unknown, missing or duplicate selection")
    if not results.keys() <= set(selected):
        raise ValueError("Unrequested results")
    states = {
        name: "blocked" if name in selected else "skipped" for name in plan["checks"]
    }
    assertions = 0
    for name, details in results.items():
        status = details.get("result")
        if status not in {"pass", "fail", "blocked"}:
            raise ValueError("Unrecognized scenario outcome")
        if status == "pass":
            seconds = details.get("seconds")
            if (
                details.get("step") != "done"
                or type(seconds) not in (int, float)
                or not math.isfinite(seconds)
                or seconds < 0
                or "error" in details
            ):
                raise ValueError("Unfinished scenario")
            if (
                name == "sdk_native"
                and details.get("startup_denials") != STARTUP_DENIALS
            ):
                raise ValueError("Isolation controls missing")
            verify_counts(details.get("checks"), plan["checks"][name])
            assertions += sum(details["checks"].values())
        states[name] = status

    def verdict(names):
        found = {states[name] for name in names}
        if "fail" in found:
            return "fail"
        if "blocked" in found:
            return "blocked"
        if found == {"pass"}:
            return "pass"
        return "partial" if "pass" in found else "skipped"

    totals = Counter(states.values())
    return {
        "result": verdict(states),
        "assertions": assertions,
        "scenarios": {key: totals[key] for key in STATUSES},
        "modules": {
            module: verdict(names) for module, names in plan["modules"].items()
        },
    }


def check_report(report, plan, metadata):
    if any(report.get(k) != v for k, v in metadata.items()):
        raise ValueError("Stale report version, source or inventory")
    expected = summary(plan, report["selected"], report["cases"])
    if report["summary"] != expected or expected["result"] != "pass":
        raise ValueError("Only a complete verified run can pass")
    return expected

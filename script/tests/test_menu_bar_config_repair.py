import importlib.util
import plistlib
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("repair", Path(__file__).resolve().parents[1] / "repair_menu_bar_config.py")
repair = importlib.util.module_from_spec(spec)
spec.loader.exec_module(repair)


def key(name):
    return {"bundle": {"_0": name}}


def record(name, allowed, locations):
    return [key(name), {"location": key(name), "isAllowed": allowed,
                        "menuItemLocations": [key(x) for x in locations], "unrelated": 19}]


def data(own_allowed=True, host_allowed=False):
    entries = record(repair.TARGET, own_allowed, [repair.TARGET])
    entries += record("test.host", host_allowed, ["test.host", repair.TARGET, repair.TARGET + ".dev"])
    return plistlib.dumps({"trackedApplications": plistlib.dumps(entries, fmt=plistlib.FMT_BINARY),
                          "unrelatedLayout": {"width": 36}})


class RepairTests(unittest.TestCase):
    def test_only_exact_reference_in_disabled_foreign_host_changes(self):
        before = plistlib.loads(data())
        patched, count = repair.plan(data())
        self.assertEqual(count, 1)
        after = plistlib.loads(patched)
        self.assertEqual(after["unrelatedLayout"], before["unrelatedLayout"])
        entries = plistlib.loads(after["trackedApplications"])
        old = plistlib.loads(before["trackedApplications"])
        self.assertEqual(entries[:3], old[:3])
        self.assertEqual(entries[3]["menuItemLocations"], [key("test.host"), key(repair.TARGET + ".dev")])
        self.assertFalse(entries[3]["isAllowed"])
        self.assertEqual(entries[3]["unrelated"], 19)

    def test_user_disallow_is_never_overridden(self):
        with self.assertRaises(ValueError):
            repair.plan(data(own_allowed=False))

    def test_allowed_foreign_host_is_left_alone(self):
        self.assertEqual(repair.plan(data(host_allowed=True)), (None, 0))

    def test_second_run_makes_no_change(self):
        first, _ = repair.plan(data())
        self.assertEqual(repair.plan(first), (None, 0))

    def test_unknown_or_duplicate_records_fail_closed(self):
        with self.assertRaises(ValueError):
            repair.plan(plistlib.dumps({"trackedApplications": []}))
        outer = plistlib.loads(data())
        entries = plistlib.loads(outer["trackedApplications"])
        entries += entries[:2]
        outer["trackedApplications"] = plistlib.dumps(entries)
        with self.assertRaises(ValueError):
            repair.plan(plistlib.dumps(outer))


if __name__ == "__main__":
    unittest.main()

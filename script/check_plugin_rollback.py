#!/usr/bin/env python3
"""T08. Exercise two manifest decoders and signed plugin pairs without starting OneBoard."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BASE = "f83e6279c5fb4b19b0cb1b5cf4d75601ed822240"
ENTRIES = {
    "launcher": "OneBoardLauncherPluginEntry",
    "screenshot": "OneBoardScreenshotPluginEntry",
    "calendar": "OneBoardCalendarPluginEntry",
    "todo": "OneBoardTodoPluginEntry",
    "text-tools": "OneBoardTextToolsPluginEntry",
    "file-staging": "OneBoardFileStagingPluginEntry",
    "app-uninstaller": "OneBoardAppUninstallerPluginEntry",
    "finder-enhancements": "OneBoardFinderEnhancementsEntry",
    "local-intelligence": "OneBoardLocalIntelligencePluginEntry",
}

# Compile the actual codecs and capability enums. Only the localization facade is stubbed.
DRIVER = r'''
import AppKit
enum L10n {
    static func tr(_ s: String) -> String { s }
    static func format(_ s: String, _ args: String...) -> String { s }
}
func require(_ value: Bool, _ message: String) throws {
    if !value { throw NSError(domain: message, code: 1) }
}
func check(_ args: [String]) throws {
    let dir = URL(fileURLWithPath: args[1], isDirectory: true)
    let m = try OneBoardPluginManifestValidator.loadAndValidate(from: dir, currentHostVersion: "1.0.34")
    try require(m.id == dir.lastPathComponent && m.kind == .nativeBundle, "identity")
    do {
        try OneBoardPluginManifestValidator.validate(m, currentHostVersion: "1.0.0")
        throw NSError(domain:"ignored minimum host", code:3)
    } catch OneBoardPluginValidationError.unsupportedHostVersion { }
    // Last pre-extraction host must skip Finder while still accepting staging.
    if m.id.hasSuffix(".finder-enhancements") || m.id.hasSuffix(".file-staging") {
        do {
            try OneBoardPluginManifestValidator.validate(m, currentHostVersion: "1.0.32")
            try require(m.id.hasSuffix(".file-staging"), "Finder minimum host")
        } catch OneBoardPluginValidationError.unsupportedHostVersion {
            try require(m.id.hasSuffix(".finder-enhancements"), "Staging minimum host")
        }
    }
    var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(m)) as! [String: Any]
    json["providedCapabilities"] = ["future.capability", "oneboard.capability.ocr"]
    json["automation"] = ["unknown": true]
    json["features"] = [["id":"files","title":"Files","action":"receive","finderSelection":true]]
    let probe = try JSONDecoder().decode(OneBoardPluginManifest.self, from: JSONSerialization.data(withJSONObject: json))
    try require(probe.providedCapabilities == [.ocrService], "unknown capability")
    #if CURRENT
    try require(probe.features?.first?.finderSelection == true, "selection decode")
    if m.id.hasSuffix("app-uninstaller") {
        try require((m.features?.first?.action == "openApplicationManager") == (args[3] == "new"), "action")
    }
    #else
    let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(probe)) as! [String: Any]
    try require(encoded["features"] == nil && encoded["automation"] == nil, "legacy decode")
    #endif
    json["pluginApiVersion"] = 999
    let future = try JSONDecoder().decode(OneBoardPluginManifest.self, from: JSONSerialization.data(withJSONObject: json))
    do {
        try OneBoardPluginManifestValidator.validate(future)
        throw NSError(domain:"accepted unknown API",code:2)
    } catch OneBoardPluginValidationError.unsupportedPluginAPI { }
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let bundle = Bundle(url: dir.appendingPathComponent(m.entry))!
    try bundle.loadAndReturnError()
    let cls: AnyObject = NSClassFromString(args[2])!
    let entry = cls.perform(NSSelectorFromString("new"))!.takeRetainedValue() as! NSObject
    let action = NSSelectorFromString("performAction:payloadJSON:")
    let slot = NSSelectorFromString("makeSettingsViewControllerForSlot:")
    try require(entry.responds(to: action) && (m.id.hasSuffix(".text-tools") || entry.responds(to: slot)), "bridge")
    if m.id.hasSuffix(".text-tools") || m.id.hasSuffix(".todo") {
        let published = bundle.object(forInfoDictionaryKey: "OneBoardAutomationVersion") as? Int == 1
        #if CURRENT
        try require(probe.automation == nil, "unknown declaration")
        try require((m.automation?.contractVersion == 1) == published, "signed declaration")
        #endif
        if published {
            try require(entry.responds(to: NSSelectorFromString("performAutomation:requestJSON:beginCommit:completion:")) &&
                        entry.responds(to: NSSelectorFromString("cancelAutomation:")), "async bridge")
        }
    }
    func settings(_ name: String) -> Bool {
        guard entry.responds(to: slot) else { return false }
        return entry.perform(slot, with: name as NSString)?.takeUnretainedValue() is NSViewController
    }
    if m.id.hasSuffix("finder-enhancements") {
        // Never connect the event tap. Invalid handshakes must fail before configuration.
        _ = entry.perform(NSSelectorFromString("activate"))
        try require(entry.perform(action, with:"finder.protocol", with:nil)?.takeUnretainedValue() as? String == "1", "protocol")
        try require(entry.perform(action, with:"finder.connect.v1", with:"{}") == nil, "invalid handshake")
        try require(entry.perform(action, with:"finder.disconnect", with:nil)?.takeUnretainedValue() as? String == "ok", "disconnect")
        _ = entry.perform(NSSelectorFromString("deactivate"))
        try require(entry.perform(action, with:"finder.protocol", with:nil) == nil, "stop")
    } else if m.id.hasSuffix(".text-tools") {
        let tools = entry.perform(action, with: "allTools", with: nil)?.takeUnretainedValue() as? String
        try require(tools != nil && tools != "[]", "legacy text route")
    } else if m.id.hasSuffix(".calendar") || m.id.hasSuffix(".todo") {
        let calendar = m.id.hasSuffix(".calendar")
        try require(settings(calendar ? "settings.schedule.calendar" : "settings.schedule.todo"), "schedule slot")
        try require(!settings(calendar ? "settings.schedule.todo" : "settings.schedule.calendar"), "crossed slot")
        do {
            try OneBoardPluginManifestValidator.validate(m, currentHostVersion: "1.0.20")
            try require(!calendar, "calendar minimum")
        } catch OneBoardPluginValidationError.unsupportedHostVersion {
            try require(calendar, "todo minimum")
        }
    } else if m.id.hasSuffix(".launcher") {
        try require(settings("settings.launcher"), "launcher slot")
        do {
            try OneBoardPluginManifestValidator.validate(m, currentHostVersion: "1.0.33")
            try require(args[3] == "old", "old host accepted split launcher")
        } catch OneBoardPluginValidationError.unsupportedHostVersion {
            try require(args[3] == "new", "old launcher rejected")
        }
    } else if m.id.hasSuffix(".screenshot") {
        try require(settings("settings.history.screenshot") && settings("settings.translation"), "screenshot settings")
        try require(!settings("settings.history.clipboard"), "clipboard ownership")
    } else if m.id.hasSuffix("file-staging") {
        try require(settings("settings.files.staging"), "staging settings")
    } else if m.id.hasSuffix("app-uninstaller") {
        try require(settings("settings.appUninstaller"), "app settings")
    } else {
        try require(settings("settings.intelligence"), "knowledge settings")
        let split = bundle.object(forInfoDictionaryKey: "OneBoardIntelligenceABI") as? String == "1"
        let legacyPage = m.settingsPages?.contains { $0.id == "screenMemory" } == true
        try require(settings("settings.screenMemory") == legacyPage, "memory slot")
        if split {
            do {
                try OneBoardPluginManifestValidator.validate(m, currentHostVersion: "1.0.33")
                throw NSError(domain: "old host accepted split engine", code: 3)
            } catch OneBoardPluginValidationError.unsupportedHostVersion { }
            let memoryClass = NSClassFromString("OneBoardScreenMemoryPluginEntry")!
            let memory = (memoryClass as AnyObject).perform(NSSelectorFromString("new"))!.takeRetainedValue() as! NSObject
            try require(memory.perform(slot, with: "settings.screenMemory")?.takeUnretainedValue() is NSViewController, "independent memory slot")
            try require(memory.perform(slot, with: "settings.intelligence") == nil, "memory must not own knowledge")
        }
    }
    try require(!settings("settings.unknown") && !app.windows.contains { $0.isVisible }, "unexpected UI")
    print(m.id, m.version, "OK")
}
do {
    let args = CommandLine.arguments
    for i in stride(from: 1, to: args.count, by: 3) {
        try check([args[0]] + Array(args[i..<(i+3)]))
    }
} catch { print("FAILED", error); exit(1) }
'''


def run(*args, **kw):
    return subprocess.run(args, check=True, timeout=90, cwd=ROOT, **kw)


def build(work, legacy):
    def source(name):
        path = "OneBoard/Core/Plugins/" + name + ".swift"
        if legacy:
            return run("git", "show", BASE + ":" + path, capture_output=True, text=True).stdout
        return (ROOT / path).read_text()

    registry = source("FeaturePluginRegistry")
    types = registry[registry.index("public enum OneBoardPluginCategory"):registry.index("public struct AggregatedSystemPermission")]
    target = work / ("legacy" if legacy else "current")
    swift = target.with_suffix(".swift")
    swift.write_text(types + "\n" + source("PluginManifest") + "\n" + DRIVER)
    run("nice", "-n", "10", "xcrun", "swiftc", "-j", "4", "-D", target.name.upper(), swift, "-o", target)
    return target


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--pair", nargs=3, action="append", required=True, metavar=("PLUGIN", "OLD_ROOT", "NEW_ROOT"))
    args = cli.parse_args()
    (ROOT / ".build-work").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / ".build-work", prefix="rollback-") as tmp:
        work = Path(tmp)
        codecs = [build(work, old) for old in (True, False)]
        home = work / "home"
        home.mkdir()
        env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home))
        fixtures = {}
        for name, old, new in args.pair:
            plugin_id = "com.oneboard.plugin." + name
            cls = ENTRIES[name]
            target = work / plugin_id
            first = None
            for label, root in [("old", old), ("new", new), ("old", old)]:
                src = Path(root).resolve() / plugin_id
                manifest = json.loads((src / "manifest.json").read_text())
                if manifest["id"] != plugin_id or Path(manifest["entry"]).name != manifest["entry"]:
                    raise ValueError(plugin_id)
                if target.exists():
                    shutil.rmtree(target)
                run("ditto", src, target)
                bundle = target / manifest["entry"]
                run("codesign", "--verify", "--deep", "--strict", bundle)
                signature = run("codesign", "-dv", bundle, text=True, capture_output=True).stderr
                if "TeamIdentifier=2P7R7KYFWG" not in signature.splitlines():
                    raise ValueError("Unexpected signer")
                digest = hashlib.sha256((target / "manifest.json").read_bytes())
                for binary in sorted((bundle / "Contents/MacOS").iterdir()):
                    digest.update(binary.read_bytes())
                first = first or digest.digest()
                if (label == "old") != (digest.digest() == first):
                    raise ValueError("Rollback mismatch or identical pair")
                for codec in codecs:
                    print(codec.name, label, digest.hexdigest()[:12], flush=True)
                    run(codec, target, cls, label, env=env)
                if (name, label) not in fixtures:
                    snapshot = work / label / plugin_id
                    snapshot.parent.mkdir(exist_ok=True)
                    run("ditto", target, snapshot)
                    fixtures[name, label] = (snapshot, cls, label)
        for first, second in [("finder-enhancements", "file-staging"), ("calendar", "todo")]:
            if (first, "old") not in fixtures or (second, "old") not in fixtures:
                continue
            for left in ("old", "new"):
                for right in ("old", "new"):
                    for codec in codecs:
                        print(codec.name, "combined", left, right, flush=True)
                        run(codec, *fixtures[first, left], *fixtures[second, right], env=env)


if __name__ == "__main__":
    main()

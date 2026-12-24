#!/usr/bin/env python3
"""M0 source inventory only. Never import plugins or use this as an execution allowlist."""
import argparse
import difflib
import json
import plistlib
import re
import runpy
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
check_bundle_metadata = runpy.run_path(str(ROOT / "script/build_plugin_catalog.py"))["check_bundle_metadata"]
APP = ROOT / "OneBoard"
BASELINE = ROOT / "script/action_catalog.json"
COVERAGE = ROOT / "docs/架构与技术/MCP全功能自动化覆盖清单.md"
PREFIX = "com.oneboard.plugin."
QUOTED = re.compile(r'"([A-Za-z0-9_.-]+)"')
CALL = re.compile(r'perform(?:Plugin)?Action\??\(\s*(?:forPluginID|pluginID):\s*([^,]+),\s*action:\s*([^,\n)]+)')
POLICIES = {
    "ui": ["实机交互", "依赖窗口、焦点、按键或当前选区", "T11"],
    "internal": ["内部测试", "内部生命周期、路由、配置或副作用，仅用隔离夹具", "T07"],
    "review": ["待授权", "需要限定数据范围、核权并验证结果", "T06"],
    "deny": ["禁止", "涉及特权、敏感内容、外发、删除或系统控制", "T12"],
}
# Each token must be classified in exactly one group. These are local action names.
GROUPS = {
    "ai-hub": ["openModels openAccounts", "resumeProxyIfNeeded", "listModels", "listPaletteItems switchPaletteItem switchAIProfile switchCodexAccount switchGeminiAccount syncAntigravity listSubmenuData"],
    "app-uninstaller": ["openApplicationManager toggleApplicationManager", "", "", "installHelperAsync uninstallHelperAsync"],
    "calendar": ["toggle show close", "updateVisibility", "", ""],
    "clipboard": ["togglePopover openBrowser openTopClipboard toggleTopClipboard pasteEntry", "applyRetentionPolicy setIgnorePasteboard", "search copyEntry", ""],
    "file-processing": ["openFileProcessing toggleFromShortcut", "", "", ""],
    "file-staging": ["toggleShelf openShelf openFileProcessing openLanDrop toggleLanDrop", "updateStepGuideStatus", "stageFiles", ""],
    "finder-enhancements": ["", "finder.protocol finder.disconnect finder.connect.v1", "", ""],
    "gateway": ["toggle show close", "refreshHelperStatus", "helperStatus", "activeProfileTitle listProfiles switchProfile installHelper installHelperAsync uninstallHelper uninstallHelperAsync"],
    "launcher": ["openCommandPalette toggleCommandPalette openLaunchpad toggleLaunchpad", "receivePaletteResults restoreLayout", "", ""],
    "local-intelligence": ["openWindow toggleWindow", "searchPaletteAsync cancelPaletteSearch", "", "triggerArchive searchFacts rewriteSearchQuery addFileIndexFromFinder exportFacts importFacts"],
    "mouse-scrolling": ["", "refresh", "", ""],
    "network-capture": ["show toggleFromShortcut", "shutdown", "isActive", ""],
    "remote-desktop": ["", "", "", ""],
    "screen-memory": ["openWindow toggleWindow", "", "", "searchMemory"],
    "screenshot": ["startAreaCapture startWindowCapture startFullScreenCapture startLongScreenshot startOCR openTranslationPanel toggleTranslationPanel openHistory openImageFile stopStepGuideAndOpenEditor", "isStepGuideRecording stepGuideCount stepGuideShelfChanged applyRetentionPolicy closeActiveSession", "", "startScreenRecording stopRecording startStepGuide translateSelectedText"],
    "system-status": ["toggle show close", "updateVisibility", "", "queryPorts presentPortAction"],
    "text-tools": ["show openTool showFromShortcut toggleFromShortcut showSelected", "allTools", "", "localIP"],
    "theme-studio": ["", "", "", ""],
    "todo": ["toggle show close", "toggleCompleteByID applyRetention rescheduleReminders", "addTodo setPriority setDueDate summary queryRange", "delete"],
}


def names(text, enum):
    body = text.split("enum " + enum + ":", 1)[1].split("\n}", 1)[0]
    return [token.split("=")[0].strip() for line in re.findall(r"^    case (.+)", body, re.M)
            for token in line.split("//")[0].split(",")]


def read_sources(directory):
    return {p.relative_to(ROOT).as_posix(): p.read_text() for p in sorted(directory.rglob("*.swift")) if "_SDK" not in p.parts}


def exposed(text):
    actions = set()
    for start in re.finditer(r"func performAction\(_ action: String", text):
        body = text[start.start():].split("\n    }", 1)[0]
        cases = re.findall(r'^([ \t]*)case (.*?):', body, re.M)
        depth = min((len(indent) for indent, _ in cases), default=0)
        for indent, case in cases:
            if len(indent) == depth:
                actions.update(QUOTED.findall(case))
        actions.update(re.findall(r'action == "([^"]+)"', body))
    return actions


def inventory():
    registry = (APP / "Core/Plugins/FeaturePluginRegistry.swift").read_text()
    ids = dict(re.findall(r'static let (\w+) = "com.oneboard.plugin.([\w-]+)"', registry))
    aliases = {ids["screenMemoryClipboard"]: ids["screenMemory"]}
    for cases, owner in re.findall(r'case (OneBoardPluginID\.[^:]+):\s*return OneBoardPluginID\.(\w+)', registry):
        for key in re.findall(r'OneBoardPluginID\.(\w+)', cases):
            aliases[ids[key]] = ids[owner]
    ids.update({"aiHubPluginID": "ai-hub", "plugin": "app-uninstaller"})

    def resolve(symbol):
        raw = symbol.strip().strip('"').split(".")[-1]
        return aliases.get(ids.get(raw, raw), ids.get(raw, raw))

    plugins = {}
    calls = {}
    automation = {}
    for path in sorted((ROOT / "Plugins").glob("*/manifest.json")):
        if path.parent.name.startswith("_"):
            continue
        m = json.loads(path.read_text())
        key = m["id"].removeprefix(PREFIX)
        if m["id"] != PREFIX + key or key not in GROUPS or path.parent.name != PREFIX + key or key in plugins:
            raise ValueError("Unreviewed plugin or duplicate ID: " + key)
        sources = read_sources(path.parent / "Sources")
        # Both standalone packages ship the same SwiftPM image with distinct ObjC entry points.
        memory_entry = "Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/ScreenMemoryPluginEntry.swift"
        if key == "local-intelligence":
            sources.pop(memory_entry)
        if key == "screen-memory":
            sources[memory_entry] = (ROOT / memory_entry).read_text()
        text = "\n".join(sources.values())
        info_path = path.parent / "Info.plist"
        if key == "screen-memory":
            info_path = path.parent.parent / (PREFIX + "local-intelligence") / "Info.plist"
        info = plistlib.loads(info_path.read_bytes()) if info_path.exists() else {}
        check_bundle_metadata(m, info)
        if "automation" in m or "OneBoardAutomationActions" in info or "OneBoardAutomationVersion" in info:
            declaration = m.get("automation")
            if (m["kind"] != "nativeBundle" or info.get("CFBundleIdentifier") != m["id"] or
                    not all("func " + method + "(" in text for method in ("performAutomation", "cancelAutomation"))):
                raise ValueError(f"{key}: check automation version, signed declarations and both SDK methods")
            for action in declaration["actions"]:
                if action in automation:
                    raise ValueError(f"{key}: duplicate automation action {action}")
                automation[action] = key
        actual = exposed(text)
        groups = {policy: values.split() for policy, values in zip(POLICIES, GROUPS[key]) if values}
        approved = sum(groups.values(), [])
        if set(approved) != actual or len(approved) != len(actual):
            raise ValueError(f"{key}: classify {actual - set(approved)}, removed {set(approved) - actual}, check duplicates")
        for feature in m.get("features", []):
            if "action" in feature and feature["action"] not in actual:
                raise ValueError(f"{key}: unknown feature action {feature['action']}")
        slots = set()
        for source in sources.values():
            for part in source.split("func makeSettingsViewController(")[1:]:
                slots.update(re.findall(r'"((?:settings|finder)\.[\w.-]+)"', part.split("\n    }", 1)[0]))
        plugins[key] = {
            "version": m["version"], "minHost": m.get("minHostVersion"), "api": m.get("pluginApiVersion"),
            "entry": [file for file, source in sources.items() if "OneBoardNativePluginEntryPoint" in source],
            "deactivate": "func deactivate(" in text,
            "actions": groups,
            "slots": sorted(slots),
            "pages": [page["id"] for page in m.get("settingsPages", [])],
            "features": m.get("features", []), "commands": [c["id"] for c in m.get("commands", [])],
            "capabilities": m.get("providedCapabilities", []),
        }
        calls[key] = sources
    if set(plugins) != set(GROUPS):
        raise ValueError("Missing providers: " + str(set(GROUPS) - set(plugins)))

    shortcuts = (APP / "Shared/Shortcuts/QuickLaunchBindings.swift").read_text()
    menu = (APP / "Shared/MenuBar/MenuPanelLayout.swift").read_text()
    tools = {}
    for values, provider in re.findall(r'case ("[^:]+):\s*return OneBoardPluginID\.(\w+)', shortcuts):
        for value in QUOTED.findall(values):
            tools[value] = resolve(provider)
    legacy = shortcuts.split("let legacyTools:", 1)[1].split("\n    ]", 1)[0]
    edges = {}
    destinations = {}
    panel = {}
    for row in legacy.split(".init(id: ")[1:]:
        key = QUOTED.search(row).group(1)
        owner = resolve(re.search(r'plugin: ([^,]+)', row).group(1))
        tools[key] = owner
        destination = re.search(r'destination: \.(action|settings)\(([^)]+)\)', row)
        if destination:
            kind, value = destination.groups()
            destinations[key] = [kind, value.strip('"')]
            if kind == "action":
                edges.setdefault(("host", owner), set()).add(value.strip('"'))
        if alias := re.search(r'panelID: "(\w+)"', row):
            panel[alias.group(1)] = owner
    for key, owner in re.findall(r'case \.(\w+): \(.*OneBoardPluginID\.(\w+)\)', menu):
        panel[key] = resolve(owner)
    if set(panel) != set(re.findall(r'static let \w+ = Self\("(\w+)"\)', menu)):
        raise ValueError("Review menu providers")
    if set(tools.values()) - set(plugins):
        raise ValueError("Review shortcut providers")
    builtin = shortcuts.split("let builtInTools:", 1)[1].split("\n    ]", 1)[0]
    unclassified = set(re.findall(r'\("(\w+)",', builtin)) - tools.keys()
    if unclassified:
        raise ValueError(f"Missing shortcut owners: {unclassified}")
    host = {
        "destinations": destinations,
        "settings": names((APP / "App/OneBoardApp.swift").read_text(), "SettingsTab"),
        "finder": names((APP / "Shared/FileIntegration/FinderFileCreation.swift").read_text(), "FinderActionKind"),
        "widgets": names((APP / "Shared/Widgets/WidgetSharedSnapshot.swift").read_text(), "OneBoardWidgetKind"),
        "menu": panel, "shortcut": tools, "legacyAliases": sorted(quick_aliases(shortcuts)),
        "selection": "finderSelection" in shortcuts and "performFinderFeature" in (APP / "App/FinderServices.swift").read_text(),
    }

    calls["host"] = {}
    for directory in ("App", "Shared", "Core", "Modules"):
        calls["host"].update(read_sources(APP / directory))
    for tool, action in zip(("staging", "memory", "knowledge"), ("openShelf", "openWindow", "openWindow")):
        if f'"{action}"' not in menu:
            raise ValueError("Review panel action: " + tool)
        edges.setdefault(("host", panel[tool]), set()).add(action)
    dynamic = set()
    for caller, sources in calls.items():
        for path, text in sources.items():
            file = Path(path).name
            if caller == "host":
                for action in re.findall(r'routeSchedule\("(\w+)"', text):
                    for owner in ("calendar", "todo"):
                        edges.setdefault((caller, owner), set()).add(action)
                if file == "SystemCapabilityViewModel.swift":
                    for action, fallback in re.findall(r'runAsyncHelperAction\(\s*"(\w+)",\s*(?:fallbackSyncAction: "(\w+)")?', text):
                        owner = "gateway" if fallback else "app-uninstaller"
                        edges.setdefault((caller, owner), set()).update(filter(None, (action, fallback)))
            for target, arg in CALL.findall(text):
                if target == "String":
                    continue
                actions = QUOTED.findall(arg)
                if target == "plugin" and file == "MenuPanelLayout.swift" and actions == ["updateVisibility"]:
                    for provider in re.findall(r"refresh\(OneBoardPluginID\.(\w+)\)", text):
                        edges.setdefault((caller, resolve(provider)), set()).update(actions)
                    continue
                owner = resolve(target)
                if file == "FinderServices.swift" and target.endswith("id") and actions:
                    owner = "finder-enhancements"
                if not actions or owner not in plugins:
                    dynamic.add(f"{caller}/{file} {target} {arg.strip()}")
                    continue
                edges.setdefault((caller, owner), set()).update(actions)
            if caller == "launcher" and file == "LauncherPluginSupport.swift":
                edges.setdefault((caller, "local-intelligence"), set()).update(re.findall(r'send\("(\w+)"', text))
    links = {}
    fallbacks = []
    for (caller, owner), actions in sorted(edges.items()):
        missing = actions - set(sum(plugins[owner]["actions"].values(), []))
        if (caller, owner) == ("host", "screen-memory") and missing == {"clearFrames"}:
            fallbacks.append({"provider": owner, "action": "clearFrames", "policy": "deny",
                              "caller": "OneBoard/App/HistorySettingsView.swift",
                              "reason": "插件无此动作，确认后由宿主本地清理", "test": "T12"})
            actions -= missing
        elif missing:
            raise ValueError(f"{caller} -> {owner}: {missing}")
        links[f"{caller} -> {owner}"] = sorted(actions)
    candidates = {
        "oneboard_plugin_list": ["host", "AutomationBroker.pluginList", "T06/T07"],
        "oneboard_host_status": ["host", "HostCapabilityRouter.execute", "T06/T12"],
        "oneboard_host_open": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_host_set_appearance": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_access_self": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_settings_pages": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_shortcuts_list": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_menu_layout": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_services_health": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_storage_summary": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_updates_state": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_sync_state": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_plugin_detail": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_shortcut_check": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_job_status": ["host", "AutomationJobRegistry.status", "T06"],
        "oneboard_job_cancel": ["host", "AutomationJobRegistry.cancel", "T06/T12"],
        "oneboard_text_format_json": ["text-tools", "TextToolsCoreRustBridge", "T03/T08"],
        "oneboard_text_transform": ["host", "HostCapabilityRouter.execute", "T03/T06"],
        "oneboard_text_open_tool": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_text_capabilities": ["host", "HostCapabilityRouter.execute", "T03/T06"],
        "oneboard_text_qr": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_todo_create": ["todo", "TodoAutomation.write", "T04/T05/T07/T09"],
        "oneboard_todo_get": ["todo", "TodoAutomation.load", "T04/T06/T08"],
        "oneboard_todo_list": ["host", "HostCapabilityRouter.execute", "T04/T06"],
        "oneboard_todo_set_completed": ["todo", "TodoRepository.setCompleted", "T04/T07/T09"],
        "oneboard_todo_query": ["todo", "TodoAutomation.queryList", "T04/T06"],
        "oneboard_todo_update": ["todo", "TodoAutomation.write", "T04/T07/T09"],
        "oneboard_todo_reminder_preview": ["todo", "TodoAutomation.reminderPreview", "T04/T06"],
        "oneboard_calendar_info": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_calendar_open": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_weather_places": ["calendar", "WeatherAutomationService.searchPlaces", "T06/T08"],
        "oneboard_weather_forecast": ["calendar", "WeatherAutomationService.forecast", "T06/T08"],
        "oneboard_calendar_holidays": ["calendar", "CalendarAutomationService.holidays", "T06/T08"],
        "oneboard_calendar_countdowns": ["calendar", "CalendarAutomationService.countdowns", "T06/T08"],
        "oneboard_calendar_events": ["calendar", "CalendarAutomationService.events", "T06/T08"],
        "oneboard_calendar_create_all_day": ["calendar", "CalendarAutomationService.createAllDay", "T06/T08"],
        "oneboard_clipboard_search": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_clipboard_open": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_clipboard_items": ["clipboard", "ClipboardAutomationService.listItems", "T06/T08"],
        "oneboard_clipboard_copy": ["clipboard", "ClipboardAutomationService.copyItem", "T06/T08"],
        "oneboard_clipboard_pin": ["clipboard", "ClipboardAutomationService.pinItem", "T06/T08"],
        "oneboard_screenshot_ocr": ["host", "HostCapabilityRouter.execute", "T06/T10"],
        "oneboard_screenshot_capture": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_screenshot_translate": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_screenshot_begin": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_screenshot_result": ["host", "AutomationJobRegistry.status", "T06"],
        "oneboard_screenshot_history": ["host", "HostCapabilityRouter.screenshotHistoryMetadata", "T06"],
        "oneboard_screenshot_edit": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_screenshot_translate_preview": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_file_archive_list": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_file_process_open": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_file_operations": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_file_plan": ["host", "HostCapabilityRouter.createFilePlan", "T06"],
        "oneboard_file_run": ["host", "HostCapabilityRouter.executeFilePlan", "T06/T12"],
        "oneboard_staging_open": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_staging_add": ["host", "HostCapabilityRouter.execute", "T06/T12"],
        "oneboard_staging_list": ["file-staging", "FileStagingAutomationService.listItems", "T06/T08"],
        "oneboard_staging_remove": ["file-staging", "FileStagingAutomationService.removeItems", "T06/T08"],
        "oneboard_transfer_prepare": ["file-staging", "FileStagingAutomationService.prepareTransfer", "T06/T08"],
        "oneboard_transfer_open": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_transfer_status": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_finder_status": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_finder_state": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_finder_templates": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_finder_preview": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_launcher_search": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_launcher_open": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_launcher_commands": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_launcher_reveal": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_launcher_layout": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_knowledge_search": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_knowledge_open": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_knowledge_index_status": ["host", "HostCapabilityRouter.knowledgeIndexStatus", "T06"],
        "oneboard_knowledge_files": ["host", "HostCapabilityRouter.knowledgeSearchFiles", "T06"],
        "oneboard_knowledge_index_preview": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_screen_memory_status": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_screen_memory_state": ["host", "HostCapabilityRouter.execute", "T06/T12"],
        "oneboard_screen_memory_open": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_ai_status": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_ai_open": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_ai_models": ["host", "HostCapabilityRouter.parseWhitelistedAIModels", "T06"],
        "oneboard_ai_quota": ["host", "OneBoardToolAccess.handleHostBridge", "T06"],
        "oneboard_ai_proxy_state": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_system_status": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_system_metrics": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_system_panel": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_theme_list": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_theme_open": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_theme_catalog": ["host", "OneBoardToolAccess.handleHostBridge", "T06"],
        "oneboard_theme_preview": ["host", "OneBoardToolAccess.handleHostBridge", "T06/T11"],
        "oneboard_theme_apply": ["host", "OneBoardToolAccess.handleHostBridge", "T06/T12"],
        "oneboard_theme_validate": ["host", "OneBoardToolAccess.handleHostBridge", "T06"],
        "oneboard_theme_get": ["host", "OneBoardToolAccess.handleHostBridge", "T06"],
        "oneboard_theme_schema": ["host", "OneBoardToolAccess.handleHostBridge", "T06"],
        "oneboard_theme_draft_patch": ["host", "OneBoardToolAccess.handleHostBridge", "T06/T11"],
        "oneboard_theme_save": ["host", "OneBoardToolAccess.handleHostBridge", "T06/T12"],
        "oneboard_theme_import_asset": ["host", "OneBoardToolAccess.handleHostBridge", "T06/T12"],
        "oneboard_apps_list": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_apps_open": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_apps_query": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_apps_residue_preview": ["host", "HostCapabilityRouter.previewAppResidue", "T06"],
        "oneboard_apps_helper_status": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_gateway_status": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_gateway_health": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_gateway_open": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_capture_status": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_capture_state": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_capture_open": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_capture_summary": ["host", "HostCapabilityRouter.captureOfflineSummary", "T06"],
        "oneboard_remote_status": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_remote_state": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_remote_open": ["host", "HostCapabilityRouter.execute", "T06/T11"],
        "oneboard_scrolling_status": ["host", "HostCapabilityRouter.execute", "T06"],
        "oneboard_scrolling_set_enabled": ["host", "HostCapabilityRouter.execute", "T06/T12"],
        "oneboard_scrolling_settings": ["host", "HostCapabilityRouter.readScrollingSettings", "T06"],
        "oneboard_scrolling_update": ["host", "HostCapabilityRouter.updateScrollingSettings", "T06/T12"],
        "oneboard_settings_read": ["host", "OneBoardToolAccess.handleHostBridge", "T06"],
        "oneboard_settings_patch": ["host", "OneBoardToolAccess.handleHostBridge", "T06/T12"],
        "oneboard_menu_update": ["host", "OneBoardToolAccess.handleHostBridge", "T06/T12"],
        "oneboard_widget_snapshot": ["host", "OneBoardToolAccess.handleHostBridge", "T06"],
    }
    consent = {}
    access = (APP / "Core/Automation/ToolAccessState.swift").read_text().split("public var id:", 1)[0]
    swift_actions = set(re.findall(r'case \w+ = "([\w.]+)"', access))
    contracts = (ROOT / "CoreRust/crates/oneboard-contracts/src/automation.rs").read_text()
    rust_pairs = set(re.findall(r'(?:action_id:\s*)?"([\w.]+)",\s*(?:name:\s*)?"(oneboard_\w+)",', contracts))
    for tool, (owner, symbol, tests) in candidates.items():
        if tool == "oneboard_screen_memory_status":
            action_id = "screen_memory.status"
        elif tool == "oneboard_screen_memory_state":
            action_id = "screen_memory.state"
        elif tool == "oneboard_screen_memory_open":
            action_id = "screen_memory.open"
        elif tool == "oneboard_settings_pages":
            action_id = "host.settings_pages"
        elif tool == "oneboard_shortcuts_list":
            action_id = "host.shortcuts_list"
        elif tool == "oneboard_menu_layout":
            action_id = "host.menu_layout"
        elif tool == "oneboard_services_health":
            action_id = "host.services_health"
        elif tool == "oneboard_storage_summary":
            action_id = "host.storage_summary"
        elif tool == "oneboard_updates_state":
            action_id = "host.updates_state"
        elif tool == "oneboard_sync_state":
            action_id = "host.sync_state"
        elif tool == "oneboard_plugin_detail":
            action_id = "host.plugin_detail"
        elif tool == "oneboard_shortcut_check":
            action_id = "host.shortcut_check"
        elif tool == "oneboard_settings_read":
            action_id = "host.settings_read"
        elif tool == "oneboard_settings_patch":
            action_id = "host.settings_patch"
        elif tool == "oneboard_menu_update":
            action_id = "host.menu_update"
        elif tool == "oneboard_widget_snapshot":
            action_id = "host.widget_snapshot"
        else:
            action_id = tool.removeprefix("oneboard_").replace("_", ".", 1)
        if owner != "host" and automation.pop(action_id, None) != owner:
            raise ValueError(f"{tool}: missing signed declaration for {owner}")
        if (action_id, tool) not in rust_pairs or action_id not in swift_actions:
            raise ValueError(f"{tool}: missing explicit host or shared contract")
        rust_pairs.remove((action_id, tool))
        swift_actions.remove(action_id)
        consent[tool] = {"actionID": action_id, "provider": owner, "symbol": symbol,
                         "verifiedOnly": False, "selectedItem": False,
                         "basicAccess": action_id in ("text.format_json", "plugin.list", "host.status", "text.transform", "text.capabilities", "calendar.info", "calendar.holidays", "finder.status", "finder.state", "finder.templates", "launcher.search", "launcher.commands", "launcher.layout", "knowledge.index_status", "screen_memory.status", "screen_memory.state", "ai.status", "ai.proxy_state", "system.status", "system.metrics", "theme.list", "theme.catalog", "theme.validate", "theme.get", "theme.schema", "apps.list", "apps.query", "apps.helper_status", "gateway.status", "gateway.health", "capture.status", "capture.state", "remote.status", "remote.state", "scrolling.status", "scrolling.settings", "staging.open", "staging.add", "transfer.status", "access.self", "host.settings_pages", "host.shortcuts_list", "host.menu_layout", "host.services_health", "host.storage_summary", "host.updates_state", "host.sync_state", "host.plugin_detail", "host.shortcut_check", "job.status", "file.operations"),
                         "rememberLocalCreation": action_id == "todo.create",
                         "confirmEachWrite": action_id in ("todo.set_completed", "todo.update", "calendar.create_all_day", "clipboard.copy", "transfer.prepare", "file.run", "screenshot.capture", "screenshot.begin", "transfer.open", "apps.open", "gateway.open", "capture.open", "remote.open", "scrolling.set_enabled"),
                         "confirmSyncedWrite": action_id in ("todo.create", "todo.set_completed", "todo.update"),
                         "tests": sorted(set(tests.split("/")) | {"T06", "T12"})}
    if automation or rust_pairs or swift_actions:
        raise ValueError(f"Unreviewed automation declarations: {automation} {rust_pairs} {swift_actions}")
    return {"schema": 2, "dynamicPolicy": "deny", "fallbacks": fallbacks, "requiresConsent": consent, "exportedTools": [], "policies": POLICIES,
            "defaultPolicy": "deny", "surfacePolicy": "ui", "aliasProviders": aliases,
            "host": host, "plugins": plugins, "calls": links, "dynamic": sorted(dynamic)}


def quick_aliases(text):
    return QUOTED.findall(text.split("let hiddenAliasIDs:", 1)[1].split("\n", 1)[0])


def coverage_keys(result):
    required = set(result["plugins"]) | {"host." + key for key in result["host"]}
    # Cross-cutting host responsibilities have no single menu entry or manifest.
    required.update({"host.plugins", "host.access", "host.storage", "host.services", "host.sync", "host.updates"})
    return required


def verify_coverage(result, *, document=None):
    """Every module and host surface needs a reviewed row, even when no user tool is allowed."""
    required = coverage_keys(result)
    seen = set()
    if document is None:
        document = COVERAGE.read_text()
    for line in document.splitlines():
        if not line.startswith("| `"):
            continue
        columns = [value.strip() for value in line.strip("|").split("|")]
        key = columns[0].strip("`")
        if key in seen or len(columns) != 6 or not all(columns):
            raise ValueError(f"Duplicate or incomplete automation coverage row: {key}")
        if "通过" in columns[4] and not re.search(r"\[[^\]]+\]\([^)]+\)", columns[4]):
            raise ValueError(f"Passing automation coverage needs evidence: {key}")
        seen.add(key)
    missing = required - seen
    if missing:
        raise ValueError(f"Missing automation coverage plan: {sorted(missing)}")
    if seen - required:
        raise ValueError(f"Outdated automation coverage rows: {sorted(seen - required)}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--candidate", action="store_true", help="Print a review candidate to stdout")
    args = parser.parse_args()
    result = inventory()
    data = json.dumps(result, ensure_ascii=False, indent=2) + "\n"
    if args.candidate:
        print(data, end="")
    else:
        before = BASELINE.read_text()
        if before != data:
            sys.exit("".join(difflib.unified_diff(before.splitlines(True), data.splitlines(True), "approved", "observed")))
        verify_coverage(result)
        print("M0 OK", len(result["plugins"]), "plugins,", len(result["calls"]), "provider links, zero default exports,",
              len(result["requiresConsent"]), "tools subject to consent")

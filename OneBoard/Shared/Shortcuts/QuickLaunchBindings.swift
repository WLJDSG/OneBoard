import SwiftUI
import AppKit
import Carbon.HIToolbox
import KeyboardShortcuts
import OneBoardCore

struct QuickLaunchBinding: Codable {
    var kind = "app"
    var target = ""
    var title = ""
    var imageData: Data?
    var displayTitle: String {
        if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return title }
        if ["app", "file", "folder"].contains(kind) { return URL(fileURLWithPath: target).deletingPathExtension().lastPathComponent }
        return target
    }
}

private func screenshotRuntimeCarbonEventHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return status }
    let registry = Unmanaged<ScreenshotRuntimeHotKeyRegistry>.fromOpaque(userData).takeUnretainedValue()
    return MainActor.assumeIsolated {
        registry.handleHotKey(hotKeyID)
    }
}

/// Purely in-memory Carbon hotkey registry for the screenshot runtime subprocess so UserDefaults never drops keys.
@MainActor
final class ScreenshotRuntimeHotKeyRegistry {
    static let shared = ScreenshotRuntimeHotKeyRegistry()
    private static let hotKeySignature: OSType = 0x4F425343 // "OBSC"

    private var hotKeys: [UInt32: (key: String, ref: EventHotKeyRef)] = [:]
    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?
    private var onTrigger: (@MainActor (String) -> Void)?

    private init() {}

    func register(
        keys: [String],
        modifiers: UInt32 = QuickLaunchModifierPreset.current().carbonModifiers,
        onTrigger: (@MainActor (String) -> Void)?
    ) {
        unregisterAll()
        self.onTrigger = onTrigger
        guard !keys.isEmpty else { return }
        installEventHandlerIfNeeded()

        for key in keys {
            guard let index = QuickLaunchBindings.allKeyIDs.firstIndex(of: key) else { continue }
            let keyCode = UInt32(QuickLaunchBindings.keys[index].rawValue)
            let id = nextID
            nextID &+= 1
            if nextID == 0 { nextID = 1 }

            var hotKeyRef: EventHotKeyRef?
            let status = RegisterEventHotKey(
                keyCode,
                modifiers,
                EventHotKeyID(signature: Self.hotKeySignature, id: id),
                GetEventDispatcherTarget(),
                0,
                &hotKeyRef
            )
            if status == noErr, let hotKeyRef {
                hotKeys[id] = (key, hotKeyRef)
            } else {
                AppLogger.shared.error("[ScreenshotRuntimeHotKeyRegistry] Error registering hotkey \(key) (modifiers=\(modifiers)): \(status)")
            }
        }
    }

    func unregisterAll() {
        for entry in hotKeys.values {
            UnregisterEventHotKey(entry.ref)
        }
        hotKeys.removeAll()
    }

    func handleHotKey(_ hotKeyID: EventHotKeyID) -> OSStatus {
        guard hotKeyID.signature == Self.hotKeySignature,
              let entry = hotKeys[hotKeyID.id] else {
            return OSStatus(eventNotHandledErr)
        }
        let key = entry.key
        Task { @MainActor in
            self.onTrigger?(key)
        }
        return noErr
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandler == nil, let dispatcher = GetEventDispatcherTarget() else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var handler: EventHandlerRef?
        let status = InstallEventHandler(
            dispatcher,
            screenshotRuntimeCarbonEventHandler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handler
        )
        if status == noErr, let handler {
            eventHandler = handler
        }
    }
}

@MainActor
enum QuickLaunchBindings {
    static let rows: [[String]] = [
        (1...12).map { "F\($0)" },
        Array("1234567890").map(String.init),
        Array("QWERTYUIOP").map(String.init),
        Array("ASDFGHJKL").map(String.init),
        Array("ZXCVBNM").map(String.init),
        ["Space"],
    ]
    static let allKeyIDs: [String] = rows.flatMap { $0 }
    static let storageKey = "quickLaunch.bindings"
    static func load(defaults: UserDefaults = .standard) -> [String: QuickLaunchBinding] {
        guard let data = defaults.data(forKey: storageKey) else { return [:] }
        return (try? JSONDecoder().decode([String: QuickLaunchBinding].self, from: data)) ?? [:]
    }
    static func name(_ key: String) -> KeyboardShortcuts.Name { .init("quickLaunch." + key) }
    static let keys: [KeyboardShortcuts.Key] = [
        .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12,
        .one, .two, .three, .four, .five, .six, .seven, .eight, .nine, .zero,
        .q, .w, .e, .r, .t, .y, .u, .i, .o, .p,
        .a, .s, .d, .f, .g, .h, .j, .k, .l,
        .z, .x, .c, .v, .b, .n, .m,
        .space,
    ]
    static let legacyNames: [KeyboardShortcuts.Name] = [.showClipboard, .captureScreenshot, .translateSelectedText, .showFileShelf, .showGatewaySwitcher, .toggleTodoPanel, .addSelectedTextToTodo]
    // 无需选区或额外参数的插件入口在此登记，列表、分组、可用性和触发共用一份定义。
    struct PluginTool {
        enum Destination: Equatable { case action(String), command(String), settings(String) }
        let id: String
        let title: String
        let symbol: String
        let color: Color
        let plugin: String
        let destination: Destination
        var panelID: String?
        var detail = ""
        var shortcut = true
        var finderSelection = false

        @MainActor func available(in store: InstalledPluginStore) -> Bool {
            if case .command(let id) = destination { return store.canRunFeature(plugin, command: id) }
            return store.canRunFeature(plugin)
        }

        @MainActor @discardableResult
        func enqueueCommand(in store: InstalledPluginStore) -> Task<Void, Never>? {
            guard !finderSelection, case .command(let command) = destination,
                  let session = store.featureRuntimeID(plugin) else { return nil }
            return Task { @MainActor in
                guard !Task.isCancelled, store.featureRuntimeID(plugin) == session else {
                    AppLogger.shared.debug("[PluginFeatures] Discarded stale command before dispatch")
                    return
                }
                do {
                    _ = try await store.invokeCommandAsync(pluginID: plugin, commandID: command)
                } catch {
                    AppLogger.shared.error("[PluginFeatures] Command failed for \(plugin)")
                }
            }
        }

        @MainActor func invoke() {
            guard !finderSelection, FeaturePluginRegistry.shared.isActive(plugin) else { return }
            if id.hasPrefix(featurePrefix), !available(in: .shared) { return }
            switch destination {
            case .command:
                enqueueCommand(in: .shared)
            case .action(let action):
                _ = InstalledPluginStore.shared.performAction(forPluginID: plugin, action: action)
            case .settings(let page):
                SettingsWindowManager.shared.show(pageID: SettingsPageDescriptor.pluginPageID(pluginID: plugin, pageID: page))
            }
        }
    }

    private static let legacyTools: [PluginTool] = [
        .init(id: "appManager", title: L10n.tr("应用管理"), symbol: "square.grid.2x2.fill",
              color: .teal, plugin: OneBoardPluginID.appUninstaller, destination: .action("openApplicationManager"), panelID: "apps"),
        .init(id: "lanDrop", title: L10n.tr("扫码互传"), symbol: "qrcode.viewfinder",
              color: .green, plugin: OneBoardPluginID.fileStaging, destination: .action("openLanDrop"), panelID: "transfer"),
        .init(id: "translationPanel", title: L10n.tr("翻译面板"), symbol: "character.bubble.fill",
              color: .blue, plugin: OneBoardPluginID.screenshot, destination: .action("openTranslationPanel")),
        .init(id: "aiModels", title: L10n.tr("Agent 客户端"), symbol: "sparkles.rectangle.stack.fill",
              color: .indigo, plugin: OneBoardPluginID.aiHub, destination: .action("openModels")),
        .init(id: "aiAccounts", title: L10n.tr("供应商"), symbol: "square.stack.3d.up.fill",
              color: .blue, plugin: OneBoardPluginID.aiHub, destination: .action("openAccounts")),
        .init(id: "remoteDesktopSettings", title: L10n.tr("远程桌面设置"), symbol: "display.2",
              color: .blue, plugin: "com.oneboard.plugin.remote-desktop", destination: .settings("remoteDesktop"), panelID: "remote"),
    ]

    nonisolated static let featurePrefix = "oneboard.feature:"

    nonisolated static func validKey(_ key: String) -> Bool {
        !key.isEmpty && key.utf8.count <= 128 && key.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0)
        }
    }

    nonisolated static func featureOwner(_ id: String) -> String? {
        guard id.hasPrefix(featurePrefix) else { return nil }
        let parts = id.dropFirst(featurePrefix.count).split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, parts.allSatisfy(validKey) else { return nil }
        return parts[0]
    }

    static func resolveFeatures(_ manifests: [OneBoardPluginManifest]) -> [PluginTool] {
        var result = legacyTools
        var owners = Set<String>()
        for manifest in manifests where manifest.kind == .nativeBundle || manifest.kind == .js {
            guard let features = manifest.features, features.count <= 64,
                  validKey(manifest.id), owners.insert(manifest.id).inserted else { continue }
            let counts = Dictionary(grouping: features, by: \.id)
            for feature in features {
                let title = feature.title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard validKey(feature.id), counts[feature.id]?.count == 1, !title.isEmpty, title.count <= 80,
                      !title.contains(where: { $0.isNewline || $0 == "\t" }) else { continue }
                let selection = feature.finderSelection == true
                if selection {
                    guard manifest.permissions.contains(.filesystemSelected), feature.settingsPage == nil,
                          feature.menu != true, feature.shortcut != true else { continue }
                } else if feature.menu != true && feature.shortcut != true { continue }
                let target: PluginTool.Destination
                switch (feature.action, feature.command, feature.settingsPage) {
                case (let action?, nil, nil) where manifest.kind == .nativeBundle && validKey(action): target = .action(action)
                case (nil, let command?, nil) where manifest.kind == .js && validKey(command) &&
                    manifest.permissions.contains(.launcherCommands) && manifest.commands?.contains(where: { $0.id == command }) == true:
                    target = .command(command)
                case (nil, nil, let page?) where validKey(page) && manifest.settingsPages?.contains(where: { $0.id == page }) == true:
                    target = .settings(page)
                default: continue
                }
                // An older plugin can be reinstalled without migrating either set of user preferences.
                let old = legacyTools.firstIndex { manifest.kind == .nativeBundle && $0.plugin == manifest.id && $0.id == feature.id }
                let key = featurePrefix + manifest.id + ":" + feature.id
                var tool = PluginTool(id: key, title: title, symbol: feature.icon ?? manifest.icon ?? "puzzlepiece.extension",
                                      color: .accentColor, plugin: manifest.id, destination: target,
                                      panelID: feature.menu == true ? key : nil,
                                      detail: String(manifest.name.prefix(60)), shortcut: feature.shortcut == true,
                                      finderSelection: selection)
                if let old {
                    let original = legacyTools[old]
                    guard !selection, original.destination == target else { continue }
                    tool = PluginTool(id: original.id, title: L10n.tr(title), symbol: feature.icon ?? original.symbol,
                                      color: original.color, plugin: manifest.id, destination: target,
                                      panelID: original.panelID, detail: L10n.tr(feature.detail ?? ""))
                    result[old] = tool
                } else {
                    result.append(tool)
                }
            }
        }
        return result
    }

    struct Catalog {
        let shortcuts: [PluginTool]
        let byID: [String: PluginTool]
        let panels: [String: PluginTool]
        let extraPanels: [String]
        let finder: [PluginTool]

        init(_ entries: [PluginTool]) {
            finder = entries.filter(\.finderSelection)
            shortcuts = entries.filter(\.shortcut)
            byID = Dictionary(uniqueKeysWithValues: shortcuts.map { ($0.id, $0) })
            panels = Dictionary(uniqueKeysWithValues: entries.compactMap { tool in tool.panelID.map { ($0, tool) } })
            extraPanels = entries.compactMap(\.panelID).filter { $0.hasPrefix(featurePrefix) }
        }
    }

    static let featuresChanged = Notification.Name("OneBoardFeatureCatalogUpdated")
    @Observable @MainActor fileprivate final class FeatureState {
        var current = Catalog(legacyTools)
    }
    private static let state = FeatureState()
    static var catalog: Catalog { state.current }
    static var pluginTools: [PluginTool] { catalog.shortcuts }
    private static var pluginToolsByID: [String: PluginTool] { catalog.byID }

    private static let builtInTools: [(String, String, String)] = [
        ("clipboard", L10n.tr("剪贴板"), "doc.on.clipboard.fill"),
        ("screenshot", L10n.tr("截图"), "viewfinder"),
        ("screenshotHistory", L10n.tr("截图历史"), "clock.arrow.circlepath"),
        ("screenRecording", L10n.tr("录屏"), "record.circle.fill"),
        ("screenMemory", L10n.tr("回想"), "sparkles"),
        ("knowledgeBase", L10n.tr("个人知识库"), "brain.head.profile"),
        ("fileIndex", L10n.tr("文件索引"), "doc.text.magnifyingglass"),
        ("webArchive", L10n.tr("归档当前网页"), "doc.richtext.fill"),
        ("translate", L10n.tr("翻译"), "character.bubble.fill"),
        ("gateway", L10n.tr("网关"), "network"),
        ("networkCapture", L10n.tr("网络抓包"), "antenna.radiowaves.left.and.right"),
        ("fileProcessing", L10n.tr("文件处理"), "square.stack.3d.up.fill"),
        ("todo", L10n.tr("日程"), "calendar.badge.clock"),
        ("addTodo", L10n.tr("选文到待办"), "plus.circle.fill"),
        ("calendar", L10n.tr("日程日历"), "calendar"),
        ("status", L10n.tr("Mac 状态"), "cpu.fill"),
        ("textTools", L10n.tr("文本与开发工具"), "wrench.and.screwdriver.fill"),
        ("polish", L10n.tr("选文润色"), "wand.and.stars"),
        ("summarize", L10n.tr("选文摘要"), "text.quote"),
        ("explainError", L10n.tr("解释选中报错"), "ladybug.fill"),
        ("localIP", L10n.tr("本机 IP"), "wifi"),
        ("openPolish", L10n.tr("润色"), "wand.and.stars"),
        ("openSummarize", L10n.tr("摘要"), "text.quote"),
        ("openExplainError", L10n.tr("解释报错"), "ladybug.fill"),
        ("json", L10n.tr("JSON 格式化"), "curlybraces"),
        ("xml", L10n.tr("XML 格式化"), "chevron.left.forwardslash.chevron.right"),
        ("jwt", "JWT", "key.fill"),
        ("timestamp", L10n.tr("时间戳转换"), "clock.fill"),
        ("crypto", L10n.tr("加解密与编码"), "lock.fill"),
        ("diff", L10n.tr("文本 Diff 对比"), "arrow.left.arrow.right.square"),
        ("regex", L10n.tr("正则实时测试"), "textformat.abc"),
        ("cron", L10n.tr("Cron 表达式解析"), "clock.arrow.2.circlepath"),
        ("uuidUlid", L10n.tr("UUID / ULID"), "number.square"),
        ("qrGen", L10n.tr("二维码生成"), "qrcode"),
        ("qrScan", L10n.tr("二维码扫码"), "qrcode.viewfinder"),
        ("privacyClean", L10n.tr("脱敏与洗表"), "checkmark.shield.fill"),
        ("commandPalette", L10n.tr("快捷搜索"), "magnifyingglass"),
        ("launchpad", L10n.tr("启动台"), "square.grid.3x3.fill"),
    ]
    static var tools: [(String, String, String)] { builtInTools + pluginTools.map { ($0.id, $0.title, $0.symbol) } }

    static let captureAndHistoryIDs: [String] = ["screenshot", "screenshotHistory", "screenRecording", "clipboard", "screenMemory", "knowledgeBase", "fileIndex", "webArchive"]
    static var efficiencyAndSystemIDs: [String] { ["commandPalette", "launchpad"] + pluginTools.map(\.id) + ["translate", "todo", "addTodo", "fileProcessing", "networkCapture", "status", "gateway"] }
    static let aiAndDevIDs: [String] = ["textTools", "polish", "summarize", "explainError", "json", "xml", "jwt", "timestamp", "crypto", "diff", "regex", "cron", "uuidUlid", "qrGen", "qrScan", "privacyClean", "localIP"]
    static let hiddenAliasIDs: Set<String> = ["openPolish", "openSummarize", "openExplainError", "calendar"]

    static var toolCategories: [(title: String, ids: [String])] { [
        ("采集与历史", captureAndHistoryIDs),
        ("效率与系统", efficiencyAndSystemIDs),
        ("AI 文本与开发", aiAndDevIDs),
    ] }

    /// 内置工具 ID 到微内核插件 ID 的统一映射：用于快捷键、启动器与菜单栏一致过滤已停用模块。
    static func pluginID(forTool target: String) -> String? {
        if let tool = pluginToolsByID[target] { return tool.plugin }
        switch target {
        case "clipboard": return OneBoardPluginID.clipboard
        case "screenshot", "screenshotHistory": return OneBoardPluginID.screenshot
        case "screenRecording": return OneBoardPluginID.screenRecording
        case "screenMemory": return OneBoardPluginID.screenMemory
        case "knowledgeBase", "fileIndex", "webArchive": return OneBoardPluginID.localIntelligence
        case "translate": return OneBoardPluginID.translation
        case "textTools", "polish", "summarize", "explainError",
             "openPolish", "openSummarize", "openExplainError",
             "localIP", "json", "xml", "jwt", "timestamp", "crypto", "diff",
             "regex", "cron", "uuidUlid", "qrGen", "qrScan", "privacyClean":
            return OneBoardPluginID.textTools
        case "gateway": return OneBoardPluginID.gateway
        case "networkCapture": return OneBoardPluginID.networkCapture
        case "fileProcessing": return OneBoardPluginID.fileProcessing
        case "todo", "addTodo": return OneBoardPluginID.todo
        case "calendar": return OneBoardPluginID.calendar
        case "status": return OneBoardPluginID.systemStatus
        case "commandPalette", "launchpad": return OneBoardPluginID.launcher
        default: return nil
        }
    }

    static func isToolEnabled(_ target: String) -> Bool {
        if target.hasPrefix(featurePrefix) { return catalog.byID[target]?.available(in: .shared) == true }
        guard let pluginID = pluginID(forTool: target) else { return true }
        return FeaturePluginRegistry.shared.isActive(pluginID)
    }

    static func toolVisual(for target: String) -> (symbol: String, color: Color) {
        if let tool = pluginToolsByID[target] { return (tool.symbol, tool.color) }
        switch target {
        case "clipboard": return ("doc.on.clipboard.fill", .indigo)
        case "screenshot": return ("viewfinder", .blue)
        case "screenshotHistory": return ("clock.arrow.circlepath", .indigo)
        case "screenRecording": return ("record.circle.fill", .red)
        case "screenMemory": return ("sparkles", .blue)
        case "knowledgeBase": return ("brain.head.profile", .purple)
        case "fileIndex": return ("doc.text.magnifyingglass", .orange)
        case "webArchive": return ("doc.richtext.fill", .teal)
        case "translate": return ("character.bubble.fill", .teal)
        case "gateway": return ("network", .cyan)
        case "networkCapture": return ("antenna.radiowaves.left.and.right", .teal)
        case "fileProcessing": return ("square.stack.3d.up.fill", .blue)
        case "todo": return ("calendar.badge.clock", .green)
        case "addTodo": return ("plus.circle.fill", .mint)
        case "calendar": return ("calendar", .red)
        case "status": return ("cpu.fill", .purple)
        case "textTools": return ("wrench.and.screwdriver.fill", .blue)
        case "polish": return ("wand.and.stars", .pink)
        case "openPolish": return ("pencil.and.outline", .pink)
        case "summarize": return ("text.quote", .indigo)
        case "openSummarize": return ("doc.text.magnifyingglass", .indigo)
        case "explainError": return ("ladybug.fill", .orange)
        case "openExplainError": return ("exclamationmark.bubble.fill", .orange)
        case "localIP": return ("wifi", .teal)
        case "json": return ("curlybraces", .blue)
        case "xml": return ("chevron.left.forwardslash.chevron.right", .teal)
        case "jwt": return ("key.fill", .purple)
        case "timestamp": return ("clock.fill", .cyan)
        case "crypto": return ("lock.fill", .gray)
        case "diff": return ("arrow.left.arrow.right.square", .blue)
        case "regex": return ("textformat.abc", .purple)
        case "cron": return ("clock.arrow.2.circlepath", .orange)
        case "uuidUlid": return ("number.square", .teal)
        case "qrGen": return ("qrcode", .indigo)
        case "qrScan": return ("qrcode.viewfinder", .green)
        case "commandPalette": return ("magnifyingglass", .blue)
        case "launchpad": return ("square.grid.3x3.fill", .indigo)
        default: return ("square.grid.2x2.fill", SettingsPalette.accent)
        }
    }

    static func textToolTarget(_ target: String) -> String? {
        switch target {
        case "textTools", "json": return "json"
        case "xml": return "xml"
        case "openPolish": return "polish"
        case "openSummarize": return "summarize"
        case "openExplainError": return "explainError"
        case "jwt": return "jwt"
        case "timestamp": return "timestamp"
        case "crypto": return "crypto"
        case "diff": return "diff"
        case "regex": return "regex"
        case "cron": return "cron"
        case "uuidUlid": return "uuidUlid"
        case "qrGen": return "qrGen"
        case "qrScan": return "qrScan"
        case "privacyClean": return "privacyClean"
        case "localIP": return "ip"
        default: return nil
        }
    }

    /// 新绑定覆盖目标键位，并释放同一工具（包括旧选文别名）的旧键位。
    static func assign(_ binding: QuickLaunchBinding, to key: String,
                       in existing: [String: QuickLaunchBinding]) -> [String: QuickLaunchBinding] {
        func identity(_ target: String) -> String {
            switch target {
            case "polish", "openPolish": return "polish"
            case "summarize", "openSummarize": return "summarize"
            case "explainError", "openExplainError": return "explainError"
            default: return target
            }
        }
        var result = existing
        if binding.kind == "tool" {
            result = result.filter { $0.value.kind != "tool" || identity($0.value.target) != identity(binding.target) }
        }
        result[key] = binding
        return result
    }

    static func migrate(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: "quickLaunch.optionMigration") else { return }
        var bindings = load(defaults: defaults)
        let legacyTargets: [(KeyboardShortcuts.Name, String, String, String?)] = [
            (.showClipboard, "clipboard", L10n.tr("剪贴板"), "V"),
            (.captureScreenshot, "screenshot", L10n.tr("截图"), "A"),
            (.translateSelectedText, "translate", L10n.tr("翻译"), "T"),
            (.showGatewaySwitcher, "gateway", L10n.tr("网关"), "G"),
        ]
        let letters = rows.dropFirst().flatMap { $0 }
        for symbol in ["-", "="] {
            if let binding = bindings[symbol], let slot = letters.first(where: { bindings[$0] == nil }) {
                bindings[slot] = binding
                bindings.removeValue(forKey: symbol)
            }
        }
        for (legacy, targetID, targetTitle, preferredKey) in legacyTargets {
            guard !bindings.values.contains(where: { $0.kind == "tool" && $0.target == targetID }) else { continue }
            let oldKey = (KeyboardShortcuts.getShortcut(for: legacy) ?? legacy.defaultShortcut)?.key
            let oldLetter = oldKey.flatMap { keys.firstIndex(of: $0) }.map { allKeyIDs[$0] }
            let candidates = [oldLetter, preferredKey].compactMap { $0 } + letters
            if let slot = candidates.first(where: { bindings[$0] == nil }) {
                bindings[slot] = QuickLaunchBinding(kind: "tool", target: targetID, title: targetTitle)
            }
        }
        if let data = try? JSONEncoder().encode(bindings) { defaults.set(data, forKey: storageKey) }
        defaults.set(true, forKey: "quickLaunch.optionMigration")
    }

    static func migrateRemoveShelfShortcut(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: "quickLaunch.removeShelfShortcutV1") else { return }
        var bindings = load(defaults: defaults)
        let originalCount = bindings.count
        bindings = bindings.filter { !($0.value.kind == "tool" && $0.value.target == "shelf") }
        if bindings.count != originalCount, let data = try? JSONEncoder().encode(bindings) {
            defaults.set(data, forKey: storageKey)
        }
        defaults.set(true, forKey: "quickLaunch.removeShelfShortcutV1")
    }

    static func migrateUnbindBNDefaults(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: "quickLaunch.unbindBNDefaultsV1") else { return }
        var bindings = load(defaults: defaults)
        var changed = false
        if let b = bindings["B"], b.kind == "tool", b.target == "addTodo" {
            bindings.removeValue(forKey: "B")
            changed = true
        }
        if let n = bindings["N"], n.kind == "tool", n.target == "todo" {
            bindings.removeValue(forKey: "N")
            changed = true
        }
        if changed, let data = try? JSONEncoder().encode(bindings) {
            defaults.set(data, forKey: storageKey)
        }
        defaults.set(true, forKey: "quickLaunch.unbindBNDefaultsV1")
    }

    static func migrateUnbindTodoNumberDefaults(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: "quickLaunch.unbindTodo12DefaultsV1") else { return }
        var bindings = load(defaults: defaults)
        var changed = false
        if let one = bindings["1"], one.kind == "tool", one.target == "todo" {
            bindings.removeValue(forKey: "1")
            changed = true
        }
        if let two = bindings["2"], two.kind == "tool", two.target == "addTodo" {
            bindings.removeValue(forKey: "2")
            changed = true
        }
        if changed, let data = try? JSONEncoder().encode(bindings) {
            defaults.set(data, forKey: storageKey)
        }
        defaults.set(true, forKey: "quickLaunch.unbindTodo12DefaultsV1")
    }

    static func appDisplayInfo(for appURL: URL) -> (title: String, subtitle: String) {
        let displayName = FileManager.default.displayName(atPath: appURL.path)
        let cleanedDisplay = displayName.hasSuffix(".app")
            ? String(displayName.dropLast(4))
            : displayName
        let fileBaseName = appURL.deletingPathExtension().lastPathComponent
        let bundle = Bundle(url: appURL)
        let localizedInfo = bundle?.localizedInfoDictionary ?? [:]
        let info = bundle?.infoDictionary ?? [:]
        let bundleDisplayName = (localizedInfo["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleDisplayName"] as? String)
            ?? (localizedInfo["CFBundleName"] as? String)
            ?? (info["CFBundleName"] as? String)
        let resolvedTitle = [cleanedDisplay, bundleDisplayName, fileBaseName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? fileBaseName

        let rawDescription = ((localizedInfo["NSHumanReadableDescription"] as? String)
            ?? (info["NSHumanReadableDescription"] as? String)
            ?? (localizedInfo["CFBundleGetInfoString"] as? String)
            ?? (info["CFBundleGetInfoString"] as? String)
            ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let redundantNames = Set(
            [resolvedTitle, fileBaseName, bundleDisplayName]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        )
        let subtitle: String
        if rawDescription.isEmpty || redundantNames.contains(rawDescription.lowercased()) {
            subtitle = ""
        } else {
            subtitle = rawDescription
        }
        return (resolvedTitle, subtitle)
    }

    static func migrateScreenshotHistoryDefault(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: "quickLaunch.screenshotHistoryDefaultH") else { return }
        var bindings = load(defaults: defaults)
        if !bindings.values.contains(where: { $0.kind == "tool" && $0.target == "screenshotHistory" }),
           bindings["H"] == nil {
            bindings["H"] = QuickLaunchBinding(kind: "tool", target: "screenshotHistory", title: L10n.tr("截图历史"))
            if let data = try? JSONEncoder().encode(bindings) {
                defaults.set(data, forKey: storageKey)
            }
        }
        defaults.set(true, forKey: "quickLaunch.screenshotHistoryDefaultH")
    }

    static func migrateScreenRecordingDefault(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: "quickLaunch.screenRecordingDefaultR") else { return }
        var bindings = load(defaults: defaults)
        if !bindings.values.contains(where: { $0.kind == "tool" && $0.target == "screenRecording" }),
           bindings["R"] == nil {
            bindings["R"] = QuickLaunchBinding(kind: "tool", target: "screenRecording", title: L10n.tr("录屏"))
            if let data = try? JSONEncoder().encode(bindings) {
                defaults.set(data, forKey: storageKey)
            }
        }
        defaults.set(true, forKey: "quickLaunch.screenRecordingDefaultR")
    }

    static func shortcutLabel(forTool target: String, defaults: UserDefaults = .standard) -> String? {
        guard let match = load(defaults: defaults).first(where: { $0.value.kind == "tool" && $0.value.target == target }) else {
            return nil
        }
        let preset = QuickLaunchModifierPreset.current(defaults: defaults)
        if defaults === UserDefaults.standard, registration.inactive.contains(match.key) { return nil }
        return "\(preset.symbol)\(match.key)"
    }

    private static var localMonitor: Any?
    /// 仅在安全输入且键码、修饰键匹配后才读取绑定，避免普通输入与点击解码整份配置。
    static func localBinding(
        for event: NSEvent,
        bindings: @autoclosure () -> [String: QuickLaunchBinding],
        preset: QuickLaunchModifierPreset = QuickLaunchModifierPreset.current()
    ) -> QuickLaunchBinding? {
        guard event.type == .keyDown,
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == preset.modifierFlags,
              let index = keys.firstIndex(where: { $0.rawValue == Int(event.keyCode) }) else { return nil }
        let key = allKeyIDs[index]
        guard !registration.inactive.contains(key) else { return nil }
        return bindings()[key]
    }

    static func handleSecureInputEvent(_ event: NSEvent, in targetWindow: NSWindow? = nil, bindings: @autoclosure () -> [String: QuickLaunchBinding],
                                       perform: (QuickLaunchBinding) -> Void) -> NSEvent? {
        guard let window = targetWindow ?? event.window,
              let editor = window.firstResponder as? NSTextView,
              editor.delegate is NSSecureTextField else { return event }
        if event.type == .leftMouseDown {
            let hit = window.contentView.flatMap { $0.hitTest($0.convert(event.locationInWindow, from: nil)) }
            var current = hit
            while let view = current {
                if view is NSTextField || view is NSTextView { return event }
                current = view.superview
            }
            window.makeFirstResponder(nil)
            return event
        }
        guard let binding = localBinding(for: event, bindings: bindings()) else { return event }
        if !event.isARepeat {
            window.makeFirstResponder(nil)
            perform(binding)
        }
        return nil
    }

    private static var handlersRegistered = false
    private static var screenshotRuntimeKeys: [String] = []
    private static var screenshotRuntimeCapture: (@MainActor () -> Void)?

    static func registerScreenshotRuntime(
        keys requested: [String],
        modifiers: UInt32 = QuickLaunchModifierPreset.current().carbonModifiers,
        capture: (@MainActor () -> Void)? = nil
    ) {
        screenshotRuntimeCapture = capture
        screenshotRuntimeKeys = requested.filter { allKeyIDs.contains($0) }
        ScreenshotRuntimeHotKeyRegistry.shared.register(keys: screenshotRuntimeKeys, modifiers: modifiers) { key in
            guard QuickLaunchBindings.screenshotRuntimeKeys.contains(key) else { return }
            QuickLaunchBindings.screenshotRuntimeCapture?()
        }
    }

    static func finishScreenshotHandoff() {
        let commandPaletteEnabled = UserDefaults.standard.object(forKey: "launcher.commandPaletteEnabled") as? Bool ?? true
        let replaceSpotlight = commandPaletteEnabled
            && UserDefaults.standard.bool(forKey: "launcher.replaceSpotlight")
        for (key, binding) in load() where binding.kind != "tool" || binding.target != "screenshot" {
            let isDisabledTool = binding.kind == "tool" && !isToolEnabled(binding.target)
            let shouldSkipSpace = (key == "Space" && replaceSpotlight && binding.target == "commandPalette")
            guard !isDisabledTool, !shouldSkipSpace, !registration.inactive.contains(key) else {
                KeyboardShortcuts.disable(name(key))
                continue
            }
            KeyboardShortcuts.disable(name(key))
            KeyboardShortcuts.enable(name(key))
        }
    }

    static func migrateLauncherDefaults(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: "quickLaunch.launcherDefaultsV1") else { return }
        var bindings = load(defaults: defaults)
        var changed = false
        if bindings["Space"] == nil && !bindings.values.contains(where: { $0.kind == "tool" && $0.target == "commandPalette" }) {
            bindings["Space"] = QuickLaunchBinding(kind: "tool", target: "commandPalette", title: L10n.tr("快捷搜索"))
            changed = true
        }
        if bindings["L"] == nil && !bindings.values.contains(where: { $0.kind == "tool" && $0.target == "launchpad" }) {
            bindings["L"] = QuickLaunchBinding(kind: "tool", target: "launchpad", title: L10n.tr("启动台"))
            changed = true
        }
        if changed, let data = try? JSONEncoder().encode(bindings) {
            defaults.set(data, forKey: storageKey)
        }
        defaults.set(true, forKey: "quickLaunch.launcherDefaultsV1")
    }

    static func refreshFeatureCatalog() {
        let store = InstalledPluginStore.shared
        state.current = Catalog(resolveFeatures(store.activeFeatureManifests()).filter {
            !$0.id.hasPrefix(featurePrefix) || $0.available(in: store)
        })
        NotificationCenter.default.post(name: featuresChanged, object: nil)
    }

    final class RegistrationState: ObservableObject {
        @Published fileprivate(set) var inactive: [String] = []
    }

    static let registration = RegistrationState()

    // KeyboardShortcuts tracks requested shortcuts even if Carbon rejected them.
    // Check before replacing the old binding, including aliases on other keys.
    static func registrationIssue(for key: String, preset: QuickLaunchModifierPreset) -> String? {
        guard let index = allKeyIDs.firstIndex(of: key) else {
            return L10n.format("无法注册 %@，请重试或更换快捷键。", key)
        }
        let shortcut = KeyboardShortcuts.Shortcut(keys[index], modifiers: preset.modifierFlags)
        if KeyboardShortcuts.isEnabled(for: name(key)), KeyboardShortcuts.getShortcut(for: name(key)) == shortcut {
            return nil
        }
        if BasicInteractionHost.shared.handlesScreenshotKey(key, modifiers: preset.carbonModifiers) {
            return nil
        }
        let status = probeRegistration(code: UInt32(keys[index].rawValue), modifiers: preset.carbonModifiers)
        guard status != noErr else { return nil }
        let label = preset.symbol + key
        return status == OSStatus(eventHotKeyExistsErr)
            ? L10n.format("%@ 已被占用，请选择其他快捷键。", label)
            : L10n.format("无法注册 %@，请重试或更换快捷键。", label)
    }

    static func probeRegistration(code: UInt32, modifiers: UInt32) -> OSStatus {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(code, modifiers, EventHotKeyID(signature: 0x4F425052, id: 1),
                                         GetEventDispatcherTarget(), UInt32(kEventHotKeyExclusive), &ref)
        guard status == noErr, let ref else { return status == noErr ? OSStatus(eventHotKeyInvalidErr) : status }
        return UnregisterEventHotKey(ref)
    }

    static func register(forceScreenshotSync: Bool = false) {
        refreshFeatureCatalog()
        let preset = QuickLaunchModifierPreset.current()
        var inactive: [String] = []
        OptionHoldBindingsPanel.shared.start()
        migrate()
        migrateUnbindBNDefaults()
        migrateUnbindTodoNumberDefaults()
        migrateRemoveShelfShortcut()
        migrateLauncherDefaults()
        migrateScreenshotHistoryDefault()
        migrateScreenRecordingDefault()
        for legacy in legacyNames { KeyboardShortcuts.setShortcut(nil, for: legacy) }
        for symbol in ["-", "="] { KeyboardShortcuts.setShortcut(nil, for: name(symbol)) }
        let bindings = load()
        let commandPaletteEnabled = UserDefaults.standard.object(forKey: "launcher.commandPaletteEnabled") as? Bool ?? true
        let replaceSpotlight = commandPaletteEnabled
            && UserDefaults.standard.bool(forKey: "launcher.replaceSpotlight")
        for (index, key) in allKeyIDs.enumerated() {
            let binding = bindings[key]
            let isDisabledTool = binding?.kind == "tool" && !isToolEnabled(binding?.target ?? "")
            let shouldSkipSpace = (key == "Space" && replaceSpotlight && binding?.target == "commandPalette")
            guard binding != nil, !isDisabledTool, !shouldSkipSpace else {
                KeyboardShortcuts.setShortcut(nil, for: name(key))
                continue
            }
            guard registrationIssue(for: key, preset: preset) == nil else {
                inactive.append(key)
                KeyboardShortcuts.setShortcut(nil, for: name(key))
                continue
            }
            KeyboardShortcuts.setShortcut(.init(keys[index], modifiers: preset.modifierFlags), for: name(key))
        }
        if registration.inactive != inactive { registration.inactive = inactive }
        let screenshotEnabled = isToolEnabled("screenshot")
        let rawScreenshotKeys = bindings.filter { $0.value.kind == "tool" && $0.value.target == "screenshot" && !inactive.contains($0.key) }.map(\.key)
        if screenshotEnabled {
            if BasicInteractionHost.shared.screenshotReady { KeyboardShortcuts.disable(rawScreenshotKeys.map(name)) }
            else { KeyboardShortcuts.enable(rawScreenshotKeys.map(name)) }
            BasicInteractionHost.shared.configureScreenshotKeys(
                rawScreenshotKeys,
                modifiers: preset.carbonModifiers,
                force: forceScreenshotSync
            )
        } else {
            KeyboardShortcuts.disable(rawScreenshotKeys.map(name))
            BasicInteractionHost.shared.configureScreenshotKeys(
                [],
                modifiers: preset.carbonModifiers,
                force: true
            )
        }
        guard !handlersRegistered else { return }
        handlersRegistered = true
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .leftMouseDown]) { event in
            OptionHoldBindingsPanel.shared.observeLocalKey(event)
            if event.type == .keyUp { return event }
            return handleSecureInputEvent(event, bindings: load()) { binding in
                Task { @MainActor in run(binding) }
            }
        }
        for key in allKeyIDs {
            KeyboardShortcuts.onKeyDown(for: name(key)) {
                Task { @MainActor in
                    guard let binding = load()[key] else { return }
                    run(binding)
                }
            }
        }
    }

    static func run(_ binding: QuickLaunchBinding) {
        OptionHoldBindingsPanel.shared.shortcutTriggered()
        switch binding.kind {
        case "app", "file", "folder":
            NSWorkspace.shared.open(URL(fileURLWithPath: binding.target))
        case "web":
            if let url = URL(string: binding.target), ["https", "http"].contains(url.scheme ?? "") { NSWorkspace.shared.open(url) }
        case "shortcut":
            var url = URLComponents()
            url.scheme = "shortcuts"; url.host = "run-shortcut"
            url.queryItems = [URLQueryItem(name: "name", value: binding.target)]
            if let target = url.url { NSWorkspace.shared.open(target) }
        case "tool":
            guard isToolEnabled(binding.target) else { return }
            if let tool = pluginToolsByID[binding.target] {
                switch binding.target {
                case "appManager":
                    _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.appUninstaller, action: "toggleApplicationManager")
                case "lanDrop":
                    _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.fileStaging, action: "toggleLanDrop")
                case "translationPanel":
                    _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.screenshot, action: "toggleTranslationPanel")
                default:
                    tool.invoke()
                }
                return
            }
            if let tool = textToolTarget(binding.target) {
                _ = InstalledPluginStore.shared.performAction(
                    forPluginID: OneBoardPluginID.textTools,
                    action: "toggleFromShortcut",
                    payloadJSON: "{\"tool\":\"\(tool)\"}"
                )
                return
            }
            switch binding.target {
            case "gateway": MenuBarManager.shared.toggleGatewaySwitcherPanel()
            case "addTodo": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.todo, action: "addTodo")
            case "clipboard": MenuBarManager.shared.showClipboardAsFloatingWindow()
            case "calendar": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.calendar, action: "toggle")
            case "status": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.systemStatus, action: "toggle")
            case "todo": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.todo, action: "toggle")
            case "screenshot": BasicInteractionHost.shared.capture()
            case "screenshotHistory": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.screenshot, action: "openHistory")
            case "screenRecording": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.screenshot, action: "startScreenRecording")
            case "polish": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.textTools, action: "showSelected", payloadJSON: "{\"tool\":\"polish\"}")
            case "summarize": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.textTools, action: "showSelected", payloadJSON: "{\"tool\":\"summarize\"}")
            case "explainError": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.textTools, action: "showSelected", payloadJSON: "{\"tool\":\"explainError\"}")
            case "translate": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.screenshot, action: "translateSelectedText")
            case "screenMemory": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.screenMemory, action: "toggleWindow", payloadJSON: "{\"initialTab\":\"qa\"}")
            case "knowledgeBase": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.localIntelligence, action: "toggleWindow", payloadJSON: "{\"initialTab\":\"knowledge\"}")
            case "fileIndex": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.localIntelligence, action: "toggleWindow", payloadJSON: "{\"initialTab\":\"files\"}")
            case "webArchive": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.localIntelligence, action: "triggerArchive")
            case "networkCapture": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.networkCapture, action: "toggleFromShortcut")
            case "fileProcessing": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.fileProcessing, action: "toggleFromShortcut")
            case "commandPalette": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.launcher, action: "toggleCommandPalette")
            case "launchpad": _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.launcher, action: "toggleLaunchpad")
            default: break
            }
        default: break
        }
    }
}

/// 工具及快捷指令共用的彩色圆角图标徽章

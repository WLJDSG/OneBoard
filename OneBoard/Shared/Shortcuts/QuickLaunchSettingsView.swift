import SwiftUI
import AppKit
import Carbon.HIToolbox
import KeyboardShortcuts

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
private final class ScreenshotRuntimeHotKeyRegistry {
    static let shared = ScreenshotRuntimeHotKeyRegistry()
    private static let hotKeySignature: OSType = 0x4F425343 // "OBSC"

    private var hotKeys: [UInt32: (key: String, ref: EventHotKeyRef)] = [:]
    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?
    private var onTrigger: (@MainActor (String) -> Void)?

    private init() {}

    func register(keys: [String], onTrigger: (@MainActor (String) -> Void)?) {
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
                UInt32(optionKey),
                EventHotKeyID(signature: Self.hotKeySignature, id: id),
                GetEventDispatcherTarget(),
                0,
                &hotKeyRef
            )
            if status == noErr, let hotKeyRef {
                hotKeys[id] = (key, hotKeyRef)
            } else {
                print("[ScreenshotRuntimeHotKeyRegistry] Error registering Option+\(key): \(status)")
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
    static let tools: [(String, String, String)] = [
        ("clipboard", L10n.tr("剪贴板"), "doc.on.clipboard.fill"),
        ("screenshot", L10n.tr("截图"), "viewfinder"),
        ("screenshotHistory", L10n.tr("截图历史"), "clock.arrow.circlepath"),
        ("screenRecording", L10n.tr("录屏"), "record.circle.fill"),
        ("translate", L10n.tr("翻译"), "character.bubble.fill"),
        ("shelf", L10n.tr("暂存区"), "tray.full.fill"),
        ("gateway", L10n.tr("网关"), "network"),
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
        ("jwt", "JWT", "key.fill"),
        ("timestamp", L10n.tr("时间戳转换"), "clock.fill"),
        ("crypto", L10n.tr("加解密与编码"), "lock.fill"),
        ("commandPalette", L10n.tr("快捷搜索"), "magnifyingglass"),
        ("launchpad", L10n.tr("启动台"), "square.grid.3x3.fill"),
    ]

    static let captureAndHistoryIDs: [String] = ["screenshot", "screenshotHistory", "screenRecording", "clipboard", "shelf"]
    static let efficiencyAndSystemIDs: [String] = ["commandPalette", "launchpad", "translate", "todo", "addTodo", "calendar", "status", "gateway"]
    static let aiAndDevIDs: [String] = ["textTools", "polish", "summarize", "explainError", "json", "jwt", "timestamp", "crypto", "localIP"]
    static let hiddenAliasIDs: Set<String> = ["openPolish", "openSummarize", "openExplainError"]

    static let toolCategories: [(title: String, ids: [String])] = [
        ("采集与历史", captureAndHistoryIDs),
        ("效率与系统", efficiencyAndSystemIDs),
        ("AI 文本与开发", aiAndDevIDs),
    ]

    static func pinyinInitials(for text: String) -> String {
        let camelSpaced = text.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
        let mutable = NSMutableString(string: camelSpaced) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let latin = (mutable as String).lowercased()
        let words = latin.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return words.compactMap { $0.first.map(String.init) }.joined()
    }

    static func matchesSearchQuery(_ text: String, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        if text.localizedCaseInsensitiveContains(trimmed) { return true }
        let normalizedQuery = trimmed.lowercased().replacingOccurrences(of: " ", with: "")
        guard !normalizedQuery.isEmpty else { return true }
        return pinyinInitials(for: text).contains(normalizedQuery)
    }

    static func toolVisual(for target: String) -> (symbol: String, color: Color) {
        switch target {
        case "clipboard": return ("doc.on.clipboard.fill", .indigo)
        case "screenshot": return ("viewfinder", .blue)
        case "screenshotHistory": return ("clock.arrow.circlepath", .indigo)
        case "screenRecording": return ("record.circle.fill", .red)
        case "translate": return ("character.bubble.fill", .teal)
        case "shelf": return ("tray.full.fill", .orange)
        case "gateway": return ("network", .cyan)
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
        case "jwt": return ("key.fill", .purple)
        case "timestamp": return ("clock.fill", .cyan)
        case "crypto": return ("lock.fill", .gray)
        case "commandPalette": return ("magnifyingglass", .blue)
        case "launchpad": return ("square.grid.3x3.fill", .indigo)
        default: return ("square.grid.2x2.fill", SettingsPalette.accent)
        }
    }

    static func textToolTarget(_ target: String) -> TextTool? {
        switch target {
        case "textTools", "json": return .json
        case "openPolish": return .polish
        case "openSummarize": return .summarize
        case "openExplainError": return .explainError
        case "jwt": return .jwt
        case "timestamp": return .timestamp
        case "crypto": return .crypto
        case "localIP": return .ip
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
        let preferred = ["V", "A", "T", "D", "G"]
        let letters = rows.dropFirst().flatMap { $0 }
        for symbol in ["-", "="] {
            if let binding = bindings[symbol], let slot = letters.first(where: { bindings[$0] == nil }) {
                bindings[slot] = binding
                bindings.removeValue(forKey: symbol)
            }
        }
        for (index, legacy) in legacyNames.enumerated() {
            let target = tools[index]
            guard !bindings.values.contains(where: { $0.kind == "tool" && $0.target == target.0 }) else { continue }
            let oldKey = (KeyboardShortcuts.getShortcut(for: legacy) ?? legacy.defaultShortcut)?.key
            let oldLetter = oldKey.flatMap { keys.firstIndex(of: $0) }.map { allKeyIDs[$0] }
            let preferredKey = index < preferred.count ? preferred[index] : nil
            let candidates = [oldLetter, preferredKey].compactMap { $0 } + letters
            if let slot = candidates.first(where: { bindings[$0] == nil }) {
                bindings[slot] = QuickLaunchBinding(kind: "tool", target: target.0, title: target.1)
            }
        }
        if let data = try? JSONEncoder().encode(bindings) { defaults.set(data, forKey: storageKey) }
        defaults.set(true, forKey: "quickLaunch.optionMigration")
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
        return "⌥\(match.key)"
    }

    private static var localMonitor: Any?
    /// 安全输入会阻止 Carbon 全局热键，应用内事件仍经过此处；只消费已绑定的 Option 键。
    static func localBinding(for event: NSEvent, bindings: [String: QuickLaunchBinding]) -> QuickLaunchBinding? {
        guard event.type == .keyDown,
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .option,
              let index = keys.firstIndex(where: { $0.rawValue == Int(event.keyCode) }) else { return nil }
        return bindings[allKeyIDs[index]]
    }

    static func handleSecureInputEvent(_ event: NSEvent, in targetWindow: NSWindow? = nil, bindings: [String: QuickLaunchBinding],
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
        guard let binding = localBinding(for: event, bindings: bindings) else { return event }
        if !event.isARepeat {
            window.makeFirstResponder(nil)
            perform(binding)
        }
        return nil
    }

    private static var handlersRegistered = false
    private static var screenshotRuntimeKeys: [String] = []
    private static var screenshotRuntimeCapture: (@MainActor () -> Void)?

    static func registerScreenshotRuntime(keys requested: [String], capture: (@MainActor () -> Void)? = nil) {
        screenshotRuntimeCapture = capture
        screenshotRuntimeKeys = requested.filter { allKeyIDs.contains($0) }
        ScreenshotRuntimeHotKeyRegistry.shared.register(keys: screenshotRuntimeKeys) { key in
            guard QuickLaunchBindings.screenshotRuntimeKeys.contains(key) else { return }
            QuickLaunchBindings.screenshotRuntimeCapture?()
        }
    }

    static func finishScreenshotHandoff() {
        for (key, binding) in load() where binding.kind != "tool" || binding.target != "screenshot" {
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

    static func register(forceScreenshotSync: Bool = false) {
        defer {
            let screenshotKeys = load().filter { $0.value.kind == "tool" && $0.value.target == "screenshot" }.map(\.key)
            if BasicInteractionHost.shared.screenshotReady { KeyboardShortcuts.disable(screenshotKeys.map(name)) }
            else { KeyboardShortcuts.enable(screenshotKeys.map(name)) }
            BasicInteractionHost.shared.configureScreenshotKeys(screenshotKeys, force: forceScreenshotSync)
        }
        OptionHoldBindingsPanel.shared.start()
        migrate()
        migrateUnbindBNDefaults()
        migrateLauncherDefaults()
        migrateScreenshotHistoryDefault()
        migrateScreenRecordingDefault()
        for legacy in legacyNames { KeyboardShortcuts.setShortcut(nil, for: legacy) }
        for symbol in ["-", "="] { KeyboardShortcuts.setShortcut(nil, for: name(symbol)) }
        let bindings = load()
        let replaceSpotlight = LauncherDefaultsKeys.isFeatureEnabled(LauncherDefaultsKeys.commandPaletteEnabled)
            && UserDefaults.standard.bool(forKey: LauncherDefaultsKeys.replaceSpotlight)
        for (index, key) in allKeyIDs.enumerated() {
            let shouldSkipSpace = (key == "Space" && replaceSpotlight && bindings[key]?.target == "commandPalette")
            KeyboardShortcuts.setShortcut(
                (bindings[key] == nil || shouldSkipSpace) ? nil : .init(keys[index], modifiers: [.option]),
                for: name(key)
            )
        }
        guard !handlersRegistered else { return }
        handlersRegistered = true
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { event in
            handleSecureInputEvent(event, bindings: load()) { binding in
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
            if let tool = textToolTarget(binding.target) {
                Task { await TextToolsWindowManager.shared.showFromShortcut(tool: tool) }
                return
            }
            switch binding.target {
            case "gateway": MenuBarManager.shared.toggleGatewaySwitcherPanel()
            case "addTodo": TodoListViewModel.shared.addSelectedTextFromFrontmostApp()
            case "clipboard": MenuBarManager.shared.showClipboardAsFloatingWindow()
            case "calendar": CalendarPanelWindowManager.shared.show()
            case "status": MacStatusWindowManager.shared.card.toggle()
            case "shelf": FileStagingViewModel.shared.toggleFloatingShelf()
            case "todo": CalendarPanelWindowManager.shared.show()
            case "screenshot": BasicInteractionHost.shared.capture()
            case "screenshotHistory": ScreenshotHistoryTimelineWindowManager.shared.toggle()
            case "screenRecording": ScreenRecordingOverlayController.shared.toggleOrStart()
            case "polish": Task { await TextToolsWindowManager.shared.showSelected(tool: .polish) }
            case "summarize": Task { await TextToolsWindowManager.shared.showSelected(tool: .summarize) }
            case "explainError": Task { await TextToolsWindowManager.shared.showSelected(tool: .explainError) }
            case "translate": Task { await ScreenshotViewModel.shared.translateSelectedText() }
            case "commandPalette": LauncherCoordinator.shared.toggleCommandPalette()
            case "launchpad": LauncherCoordinator.shared.toggleLaunchpad()
            default: break
            }
        default: break
        }
    }
}

/// 工具及快捷指令共用的彩色圆角图标徽章
struct QuickLaunchToolIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.86), color],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
                .strokeBorder(.white.opacity(0.24), lineWidth: 0.75)
            Image(systemName: symbol)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .shadow(color: color.opacity(0.22), radius: 3, x: 0, y: 1.5)
        .accessibilityHidden(true)
    }
}

struct QuickLaunchSettingsView: View {
    var isHoldOverlay = false
    @State private var bindings = QuickLaunchBindings.load()
    @State private var editingKey: String?

    var body: some View {
        VStack(spacing: 10) {
            Text(isHoldOverlay ? L10n.tr("按住 Option，点击键位即可绑定") : L10n.tr("点击键位配置快捷键"))
                .font(.headline)
            Text(isHoldOverlay ? L10n.tr("按下已绑定的键位执行，面板自动关闭。") : L10n.tr("按 Option ＋ 键位执行，按住 Option 1 秒查看。"))
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                ForEach(0..<QuickLaunchBindings.rows.count, id: \.self) { row in
                    let isFunctionRow = row == 0
                    let isSpaceRow = QuickLaunchBindings.rows[row] == ["Space"]
                    HStack(spacing: 5) {
                        ForEach(QuickLaunchBindings.rows[row], id: \.self) { key in
                            keycapButton(for: key, compact: isFunctionRow)
                        }
                    }
                    .padding(.horizontal, isFunctionRow ? 0 : (isSpaceRow ? 140 : CGFloat(row - 1) * 16))
                }
            }
        }
        .padding(.vertical, 10)
        .onAppear {
            QuickLaunchBindings.migrate()
            QuickLaunchBindings.migrateLauncherDefaults()
            bindings = QuickLaunchBindings.load()
        }
        .onChange(of: editingKey) { _, next in
            if isHoldOverlay {
                OptionHoldBindingsPanel.shared.isEditingBinding = (next != nil)
            }
        }
        .sheet(isPresented: Binding(get: { editingKey != nil }, set: { if !$0 { editingKey = nil } })) {
            if let key = editingKey {
                QuickLaunchBindingSheet(
                    keyLabel: key,
                    existing: bindings[key],
                    isHoldOverlay: isHoldOverlay,
                    onBind: { newBinding in
                        bindings = QuickLaunchBindings.assign(newBinding, to: key, in: QuickLaunchBindings.load())
                        save()
                        editingKey = nil
                    },
                    onUnbind: {
                        bindings.removeValue(forKey: key)
                        save()
                        editingKey = nil
                    },
                    onCancel: { editingKey = nil }
                )
            }
        }
    }

    private func keycapButton(for key: String, compact: Bool) -> some View {
        QuickLaunchKeycapButton(
            key: key,
            binding: bindings[key],
            compact: compact,
            action: { editingKey = key }
        )
    }

    private func save() {
        if let data = try? JSONEncoder().encode(bindings) {
            UserDefaults.standard.set(data, forKey: QuickLaunchBindings.storageKey)
        }
        QuickLaunchBindings.register()
    }
}

private enum QuickLaunchTargetTab: String, CaseIterable, Identifiable {
    case all
    case tool
    case app
    case web
    case shortcut
    case file

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L10n.tr("全部")
        case .tool: return L10n.tr("工具")
        case .app: return L10n.tr("应用")
        case .web: return L10n.tr("网页")
        case .shortcut: return L10n.tr("快捷指令")
        case .file: return L10n.tr("文件")
        }
    }

    var systemImage: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .tool: return "wrench.and.screwdriver"
        case .app: return "app.badge"
        case .web: return "globe"
        case .shortcut: return "sparkles"
        case .file: return "folder"
        }
    }
}

/// 点击任意键位后直接弹出的单步绑定面板，搜索优先 + 轻量自动宽度筛选标签
private struct QuickLaunchBindingSheet: View {
    let keyLabel: String
    let existing: QuickLaunchBinding?
    let isHoldOverlay: Bool
    let onBind: (QuickLaunchBinding) -> Void
    let onUnbind: () -> Void
    let onCancel: () -> Void

    @State private var selectedTab: QuickLaunchTargetTab
    @State private var query = ""
    @State private var webDraft = QuickLaunchBinding(kind: "web")
    @State private var shortcutNames: [String] = []
    @State private var applications: [URL] = []

    init(
        keyLabel: String,
        existing: QuickLaunchBinding?,
        isHoldOverlay: Bool,
        onBind: @escaping (QuickLaunchBinding) -> Void,
        onUnbind: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.keyLabel = keyLabel
        self.existing = existing
        self.isHoldOverlay = isHoldOverlay
        self.onBind = onBind
        self.onUnbind = onUnbind
        self.onCancel = onCancel

        let initialTab: QuickLaunchTargetTab
        switch existing?.kind {
        case "tool": initialTab = .tool
        case "app": initialTab = .app
        case "web": initialTab = .web
        case "shortcut": initialTab = .shortcut
        case "file", "folder": initialTab = .file
        default: initialTab = .all
        }
        _selectedTab = State(initialValue: initialTab)
        if existing?.kind == "web", let existing {
            _webDraft = State(initialValue: existing)
        }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedQueryURL: URL? {
        guard !trimmedQuery.isEmpty,
              let url = URL(string: trimmedQuery),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = url.host,
              !host.isEmpty else { return nil }
        return url
    }

    private var filteredTools: [(String, String, String)] {
        QuickLaunchBindings.tools.filter {
            trimmedQuery.isEmpty
                || Self.matchesSearchQuery($0.1, query: trimmedQuery)
                || Self.matchesSearchQuery(Self.toolSubtitle(for: $0.0), query: trimmedQuery)
        }
    }

    private var filteredApps: [URL] {
        applications.filter {
            let rawName = $0.deletingPathExtension().lastPathComponent
            let localizedName = FileManager.default.displayName(atPath: $0.path)
            return trimmedQuery.isEmpty
                || Self.matchesSearchQuery(rawName, query: trimmedQuery)
                || Self.matchesSearchQuery(localizedName, query: trimmedQuery)
        }
    }

    private var filteredShortcuts: [String] {
        shortcutNames.filter {
            trimmedQuery.isEmpty || Self.matchesSearchQuery($0, query: trimmedQuery)
        }
    }

    static func matchesSearchQuery(_ text: String, query: String) -> Bool {
        QuickLaunchBindings.matchesSearchQuery(text, query: query)
    }

    private var currentResultCountText: String? {
        switch selectedTab {
        case .all:
            let total = filteredTools.count + filteredApps.count + filteredShortcuts.count + (normalizedQueryURL != nil ? 1 : 0)
            return L10n.format("%@ 项", String(total))
        case .tool:
            return L10n.format("%@ 项", String(filteredTools.count))
        case .app:
            return L10n.format("%@ 项", String(filteredApps.count))
        case .shortcut:
            return L10n.format("%@ 项", String(filteredShortcuts.count))
        case .web, .file:
            return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶部标题栏
            HStack(spacing: 12) {
                HStack(spacing: 3) {
                    Text("⌥")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(keyLabel)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(FeaturePalette.border, lineWidth: 1)
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("配置快捷键"))
                        .font(.system(size: 15, weight: .semibold))
                    if let existing {
                        Text(L10n.format("当前已绑定：%@", existing.displayTitle))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(L10n.tr("选择一个动作，按下快捷键立即触发"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)

                if existing != nil {
                    Button(L10n.tr("解除绑定"), role: .destructive, action: onUnbind)
                        .buttonStyle(SettingsActionStyle())
                }
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.05), in: Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.tr("取消"))
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            // 顶部固定搜索框
            searchBar
                .padding(.horizontal, 20)
                .padding(.bottom, 10)

            // 轻量自动宽度筛选标签栏
            HStack(spacing: 6) {
                ForEach(QuickLaunchTargetTab.allCases) { tab in
                    Button {
                        selectedTab = tab
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 11, weight: .medium))
                            Text(tab.title)
                        }
                    }
                    .buttonStyle(FeatureSelectionStyle(selected: selectedTab == tab, horizontalPadding: 9))
                }
                Spacer(minLength: 0)
                if let countText = currentResultCountText {
                    Text(countText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)

            Divider().opacity(0.6)

            Group {
                switch selectedTab {
                case .all:
                    allList
                case .tool:
                    toolsList
                case .app:
                    appsList
                case .shortcut:
                    shortcutsList
                case .web:
                    webForm
                case .file:
                    filePickerSection
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 18)
        }
        .frame(width: 600, height: 520)
        .background(SettingsBackdrop())
        .onAppear {
            if applications.isEmpty { applications = loadInstalledApplications() }
            loadShortcuts()
        }
        .onChange(of: query) { _, newValue in
            if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               selectedTab == .web || selectedTab == .file {
                selectedTab = .all
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(L10n.tr("搜索工具、应用、快捷指令，或输入网址…"), text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(FeaturePalette.border, lineWidth: 1)
        )
    }

    private var allList: some View {
        let visibleTools = filteredTools.filter { !QuickLaunchBindings.hiddenAliasIDs.contains($0.0) }
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        let previewApps = trimmedQuery.isEmpty ? Array(filteredApps.prefix(6)) : filteredApps
        let previewShortcuts = trimmedQuery.isEmpty ? Array(filteredShortcuts.prefix(4)) : filteredShortcuts

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let url = normalizedQueryURL {
                    let hostTitle = url.host?.replacingOccurrences(of: "www.", with: "") ?? url.absoluteString
                    let quickBinding = QuickLaunchBinding(kind: "web", target: url.absoluteString, title: hostTitle)
                    sectionHeader(L10n.tr("网页链接"))
                    HStack(spacing: 10) {
                        QuickLaunchOptionRowCard(
                            title: L10n.format("绑定网页：%@", hostTitle),
                            subtitle: url.absoluteString,
                            isSelected: existing?.kind == "web" && existing?.target == url.absoluteString,
                            icon: { QuickLaunchWebThumbnail(binding: quickBinding, size: 32) },
                            action: { onBind(quickBinding) }
                        )
                        Button(L10n.tr("自定义…")) {
                            webDraft = quickBinding
                            selectedTab = .web
                        }
                        .buttonStyle(SettingsActionStyle())
                    }
                }
                ForEach(QuickLaunchBindings.toolCategories, id: \.title) { category in
                    let groupTools = category.ids.compactMap { id in visibleTools.first(where: { $0.0 == id }) }
                    if !groupTools.isEmpty {
                        sectionHeader(L10n.tr(category.title))
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(groupTools, id: \.0) { toolRowCard($0) }
                        }
                    }
                }
                if !previewApps.isEmpty {
                    sectionHeader(
                        L10n.tr("应用"),
                        actionTitle: trimmedQuery.isEmpty && filteredApps.count > 6
                            ? L10n.format("查看全部 %@ 个 ›", String(filteredApps.count))
                            : nil,
                        action: { selectedTab = .app }
                    )
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(previewApps, id: \.path) { appRowCard($0) }
                    }
                }
                if !previewShortcuts.isEmpty {
                    sectionHeader(
                        L10n.tr("快捷指令"),
                        actionTitle: trimmedQuery.isEmpty && filteredShortcuts.count > 4
                            ? L10n.format("查看全部 %@ 个 ›", String(filteredShortcuts.count))
                            : nil,
                        action: { selectedTab = .shortcut }
                    )
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(previewShortcuts, id: \.self) { shortcutRowCard($0) }
                    }
                }
                if normalizedQueryURL == nil && visibleTools.isEmpty && filteredApps.isEmpty && filteredShortcuts.isEmpty {
                    emptySearchView
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private var toolsList: some View {
        let visibleTools = filteredTools.filter { !QuickLaunchBindings.hiddenAliasIDs.contains($0.0) }
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(QuickLaunchBindings.toolCategories, id: \.title) { category in
                    let groupTools = category.ids.compactMap { id in visibleTools.first(where: { $0.0 == id }) }
                    if !groupTools.isEmpty {
                        sectionHeader(L10n.tr(category.title))
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(groupTools, id: \.0) { tool in
                                toolRowCard(tool)
                            }
                        }
                    }
                }
                if visibleTools.isEmpty {
                    emptySearchView
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func toolRowCard(_ tool: (String, String, String)) -> some View {
        let visual = QuickLaunchBindings.toolVisual(for: tool.0)
        let isBound = existing?.kind == "tool" && existing?.target == tool.0
        return QuickLaunchOptionRowCard(
            title: tool.1,
            subtitle: Self.toolSubtitle(for: tool.0),
            isSelected: isBound,
            icon: {
                QuickLaunchToolIcon(symbol: visual.symbol, color: visual.color, size: 32)
            },
            action: {
                onBind(QuickLaunchBinding(kind: "tool", target: tool.0, title: tool.1))
            }
        )
    }

    private func appRowCard(_ appURL: URL) -> some View {
        let display = QuickLaunchBindings.appDisplayInfo(for: appURL)
        let isBound = existing?.kind == "app" && existing?.target == appURL.path
        return QuickLaunchOptionRowCard(
            title: display.title,
            subtitle: display.subtitle,
            isSelected: isBound,
            icon: {
                Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                    .resizable()
                    .frame(width: 32, height: 32)
            },
            action: {
                onBind(QuickLaunchBinding(kind: "app", target: appURL.path, title: display.title))
            }
        )
    }

    private func shortcutRowCard(_ name: String) -> some View {
        let isBound = existing?.kind == "shortcut" && existing?.target == name
        return QuickLaunchOptionRowCard(
            title: name,
            subtitle: L10n.tr("Apple 快捷指令"),
            isSelected: isBound,
            icon: {
                QuickLaunchToolIcon(symbol: "sparkles", color: .pink, size: 32)
            },
            action: {
                onBind(QuickLaunchBinding(kind: "shortcut", target: name, title: name))
            }
        )
    }

    private var appsList: some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return ScrollView {
            if filteredApps.isEmpty {
                emptySearchView
            } else {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(filteredApps, id: \.path) { appURL in
                        appRowCard(appURL)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .scrollIndicators(.hidden)
    }

    private var shortcutsList: some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return ScrollView {
            if filteredShortcuts.isEmpty {
                emptySearchView
            } else {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(filteredShortcuts, id: \.self) { name in
                        shortcutRowCard(name)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .scrollIndicators(.hidden)
    }

    private var webForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    QuickLaunchWebThumbnail(binding: webDraft, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(webDraft.displayTitle.isEmpty ? L10n.tr("打开指定网页") : webDraft.displayTitle)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        Text(webDraft.target.isEmpty ? "https://example.com" : webDraft.target)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button(webDraft.imageData == nil ? L10n.tr("选择图片…") : L10n.tr("更换图片…")) {
                        chooseWebImage()
                    }
                    .buttonStyle(SettingsActionStyle())
                    if webDraft.imageData != nil {
                        Button(L10n.tr("重置")) { webDraft.imageData = nil }
                            .buttonStyle(SettingsActionStyle())
                    }
                }
                Divider().opacity(0.5)
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.tr("显示名称")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    TextField(L10n.tr("例如：GitHub"), text: $webDraft.title)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.tr("网页地址")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    TextField("https://example.com", text: $webDraft.target)
                }
            }
            .padding(16)
            .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(FeaturePalette.border))

            Spacer()
            HStack {
                Spacer()
                Button(L10n.tr("绑定")) { onBind(webDraft) }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .disabled(!["https", "http"].contains(URL(string: webDraft.target)?.scheme ?? ""))
            }
        }
        .textFieldStyle(.roundedBorder)
    }

    private var filePickerSection: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                QuickLaunchOptionRowCard(
                    title: L10n.tr("选择文件…"),
                    subtitle: L10n.tr("快速打开文档、脚本或任意文件"),
                    isSelected: existing?.kind == "file",
                    icon: { QuickLaunchToolIcon(symbol: "doc.fill", color: .blue, size: 36) },
                    action: { chooseFile(kind: "file") }
                )
                QuickLaunchOptionRowCard(
                    title: L10n.tr("选择文件夹…"),
                    subtitle: L10n.tr("在 Finder 中快速打开常用目录"),
                    isSelected: existing?.kind == "folder",
                    icon: { QuickLaunchToolIcon(symbol: "folder.fill", color: .cyan, size: 36) },
                    action: { chooseFile(kind: "folder") }
                )
            }
            Spacer()
        }
    }

    private func sectionHeader(_ title: String, actionTitle: String? = nil, action: (() -> Void)? = nil) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(FeaturePalette.accent)
            }
        }
        .padding(.horizontal, 2)
    }

    private var emptySearchView: some View {
        VStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20))
                .foregroundStyle(.tertiary)
            Text(L10n.tr("没有匹配的结果"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private static func toolSubtitle(for target: String) -> String {
        switch target {
        case "clipboard": return L10n.tr("查看与粘贴剪贴板历史")
        case "screenshot": return L10n.tr("区域截图与标注")
        case "screenshotHistory": return L10n.tr("浏览与回看历史截图和录屏")
        case "screenRecording": return L10n.tr("框选屏幕区域并录制视频")
        case "translate": return L10n.tr("即时翻译当前选中文字")
        case "shelf": return L10n.tr("展开或收起文件暂存区")
        case "gateway": return L10n.tr("快速切换网络网关配置")
        case "todo": return L10n.tr("打开日程面板")
        case "addTodo": return L10n.tr("把当前选中文字加入待办")
        case "calendar": return L10n.tr("打开日程面板")
        case "status": return L10n.tr("查看系统监控与设备电量")
        case "textTools": return L10n.tr("打开文本与开发工具箱")
        case "polish": return L10n.tr("AI 润色当前选中文字")
        case "summarize": return L10n.tr("AI 总结当前选中内容")
        case "explainError": return L10n.tr("AI 解释选中报错或截图")
        case "localIP": return L10n.tr("查看本机局域网与公网 IP")
        case "openPolish": return L10n.tr("打开文本润色工具页")
        case "openSummarize": return L10n.tr("打开文本摘要工具页")
        case "openExplainError": return L10n.tr("打开报错解释工具页")
        case "json": return L10n.tr("格式化与校验 JSON")
        case "jwt": return L10n.tr("解码与验证 JWT 令牌")
        case "timestamp": return L10n.tr("日期与 Unix 时间戳互转")
        case "crypto": return L10n.tr("哈希、编解码与对称/非对称加密")
        default: return ""
        }
    }

    private func chooseFile(kind: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = kind == "folder"
        panel.canChooseFiles = kind == "file"
        panel.allowsMultipleSelection = false
        let apply: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            onBind(QuickLaunchBinding(kind: kind, target: url.path, title: url.deletingPathExtension().lastPathComponent))
        }
        if isHoldOverlay { OptionHoldBindingsPanel.shared.chooseFile(panel, completion: apply) }
        else { apply(panel.runModal()) }
    }

    private func chooseWebImage() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedFileTypes = ["png", "jpg", "jpeg", "heic", "webp"]
        let apply: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            webDraft.imageData = try? Data(contentsOf: url)
        }
        if isHoldOverlay { OptionHoldBindingsPanel.shared.chooseFile(panel, completion: apply) }
        else { apply(panel.runModal()) }
    }

    private func loadShortcuts() {
        Task {
            let names = await Task.detached(priority: .userInitiated) { () -> [String] in
                let process = Process()
                let pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                process.arguments = ["list"]
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                do { try process.run(); process.waitUntilExit() } catch { return [] }
                guard process.terminationStatus == 0 else { return [] }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                return String(data: data, encoding: .utf8)?
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty } ?? []
            }.value
            shortcutNames = names
        }
    }

    private func loadInstalledApplications() -> [URL] {
        let roots = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
        ]
        var result: [URL] = []
        for root in roots {
            let contents = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            result.append(contentsOf: contents.filter { $0.pathExtension.lowercased() == "app" })
        }
        return result.sorted { $0.lastPathComponent.localizedCompare($1.lastPathComponent) == .orderedAscending }
    }
}

private struct QuickLaunchOptionRowCard<Icon: View>: View {
    let title: String
    let subtitle: String
    let isSelected: Bool
    @ViewBuilder let icon: () -> Icon
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                icon()
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(SettingsPalette.accent)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected
                    ? SettingsPalette.accent.opacity(hovered ? 0.14 : 0.09)
                    : (hovered ? FeaturePalette.surface : FeaturePalette.surface.opacity(0.65)),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? SettingsPalette.accent.opacity(0.45)
                            : (hovered ? SettingsPalette.accent.opacity(0.28) : FeaturePalette.border),
                        lineWidth: 1
                    )
            )
            .scaleEffect(hovered && !reduceMotion ? 1.01 : 1)
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }
}

private struct QuickLaunchKeycapButton: View {
    let key: String
    let binding: QuickLaunchBinding?
    let compact: Bool
    let action: () -> Void

    @AppStorage(LauncherDefaultsKeys.replaceSpotlight) private var replaceSpotlight = false
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shortcutDisplay: String {
        if key == "Space", replaceSpotlight, binding?.target == "commandPalette" {
            return "⌘Space"
        }
        return "⌥" + key
    }

    var body: some View {
        Button(action: action) {
            Group {
                if let binding {
                    if key == "Space" {
                        HStack(spacing: 8) {
                            keyBindingIcon(binding, size: 22)
                            Text(shortcutDisplay)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(binding.displayTitle)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                        }
                    } else {
                        VStack(spacing: compact ? 3 : 5) {
                            keyBindingIcon(binding, size: compact ? 22 : 30)
                            if !compact {
                                Text(shortcutDisplay)
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            Text(binding.displayTitle)
                                .font(.system(size: compact ? 8.5 : 9.5, weight: .medium))
                                .lineLimit(1)
                        }
                    }
                } else {
                    Text(key)
                        .font(.system(size: compact ? 13 : (key == "Space" ? 14 : 18), weight: .semibold))
                        .foregroundStyle(.primary)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: compact ? 60 : (key == "Space" ? 48 : 76))
            .background(
                binding == nil
                    ? Color.primary.opacity(hovered ? 0.065 : 0.03)
                    : SettingsPalette.accent.opacity(hovered ? 0.16 : 0.1),
                in: RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous)
                    .stroke(
                        binding == nil
                            ? Color.primary.opacity(hovered ? 0.18 : 0.08)
                            : SettingsPalette.accent.opacity(hovered ? 0.48 : 0.28)
                    )
            )
            .scaleEffect(hovered && !reduceMotion ? 1.02 : 1)
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }

    @ViewBuilder
    private func keyBindingIcon(_ binding: QuickLaunchBinding, size: CGFloat) -> some View {
        if ["app", "file", "folder"].contains(binding.kind) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: binding.target))
                .resizable()
                .frame(width: size, height: size)
        } else if binding.kind == "web" {
            QuickLaunchWebThumbnail(binding: binding, size: size)
        } else if binding.kind == "shortcut" {
            QuickLaunchToolIcon(symbol: "sparkles", color: .pink, size: size)
        } else {
            let visual = QuickLaunchBindings.toolVisual(for: binding.target)
            QuickLaunchToolIcon(symbol: visual.symbol, color: visual.color, size: size)
        }
    }
}

private struct QuickLaunchWebThumbnail: View {
    let binding: QuickLaunchBinding
    var size: CGFloat = 30

    var body: some View {
        if let data = binding.imageData, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        } else {
            let host = URL(string: binding.target)?.host?.replacingOccurrences(of: "www.", with: "") ?? binding.target
            let name = host.split(separator: ".").first.map(String.init) ?? "WEB"
            Text(String(name.prefix(2)).uppercased())
                .font(.system(size: max(8, size * 0.34), weight: .bold))
                .frame(width: size, height: size)
                .foregroundStyle(.white)
                .background(SettingsPalette.accent, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        }
    }
}

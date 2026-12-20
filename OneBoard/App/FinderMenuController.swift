import AppKit
import OneBoardCore

/// Intercept verified Finder content clicks before the native menu opens. Observe only explicit command replays.
@MainActor
final class FinderMenuController: NSObject {
    static let shared = FinderMenuController()
    static func isAlternate(previous: String, title: String, identifier: String) -> Bool {
        switch identifier {
        case "cmdArchiveWithOptions:": return previous == title
        case "cmdShowInspector:": return FinderMenuPolicy.category(previous) == "显示简介"
        case "cmdCopyAsPathname:": return FinderMenuPolicy.category(previous) == "拷贝"
        case "cmdSlideshow:": return FinderMenuPolicy.category(previous) == "快速查看"
        default: return false
        }
    }

    #if ONEBOARD_MAC_APP_STORE
    // Finder integration requires an independently provisioned extension.
    static var showsHidden: Bool { false }
    func configure(_ provider: FinderServices? = nil) {}
    func stop() {}
    #else
    private weak var services: FinderServices?
    private var observer: AXObserver?
    private var finder: NSRunningApplication?
    private var mouse: CFMachPort?
    private var source: CFRunLoopSource?
    private var held: CGEvent?
    private var launch: NSObjectProtocol?
    private var active: NSMenu?
    private var replay: Replay?
    private var paths: [[FinderNativeEntry]] = []
    private var presenting: Snapshot?
    private let visibilityQueue = ResourceManager.BoundedTaskScheduler(capacity: 1)
    private var remainingItems = 0
    private var policy = FinderMenuPolicy()
    private static let finderID = "com.apple.finder"
    private static let marker: Int64 = 0x4f424d454e55
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private struct Snapshot {
        let point: CGPoint
        let popup: NSPoint
        let entries: [FinderNativeEntry]
        let background: Bool
        let window: FinderAX?
        let owner: FinderAX?
        let selection: [FinderAX]
        var context: FinderMenuContext?
    }
    private struct Replay {
        let snapshot: Snapshot
        let path: [FinderNativeEntry]
        let until: TimeInterval
    }

    func configure(_ provider: FinderServices? = nil) {
        if let provider { services = provider }
        policy = .load()
        guard policy.enabled, AXIsProcessTrusted(),
              FeaturePluginRegistry.shared.isActive(OneBoardPluginID.finderEnhancements) else {
            stop()
            return
        }
        if launch == nil {
            launch = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == "com.apple.finder" else { return }
                MainActor.assumeIsolated { self?.attach(app) }
            }
        }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.finderID).first { attach(app) }
    }

    private func detach() {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let mouse { CFMachPortInvalidate(mouse) }
        source = nil
        held = nil
        mouse = nil
        observer = nil
        finder = nil
        active?.cancelTracking()
        replay = nil
    }

    func stop() {
        if let launch { NSWorkspace.shared.notificationCenter.removeObserver(launch) }
        launch = nil
        detach()
        FinderMenuCatalog.shared.clear()
    }

    private func attach(_ app: NSRunningApplication) {
        if finder?.processIdentifier == app.processIdentifier, mouse != nil { return }
        detach()
        finder = app
        Self.pendingVisibility = nil
        let pid = app.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.15)
        var token: AXObserver?
        let status = AXObserverCreate(pid, { _, element, _, _ in
            MainActor.assumeIsolated { FinderMenuController.shared.opened(FinderAX(element)) }
        }, &token)
        if status == .success, let token {
            let registration = AXObserverAddNotification(token, root, kAXMenuOpenedNotification as CFString, nil)
            if registration == .success {
                observer = token
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(token), .commonModes)
            }
        }
        let mask = [CGEventType.rightMouseDown, .rightMouseDragged, .rightMouseUp].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { proxy, type, event, _ in
                MainActor.assumeIsolated {
                    FinderMenuController.shared.filter(proxy, type, event) ? Unmanaged.passUnretained(event) : nil
                }
            }, userInfo: nil), let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            AppLogger.app.error("[FinderMenu] right-click filter unavailable")
            return
        }
        self.mouse = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private func filter(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            held = nil
            if type == .tapDisabledByTimeout, AXIsProcessTrusted(), let mouse { CGEvent.tapEnable(tap: mouse, enable: true) }
            else { detach() }
            return true
        }
        guard event.getIntegerValueField(.eventSourceUserData) != Self.marker else { return true }
        if type == .rightMouseDown {
            if let replay, now > replay.until { self.replay = nil }
            held = nil
            guard active == nil, replay == nil, !event.flags.contains(.maskCommand),
                  let finder, finder.isActive else { return true }
            // Check the actual window under the pointer, including floating windows of other apps.
            let system = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(system, 0.04)
            var pid: pid_t = 0
            guard let hit = FinderAX(system).hit(event.location),
                  AXUIElementGetPid(hit.ref, &pid) == .success, pid == finder.processIdentifier else { return true }
            held = event.copy()
            return held == nil
        }
        guard let down = held else { return true }
        held = nil
        guard type == .rightMouseUp, !event.flags.contains(.maskCommand),
              let up = event.copy(), let finder, finder.isActive else {
            down.tapPostEvent(proxy)
            return true
        }
        // Never build NSMenu or walk the selection inside the event tap.
        DispatchQueue.main.async { [weak self] in
            guard finder.isActive else { return }
            if self?.presentClick(down.location) == true { return }
            AppLogger.app.debug("[FinderMenu] native fallback")
            for original in [down, up] {
                original.setIntegerValueField(.eventSourceUserData, value: Self.marker)
                original.post(tap: .cghidEventTap)
            }
        }
        return false
    }

    private func presentClick(_ point: CGPoint) -> Bool {
        guard active == nil, replay == nil, policy.enabled, let root = application,
              let hit = root.hit(point), let target = root.contentTarget(hit) else { return false }
        let scene = FinderScene(target.context)
        let entries = FinderNativeEntry.templates(scene, owner: target.owner)
        let popup = NSPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
        let snapshot = Snapshot(point: point, popup: popup,
                                entries: entries, background: scene == .background, window: target.window,
                                owner: target.owner, selection: target.rows)
        show(snapshot, context: target.context)
        return true
    }

    private var application: FinderAX? {
        guard let finder, !finder.isTerminated else { return nil }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.15)
        return FinderAX(app)
    }

    private func locate(_ app: FinderAX, point: CGPoint) -> FinderAX? {
        if let menu = app.element("AXFocusedUIElement")?.menu() { return menu }
        for delta in [CGFloat(12), -12] {
            if let result = app.hit(CGPoint(x: point.x + delta, y: point.y + delta))?.menu() { return result }
        }
        if let menu = app.list(limit: 16).first(where: { $0.role == "AXMenu" }) { return menu }
        return app.element("AXFocusedWindow")?.list(limit: 24).first(where: { $0.role == "AXMenu" })
    }

    private func opened(_ candidate: FinderAX) {
        guard let replay, let root = application, now <= replay.until,
              let menu = candidate.menu(), let owner = menu.parent,
              ["AXList", "AXOutline", "AXScrollArea", "AXGroup", "AXTable", "AXBrowser", "AXGrid",
               "AXImage", "AXRow", "AXWindow"].contains(owner.role) else { return }
        self.replay = nil
        DispatchQueue.main.async { [weak self] in
            guard let self, self.finder?.isActive == true else { return }
            self.forward(replay, menu: menu, app: root)
        }
    }

    private func show(_ original: Snapshot, context: FinderMenuContext) {
        var snapshot = original
        snapshot.context = context
        let scene = FinderScene(context)
        let settings = FinderContextMenuSettings.load()
        let tools = services?.actionsMenu(context, settings: settings)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let choices = populate(menu, entries: snapshot.entries, tools: tools, scene: scene, policy: policy)
        FinderMenuCatalog.shared.record(choices, scene: scene)
        if let item = menu.items.first(where: { $0.title == L10n.tr("打开方式") }),
           context.selectedItemURLs.count == 1, let file = context.selectedItemURLs.first {
            let apps = NSWorkspace.shared.urlsForApplications(toOpen: file)
            if !apps.isEmpty {
                let submenu = NSMenu()
                for app in apps.prefix(48) {
                    let option = submenu.addItem(withTitle: app.deletingPathExtension().lastPathComponent,
                                                 action: #selector(openWith(_:)), keyEquivalent: "")
                    option.target = self
                    option.representedObject = app
                }
                item.submenu = submenu
            }
        }
        let systemCount = menu.numberOfItems
        if snapshot.background, context.directoryURL == nil, settings.masterEnabled,
           let owner = snapshot.owner, SystemCapabilityViewModel.shared.finderExtensionEnabled {
            appendExtensionActions(to: menu, owner: owner, settings: settings)
        }
        if let tools {
            separate(menu)
            for item in tools.items { tools.removeItem(item); menu.addItem(item) }
        }
        if policy.shows(FinderMenuPolicy.selectionID, in: scene), !context.selectedItemURLs.isEmpty, context.selectedItemURLs.allSatisfy({ !$0.lastPathComponent.hasPrefix(".") }) {
            let parent = menu.addItem(withTitle: L10n.tr("所选项目可见性"), action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for (index, label) in [L10n.tr("隐藏所选项目"), L10n.tr("取消隐藏所选项目")].enumerated() {
                let option = submenu.addItem(withTitle: label, action: #selector(setVisibility(_:)), keyEquivalent: "")
                option.tag = index
                option.target = self
            }
            parent.submenu = submenu
            if settings.showIcons { parent.image = NSImage(systemSymbolName: "eye.square", accessibilityDescription: nil) }
        }
        if policy.shows(FinderMenuPolicy.visibilityID, in: scene) {
            let title = Self.showsHidden ? L10n.tr("不显示隐藏文件") : L10n.tr("显示隐藏文件")
            let item = menu.addItem(withTitle: title, action: #selector(toggleVisibility), keyEquivalent: "")
            item.target = self
            if settings.showIcons { item.image = NSImage(systemSymbolName: Self.showsHidden ? "eye.slash" : "eye", accessibilityDescription: nil) }
        }
        separate(menu)
        let fallback = menu.addItem(withTitle: L10n.tr("访达原菜单…"), action: #selector(originalMenu), keyEquivalent: "")
        fallback.target = self
        presenting = snapshot
        active = menu
        defer { active = nil; presenting = nil; paths.removeAll() }
        AppLogger.app.debug("[FinderMenu] scene=\(scene.rawValue, privacy: .public) native=\(systemCount, privacy: .public) actions=\(menu.numberOfItems - systemCount - 2, privacy: .public)")
        let selected = menu.popUp(positioning: nil, at: snapshot.popup, in: nil)
        if !selected, NSApp.isActive { finder?.activate() }
        AppLogger.app.debug("[FinderMenu] picked=\(selected, privacy: .public)")
    }

    // Icon views may omit AXDocument. Resolve these commands against Finder Sync's
    // actual target only when chosen. Do not invent a path from a visible filename.
    private func appendExtensionActions(to menu: NSMenu, owner: FinderAX, settings: FinderContextMenuSettings) {
        func entry(_ title: String, children: [FinderNativeEntry] = []) -> FinderNativeEntry {
            .init(descriptor: .init(title: title, identifier: "executePlugInCommand:", enabled: true,
                                    checked: false, submenu: nil, role: "FinderExtensionTemplate"),
                  element: owner, children: children)
        }
        var actions = settings.actionOrder.compactMap { kind -> FinderNativeEntry? in
            switch kind {
            case .terminal where settings.terminalEnabled:
                return entry(settings.preferredTerminal == .terminal ? "在当前路径打开终端" : "在 \(settings.preferredTerminal.displayName) 中打开")
            case .copyPath where settings.copyPathEnabled:
                return entry("复制当前目录路径")
            case .newFile where settings.newFileEnabled:
                let types = settings.enabledFileTypes.compactMap(FinderFileKind.init(rawValue:))
                return types.isEmpty ? nil : entry("新建文件", children: types.map { entry($0.title) })
            default: return nil
            }
        }
        guard !actions.isEmpty else { return }
        separate(menu)
        if settings.grouped { actions = [entry("OneBoard", children: actions)] }
        for action in actions {
            append(action, to: menu, parents: [])
            if settings.showIcons {
                let symbol: String
                switch action.descriptor.title {
                case "OneBoard": symbol = "square.stack.3d.up"
                case "复制当前目录路径": symbol = "link"
                case "新建文件": symbol = "plus.square"
                default: symbol = "terminal"
                }
                menu.items.last?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            }
        }
    }

    func populate(_ menu: NSMenu, entries: [FinderNativeEntry], tools: NSMenu?,
                  scene: FinderScene, policy: FinderMenuPolicy) -> [FinderMenuChoice] {
        remainingItems = 384
        paths.removeAll()
        var choices = [FinderMenuChoice]()
        for entry in entries {
            let info = entry.descriptor
            if info.separator { separate(menu); continue }
            if isOurItem(entry, tools: tools) { continue }
            let choice = entry.choice
            let nativeTool = tools == nil && info.identifier == "executePlugInCommand:" &&
                ["在当前路径打开终端", "复制当前目录路径", "新建文件", "OneBoard"].contains(info.title)
            if !nativeTool && !choice.label.isEmpty { choices.append(choice) }
            guard policy.shows(choice.id, in: scene) else { continue }
            append(entry, to: menu, parents: [])
        }
        if menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.numberOfItems - 1) }
        return choices
    }

    private func separate(_ menu: NSMenu) {
        if let last = menu.items.last, !last.isSeparatorItem { menu.addItem(.separator()) }
    }

    private func isOurItem(_ entry: FinderNativeEntry, tools: NSMenu?) -> Bool {
        let info = entry.descriptor
        if entry.isService { return true }
        guard info.identifier == "executePlugInCommand:" || info.identifier.isEmpty else { return false }
        return tools?.items.contains(where: { $0.title == info.title }) == true
    }

    private func append(_ entry: FinderNativeEntry, to menu: NSMenu, parents: [FinderNativeEntry]) {
        let info = entry.descriptor
        guard remainingItems > 0 else { return }
        remainingItems -= 1
        if info.separator { separate(menu); return }
        let path = parents + [entry]
        let name = info.role.hasPrefix("FinderTemplate") ? L10n.tr(info.title) : (info.title.isEmpty ? L10n.tr("访达原菜单…") : info.title)
        let item = menu.addItem(withTitle: name, action: #selector(runOriginal(_:)), keyEquivalent: "")
        item.target = self
        if let previous = menu.items.dropLast().last, !previous.isSeparatorItem,
           Self.isAlternate(previous: previous.title, title: name, identifier: info.identifier) {
            item.isAlternate = true
            item.keyEquivalentModifierMask = [.option]
            if info.identifier == "cmdArchiveWithOptions:" { item.title = name + "…" }
        }
        item.tag = paths.count
        paths.append(path)
        item.isEnabled = info.enabled
        item.state = info.checked ? .on : .off
        if !entry.children.isEmpty {
            let entries = entry.children
            let submenu = NSMenu(title: name)
            submenu.autoenablesItems = false
            for sub in entries where !sub.isService { append(sub, to: submenu, parents: path) }
            if submenu.numberOfItems > 0 { item.submenu = submenu }
        }
    }

    @objc private func openWith(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? URL, let files = presenting?.context?.selectedItemURLs,
              files.count == 1 else { return }
        NSWorkspace.shared.open(files, withApplicationAt: app, configuration: .init()) { _, error in
            if error != nil { DispatchQueue.main.async { NSSound.beep() } }
        }
    }

    @objc private func originalMenu() {
        if let presenting { restore(presenting, path: []) }
    }

    @objc private func runOriginal(_ sender: NSMenuItem) {
        guard let presenting, paths.indices.contains(sender.tag) else { return }
        let path = paths[sender.tag]
        let kind = path.first.flatMap { FinderMenuPolicy.category($0.descriptor.title) } ?? "other"
        AppLogger.app.debug("[FinderMenu] action=\(kind, privacy: .public) depth=\(path.count, privacy: .public)")
        // Finder can discard the contextual menu as soon as its service publishes the selection.
        // Opening one folder has a complete, immutable target even when AX exposes no selection rows.
        if path.count == 1, let entry = path.first, entry.descriptor.enabled,
           entry.descriptor.identifier == "cmdOpenInNewWindow:",
           let selection = presenting.context?.selectedItemURLs, selection.count == 1,
           let folder = selection.first, folder.hasDirectoryPath, folder.pathExtension.lowercased() != "app",
           let finderURL = finder?.bundleURL {
            NSWorkspace.shared.open([folder], withApplicationAt: finderURL, configuration: .init()) { _, error in
                if error != nil {
                    DispatchQueue.main.async { NSSound.beep() }
                }
            }
            return
        }
        restore(presenting, path: path)
    }

    private func inFinder(_ perform: @escaping (NSRunningApplication) -> Void) {
        guard let finder, !finder.isTerminated else { return }
        DispatchQueue.main.async {
            finder.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                guard finder.isActive, AXIsProcessTrusted() else { return }
                perform(finder)
            }
        }
    }

    private func restore(_ snapshot: Snapshot, path: [FinderNativeEntry]) {
        inFinder { [weak self] finder in
            guard let self, let app = self.application else { return }
            let stable = snapshot.owner?.stillSelects(snapshot.selection) == true
            let sameWindow = snapshot.window.map { app.element("AXFocusedWindow")?.matches($0) == true } ?? true
            AppLogger.app.debug("[FinderMenu] stable=\(stable, privacy: .public) window=\(sameWindow, privacy: .public)")
            guard sameWindow else { return }
            if path.count == 1, let command = path.first, command.descriptor.submenu == nil,
               command.descriptor.role != "FinderExtensionTemplate",
               stable, !["paste:", "cmdPasteExactly:", "cmdSetLabel:"].contains(command.descriptor.identifier),
               app.pressBarCommand(command.descriptor, stillValid: {
                   finder.isActive && snapshot.owner?.stillSelects(snapshot.selection) == true &&
                       (snapshot.window.map { app.element("AXFocusedWindow")?.matches($0) == true } ?? true)
               }) {
                AppLogger.app.debug("[FinderMenu] forwarded menu bar command")
                return
            }
            if stable, path.count == 1, let command = path.first,
               ["cmdOpenInNewTab:", "cmdRename:"].contains(command.descriptor.identifier),
               let group = app.fileGroup, let owner = snapshot.owner,
               owner.stillSelects(snapshot.selection) {
                // Finder creates the menu items on the next event loop turn. Opening a
                // group synchronously can time out even though its menu is about to appear.
                _ = group.perform("AXPress")
                self.pickFileCommand(command, group: group, snapshot: snapshot, finder: finder)
                return
            }
            let replay = Replay(snapshot: snapshot, path: path, until: self.now + 0.85)
            self.replay = replay
            self.reopen(replay, app: app, finder: finder)
        }
    }

    private func pickFileCommand(_ command: FinderNativeEntry, group: FinderAX,
                                 snapshot: Snapshot, finder: NSRunningApplication) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            let menu = group.list(limit: 1).first
            guard let self, let app = self.application, finder.isActive,
                  snapshot.owner?.stillSelects(snapshot.selection) == true,
                  snapshot.window.map({ app.element("AXFocusedWindow")?.matches($0) == true }) ?? true,
                  let menu, let entries = FinderNativeEntry.entries(menu) else {
                _ = menu?.perform("AXCancel")
                _ = group.perform("AXCancel")
                return
            }
            let matches = entries.filter {
                $0.descriptor.title == command.descriptor.title && $0.descriptor.enabled && $0.descriptor.submenu == nil
            }
            if matches.count == 1, let item = matches.first, item.element.perform("AXPress") {
                AppLogger.app.debug("[FinderMenu] selected File menu command")
                return
            }
            _ = menu.perform("AXCancel")
            _ = group.perform("AXCancel")
            AppLogger.app.debug("[FinderMenu] File menu matches=\(matches.count, privacy: .public)")
        }
    }

    private func reopen(_ request: Replay, app: FinderAX, finder: NSRunningApplication, retry: Bool = true) {
        guard replay?.until == request.until else { return }
        let snapshot = request.snapshot
        guard finder.isActive, now < request.until,
              snapshot.window.map({ app.element("AXFocusedWindow")?.matches($0) == true }) ?? true else {
            replay = nil
            return
        }
        let system = FinderAX(AXUIElementCreateSystemWide())
        let stable = snapshot.owner?.stillSelects(snapshot.selection) == true
        var points = [snapshot.point]
        if stable, let center = snapshot.selection.first?.center { points.append(center) }
        // The pointer can move while the popup is open. A Finder PID alone is not
        // enough: require the original selected row/icon or the same container.
        let verified = points.first { point in
            var pid: pid_t = 0
            guard let hit = system.hit(point), AXUIElementGetPid(hit.ref, &pid) == .success,
                  pid == finder.processIdentifier else { return false }
            let chain = hit.ancestors()
            if !snapshot.background && !stable { return false }
            if stable { return chain.contains { node in snapshot.selection.contains { node.matches($0) } } }
            guard let owner = snapshot.owner, chain.contains(where: { owner.matches($0) }) else { return false }
            return !snapshot.background || !chain.contains { ["AXRow", "AXImage", "AXCell"].contains($0.role) }
        }
        if let verified {
            for type in [CGEventType.rightMouseDown, .rightMouseUp] {
                guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: verified, mouseButton: .right) else { break }
                event.setIntegerValueField(.eventSourceUserData, value: Self.marker)
                event.flags = []
                event.post(tap: .cghidEventTap)
            }
        } else if retry {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
                self?.reopen(request, app: app, finder: finder, retry: false)
            }
            return
        } else if !stable || snapshot.selection.first?.perform("AXShowMenu") != true {
            replay = nil
            AppLogger.app.debug("[FinderMenu] no verified Finder hit")
            NSSound.beep()
            return
        }
        for delay in [0.08, 0.2, 0.45] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.replay?.until == request.until else { return }
                if let menu = self.locate(app, point: verified ?? snapshot.point) {
                    self.replay = nil
                    self.forward(request, menu: menu, app: app)
                } else if delay > 0.4 {
                    self.replay = nil
                    AppLogger.app.debug("[FinderMenu] no restored menu")
                }
            }
        }
    }

    /// A stale label, changed selection, missing lazy submenu or ambiguous command leaves the original open.
    private func forward(_ request: Replay, menu: FinderAX, app: FinderAX) {
        guard !request.path.isEmpty, now <= request.until, finder?.isActive == true,
              request.snapshot.window.map({ app.element("AXFocusedWindow")?.matches($0) == true }) ?? true,
              let original = request.snapshot.context,
              let entries = FinderNativeEntry.entries(menu) else { return }
        let stable = request.snapshot.owner?.stillSelects(request.snapshot.selection) == true
        if request.snapshot.background && !entries.contains(where: \.isBackgroundMarker) { return }
        if request.snapshot.background && original.directoryURL == nil {
            guard let window = request.snapshot.window, let owner = request.snapshot.owner,
                  menu.parent?.ancestors().contains(where: { $0.matches(owner) }) == true,
                  app.element("AXFocusedWindow")?.matches(window) == true,
                  entries.contains(where: \.isBackgroundMarker), !entries.contains(where: \.isSelectionMarker)
            else { return }
        } else if !stable {
            guard let current = app.selection(background: request.snapshot.background, owner: menu.parent),
                  current.copyTargetURLs.map(\.path).sorted() == original.copyTargetURLs.map(\.path).sorted() else {
                AppLogger.app.debug("[FinderMenu] original retained, selection unavailable")
                return
            }
        }
        var current = entries
        var displayed = request.snapshot.entries
        for (index, expected) in request.path.enumerated() {
            guard let match = expected.resolveCommand(in: current, original: displayed),
                  match.descriptor.enabled, !match.descriptor.title.isEmpty else {
                AppLogger.app.debug("[FinderMenu] original retained, command changed")
                return
            }
            if index == request.path.count - 1 {
                let pressed = match.element.perform("AXPress")
                AppLogger.app.debug("[FinderMenu] forwarded=\(pressed, privacy: .public)")
            } else {
                displayed = expected.children
                current = match.childEntries()
            }
        }
    }

    @objc private func setVisibility(_ sender: NSMenuItem) {
        guard let files = presenting?.context?.selectedItemURLs, !files.isEmpty, files.count <= 512,
              visibilityQueue.tryEnqueue(taskId: UUID().uuidString) else { NSSound.beep(); return }
        let hide = sender.tag == 0
        Task { [visibilityQueue] in
            defer { _ = visibilityQueue.dequeue() }
            let failures = await Task.detached(priority: .userInitiated) {
                var failed = 0
                for file in files {
                    if Task.isCancelled { break }
                    do { try FinderFileVisibility.setHidden(hide, at: file) }
                    catch { failed += 1 }
                }
                return failed
            }.value
            if failures > 0 {
                let alert = NSAlert()
                alert.messageText = L10n.format("有 %@ 项无法更改可见性", String(failures))
                alert.runModal()
            }
        }
    }

    // Finder applies the shortcut before it publishes AppleShowAllFiles.
    private static var pendingVisibility: Bool?
    static var showsHidden: Bool {
        let stored = UserDefaults(suiteName: finderID)?.bool(forKey: "AppleShowAllFiles") ?? false
        if pendingVisibility == stored { pendingVisibility = nil }
        return pendingVisibility ?? stored
    }

    @objc private func toggleVisibility() {
        let old = Self.showsHidden
        inFinder { finder in
            guard Self.showsHidden == old else { return }
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 47, keyDown: down) else { return }
                event.flags = [.maskCommand, .maskShift]
                event.postToPid(finder.processIdentifier)
            }
            Self.pendingVisibility = !old
        }
    }
    #endif
}

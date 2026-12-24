import AppKit
#if !FINDER_PLUGIN
import OneBoardCore
#endif

/// Intercept verified Finder content clicks before the native menu opens. Observe only explicit command replays.
@MainActor
final class FinderMenuController: NSObject {
    static let shared = FinderMenuController()
    private weak var services: FinderServices?
    private var generation: UInt64 = 0
    private var observer: AXObserver?
    private var finder: NSRunningApplication?
    private var mouse: CFMachPort?
    private var source: CFRunLoopSource?
    private let targetQueue = ResourceManager.BoundedTaskScheduler(capacity: 2)
    private var clickRevision: UInt64 = 0
    private var held: (gesture: RightPress, hit: FinderAX.ContentHit)?
    private var launch: NSObjectProtocol?
    private var activation: NSObjectProtocol?
    private var settingsClosed: NSObjectProtocol?
    private let registryQueue = ResourceManager.BoundedTaskScheduler(capacity: 1)
    private var registryTask: Task<Void, Never>?
    private var lastRegistryQuery: TimeInterval?
    private var repeatRegistryQuery = false
    private var pendingSilentRefresh = false
    private var active: NSMenu?
    private var replay: Replay?
    private var nativeClick: (point: CGPoint, until: TimeInterval, menu: FinderAX?)?
    private var paths: [[FinderNativeEntry]] = []
    private var presenting: Snapshot?
    private let visibilityQueue = ResourceManager.BoundedTaskScheduler(capacity: 1)
    private var remainingItems = 0
    private let sortQueue = ResourceManager.BoundedTaskScheduler(capacity: 1)
    private let cutQueue = ResourceManager.BoundedTaskScheduler(capacity: 1)
    private let ejectQueue = ResourceManager.BoundedTaskScheduler(capacity: 1)
    private var pendingCut: FinderMenuCut?
    private var policy = FinderMenuPolicy()
    private static let finderID = "com.apple.finder"
    private static let marker: Int64 = 0x4f424d454e55
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private struct Snapshot {
        let point: CGPoint
        let popup: NSPoint
        let entries: [FinderNativeEntry]
        let background: Bool
        let trash: Bool
        let window: FinderAX?
        let owner: FinderAX?
        let selection: [FinderAX]
        var recovered: [Int: URL] = [:]
        var context: FinderMenuContext?
        var backgroundTitle: String?
        var ejectableVolumes: [FinderAX.EjectableVolume] = []
    }
    private struct Replay {
        let snapshot: Snapshot
        let path: [FinderNativeEntry]
        let until: TimeInterval
    }

    // No polling timer. Check on Finder activation, after extension settings
    // change, and on a click if Finder stayed in front during installation.
    private func checkRegistrations(force: Bool = false) {
        if registryTask != nil {
            repeatRegistryQuery = repeatRegistryQuery || force
            return
        }
        guard registryQueue.tryEnqueue(taskId: "finder.registry") else { return }
        let key = "finder_extension_directories_v1"
        let previous = UserDefaults.standard.array(forKey: key) as? [Double]
        let due = force || lastRegistryQuery.map { now - $0 >= 60 } ?? true
        registryTask = Task { [weak self, registryQueue] in
            defer {
                _ = registryQueue.dequeue()
                self?.registryTask = nil
                if let self, self.repeatRegistryQuery, self.finder != nil {
                    self.repeatRegistryQuery = false
                    self.checkRegistrations(force: true)
                }
            }
            let (revision, queried, digest) = await Task.detached(priority: .utility) { () -> ([Double], Bool, Data?) in
                let home = FileManager.default.homeDirectoryForCurrentUser
                let roots = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications"),
                             home.appendingPathComponent("Library/Services"), URL(fileURLWithPath: "/Library/Services")]
                let dates = roots.map { url in
                    (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
                }
                guard due || dates != previous else { return (dates, false, nil) }
                let result = ProcessRunner.run(executablePath: "/usr/bin/pluginkit",
                    arguments: ["-m", "-p", "com.apple.FinderSync"], timeout: 2)
                guard !result.timedOut, result.exitCode == 0,
                      let output = String(data: result.stdoutData, encoding: .utf8) else { return (dates, true, nil) }
                return (dates, true, FinderMenuCatalog.registrationDigest(output))
            }.value
            guard let self, !Task.isCancelled, self.finder != nil else { return }
            if queried { self.lastRegistryQuery = self.now }
            let catalog = FinderMenuCatalog.shared
            if previous != revision {
                UserDefaults.standard.set(revision, forKey: key)
                catalog.invalidateExtensions()
            }
            if catalog.updateRegistrations(digest) || previous != revision || force {
                self.pendingSilentRefresh = true
            }
            if self.pendingSilentRefresh { self.refreshExposedCommands() }
        }
    }

    /// A registry change is not permission to open a menu or change Finder's selection.
    private func refreshExposedCommands() {
        guard policy.enabled, finder?.isActive == true, held == nil, active == nil,
              replay == nil, nativeClick == nil, let app = application,
              let focused = app.element("AXFocusedUIElement") else { return }
        if let menu = focused.menu() {
            inspectNativeClick(menu, app: app)
            return
        }
        guard let hit = app.contentHit(focused),
              let context = app.selection(background: false, owner: hit.owner),
              !context.selectedItemURLs.isEmpty else { return }
        let rows = hit.owner.selected
        guard rows.count == context.selectedItemURLs.count,
              let requests = app.selectedServices(), hit.owner.stillSelects(rows),
              let globals = Self.globalServices(), finder?.isActive == true else { return }
        FinderMenuCatalog.shared.recordServices(Self.serviceChoices(requests, excluding: globals), context: context)
        pendingSilentRefresh = false
    }

    func configure(_ provider: FinderServices? = nil) {
        if let provider { services = provider }
        policy = .load()
        guard policy.enabled, AXIsProcessTrusted(),
              FinderServices.activeIDs.contains("com.oneboard.plugin.finder-enhancements") else {
            stop()
            return
        }
        if launch == nil {
            launch = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == "com.apple.finder" else { return }
                MainActor.assumeIsolated {
                    FinderMenuCatalog.shared.invalidateExtensions()
                    self?.attach(app)
                }
            }
            let center = NSWorkspace.shared.notificationCenter
            activation = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == "com.apple.finder" else { return }
                MainActor.assumeIsolated { self?.checkRegistrations() }
            }
            settingsClosed = center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == "com.apple.systempreferences" else { return }
                MainActor.assumeIsolated { self?.checkRegistrations(force: true) }
            }
        }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.finderID).first { attach(app) }
    }

    private func detach() {
        generation &+= 1
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let mouse { CFMachPortInvalidate(mouse) }
        nativeClick = nil
        source = nil
        held = nil
        mouse = nil
        observer = nil
        finder = nil
        active?.cancelTracking()
        replay = nil
    }

    func stop() {
        policy.enabled = false
        if let launch { NSWorkspace.shared.notificationCenter.removeObserver(launch) }
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        if let settingsClosed { NSWorkspace.shared.notificationCenter.removeObserver(settingsClosed) }
        activation = nil
        settingsClosed = nil
        pendingCut = nil
        repeatRegistryQuery = false
        pendingSilentRefresh = false
        lastRegistryQuery = nil
        registryTask?.cancel()
        launch = nil
        detach()
        FinderMenuCatalog.shared.clear()
    }

    private func attach(_ app: NSRunningApplication) {
        if finder?.processIdentifier == app.processIdentifier, mouse != nil { return }
        detach()
        finder = app
        checkRegistrations(force: true)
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
            options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, _ in
                MainActor.assumeIsolated {
                    FinderMenuController.shared.filter(type, event) ? Unmanaged.passUnretained(event) : nil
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

    // A gesture belongs to the recipient of the initial press. Never replay a
    // captured press on a drag, a modifier change or a failed selection lookup.
    struct RightPress {
        let origin: CGPoint
        let timestamp: CGEventTimestamp
        private(set) var dragged = false

        mutating func drag(to point: CGPoint, at time: CGEventTimestamp) {
            guard !dragged, time >= timestamp, time - timestamp >= 300_000_000 else { return }
            dragged = hypot(point.x - origin.x, point.y - origin.y) > 12
        }
    }

    private func filter(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            held = nil
            if type == .tapDisabledByTimeout, AXIsProcessTrusted(), let mouse { CGEvent.tapEnable(tap: mouse, enable: true) }
            else { detach() }
            return true
        }
        guard event.getIntegerValueField(.eventSourceUserData) != Self.marker else { return true }
        if type == .rightMouseDown {
            clickRevision &+= 1
            if let replay, now > replay.until { self.replay = nil }
            held = nil
            nativeClick = nil
            guard let finder, policy.enabled else { return true }
            // Check the actual window under the pointer, including floating windows of other apps.
            let system = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(system, 0.04)
            var pid: pid_t = 0
            guard let hit = FinderAX(system).hit(event.location),
                  AXUIElementGetPid(hit.ref, &pid) == .success, pid == finder.processIdentifier else { return true }
            if event.flags.contains(.maskCommand) {
                guard finder.isActive else { return true }
                let deadline = now + 1.5
                nativeClick = (event.location, deadline, nil)
                // Finder publishes Services after the open notification. Read the populated menu once.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    guard let self, let pending = self.nativeClick, pending.until == deadline else { return }
                    defer { self.nativeClick = nil }
                    guard let app = self.application,
                          let menu = self.locate(app, point: pending.point) ?? pending.menu else { return }
                    self.inspectNativeClick(menu, app: app)
                }
                return true
            }
            guard let root = application, let content = root.contentHit(hit),
                  finder.isActive || content.window.isDesktopArea else { return true }
            active?.cancelTracking()
            replay = nil
            held = (RightPress(origin: event.location, timestamp: event.timestamp), content)
            return false
        }
        guard var press = held else { return true }
        if type == .rightMouseDragged {
            press.gesture.drag(to: event.location, at: event.timestamp)
            held = press
            return false
        }
        held = nil
        guard type == .rightMouseUp, !press.gesture.dragged else { return false }
        let revision = clickRevision, session = generation
        guard targetQueue.tryEnqueue(taskId: "finder.click.\(revision)") else { return false }
        Task { @MainActor [weak self, targetQueue] in
            defer { _ = targetQueue.dequeue() }
            guard let self, self.generation == session, self.clickRevision == revision, self.held == nil,
                  press.hit.window.isDesktopArea || self.finder?.isActive == true else { return }
            await self.presentClick(press.gesture.origin, hit: press.hit)
        }
        return false
    }

    private func presentClick(_ point: CGPoint, hit: FinderAX.ContentHit) async {
        let revision = clickRevision, session = generation
        guard active == nil, replay == nil, policy.enabled, let root = application,
              let target = await root.contentTarget(hit), session == generation, revision == clickRevision,
              active == nil, replay == nil, policy.enabled, target.window.isDesktopArea || finder?.isActive == true else {
            AppLogger.app.debug("[FinderMenu] captured target unavailable")
            return
        }
        if lastRegistryQuery.map({ now - $0 >= 60 }) ?? true { checkRegistrations() }
        let scene = FinderScene(target.context)
        let trash = scene == .background ? target.window.isTrashWindow :
            target.context.selectedItemURLs.contains(where: FinderAX.inTrash) || target.window.isTrashWindow
        let selectedURLs = target.context.selectedItemURLs
        let ejectableVolumes: [FinderAX.EjectableVolume] = !trash && !selectedURLs.isEmpty
            ? await Task.detached(priority: .userInitiated) { FinderAX.ejectableVolumes(for: selectedURLs) }.value
            : []
        guard session == generation, revision == clickRevision,
              active == nil, replay == nil, policy.enabled,
              target.window.isDesktopArea || finder?.isActive == true else { return }
        if scene == .background {
            AppLogger.app.debug("[FinderMenu] background directory resolved=\(target.context.directoryURL != nil, privacy: .public)")
        }
        let activePolicy = trash ? policy.forTrash(scene) : policy
        let desktop = target.window.isDesktopArea
        let showView = scene == .background && !desktop && activePolicy.shows("显示", in: scene)
        let showSort = scene == .background && activePolicy.shows("排序方式", in: scene)
        let focused = (showView || showSort) && root.hasCommandFocus(target.window)
        let viewMode = showView && focused ? root.currentViewMode() : nil
        var sort: FinderSort?
        if showSort {
            let options = focused ? root.sortOptions() : []
            let desktopSettings = desktop
                ? CFPreferencesCopyAppValue("DesktopViewSettings" as CFString, "com.apple.finder" as CFString) as? [String: Any]
                : nil
            let icons = desktopSettings?["IconViewSettings"] as? [String: Any]
            sort = FinderSort.current(in: options, desktopArrangement: icons?["arrangeBy"] as? String)
        }
        let entries = FinderNativeEntry.templates(scene, owner: target.owner, sort: sort,
                                                  surface: desktop ? .desktop(focused: focused) : .window,
                                                  viewMode: viewMode)
        let popup = NSPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
        let snapshot = Snapshot(point: point, popup: popup,
                                entries: entries, background: scene == .background, trash: trash, window: target.window,
                                owner: target.owner, selection: target.rows, recovered: target.recovered,
                                ejectableVolumes: ejectableVolumes)
        if !target.window.isDesktopArea, !target.rows.isEmpty, let requests = root.selectedServices(),
           target.owner.stillSelects(target.rows), let globals = Self.globalServices() {
            let services = Self.serviceChoices(requests, excluding: globals)
            FinderMenuCatalog.shared.recordServices(services, context: target.context)
            pendingSilentRefresh = false
        }
        show(snapshot, context: target.context)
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

    // Keep only titles and opaque preferences. AX elements stop being valid when Finder closes the menu.
    static func extensions(in entries: [FinderNativeEntry], excluding own: Set<String>) -> [FinderMenuChoice] {
        let plugins = entries.filter { $0.descriptor.identifier == "executePlugInCommand:" }
        let counts = Dictionary(grouping: plugins, by: { $0.descriptor.title })
        let actions: [FinderMenuChoice] = plugins.compactMap { entry in
            let name = entry.descriptor.title
            guard !name.isEmpty, name.utf8.count <= 256, !entry.isService,
                  !own.contains(name), counts[name]?.count == 1 else { return nil }
            return FinderMenuChoice(id: "extension." + entry.choice.id, label: name,
                                    submenu: entry.descriptor.submenu != nil)
        }
        let services = entries.filter { $0.choice.id == "服务" && $0.descriptor.identifier.isEmpty }
        guard services.count == 1, let group = services.first else { return actions }
        let children = group.children.isEmpty ? group.childEntries() : group.children
        return actions + serviceChoices(children, excluding: own.union(counts.keys))
    }

    // Finder includes system-wide services even without selected files. Ask AppKit
    // for the non-file baseline and restore the app's menu before returning.
    private static func globalServices() -> Set<String>? {
        guard let app = NSApp, !app.isActive else { return nil }
        let previous = app.servicesMenu
        let menu = previous ?? NSMenu()
        if previous == nil { app.servicesMenu = menu }
        defer { if previous == nil { app.servicesMenu = nil } }
        _ = menu.accessibilityChildren()
        guard !menu.items.isEmpty else { return nil }
        return Set(menu.items.filter { !$0.isHidden }.map(\.title))
    }

    static func serviceChoices(_ children: [FinderNativeEntry], excluding excluded: Set<String>) -> [FinderMenuChoice] {
        let requests = children.filter { $0.descriptor.identifier == "_processRequest:" && !$0.isService }
        let names = Dictionary(grouping: requests, by: { $0.descriptor.title })
        return requests.compactMap { entry -> FinderMenuChoice? in
            let name = entry.descriptor.title
            guard !name.isEmpty, name.utf8.count <= 256, names[name]?.count == 1,
                  entry.descriptor.enabled, !excluded.contains(name) else { return nil }
            let key = FinderMenuPolicy.identity(title: name, identifier: "executePlugInCommand:")
            return FinderMenuChoice(id: "extension.service." + key, label: name, service: true)
        }
    }

    private func learn(_ entries: [FinderNativeEntry], context: FinderMenuContext) {
        let scene = FinderScene(context)
        guard scene == .background ? entries.contains(where: \.isBackgroundMarker) :
            entries.contains(where: \.isSelectionMarker) else { return }
        let own = services?.actionsMenu(context, settings: .load(), grouped: false)
        var titles = Set(own?.items.map(\.title) ?? [])
        titles.formUnion(["OneBoard", "在当前路径打开终端", "复制当前目录路径", "新建文件"])
        FinderMenuCatalog.shared.recordExtensions(Self.extensions(in: entries, excluding: titles), context: context)
    }

    // Finder may clear AXFocusedWindow while a contextual menu tracks. In that case
    // require both the main window and the actual menu owner to identify the same document.
    private func trackingWindow(_ menu: FinderAX, app: FinderAX) -> FinderAX? {
        guard let owner = menu.parent else { return nil }
        let chain = owner.ancestors()
        if let area = chain.first(where: { $0.isDesktopArea && app.ownsDesktop($0) }) { return area }
        guard let window = app.element("AXFocusedWindow") ?? app.element("AXMainWindow"),
              chain.contains(where: { $0.matches(window) }) else { return nil }
        return window
    }

    private func inspectNativeClick(_ menu: FinderAX, app: FinderAX) {
        guard finder?.isActive == true, policy.enabled, let owner = menu.parent,
              trackingWindow(menu, app: app) != nil,
              let entries = FinderNativeEntry.entries(menu) else { return }
        let background = entries.contains(where: \.isBackgroundMarker) && !entries.contains(where: \.isSelectionMarker)
        if let context = app.selection(background: background, owner: owner) {
            learn(entries, context: context)
        } else if background {
            learn(entries, context: .init(targetedURL: nil, location: .background))
        }
    }

    private func opened(_ candidate: FinderAX) {
        if replay == nil, nativeClick != nil, nativeClick?.menu == nil {
            nativeClick?.menu = candidate.menu()
            return
        }
        // A keyboard command or another Finder interaction can also open a real
        // contextual menu. Observe its completed contents without opening or dismissing it.
        if replay == nil, nativeClick == nil, active == nil, held == nil,
           let menu = candidate.menu(), let owner = menu.parent,
           owner.ancestors().contains(where: { $0.string("AXSubrole") == "AXCollectionList" ||
               ($0.role == "AXTable" || $0.role == "AXOutline") && $0.string("AXSubrole") != "AXSourceList" }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.replay == nil, self.active == nil, let app = self.application else { return }
                self.inspectNativeClick(menu, app: app)
            }
            return
        }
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

    private func visibilityItems(_ context: FinderMenuContext, policy: FinderMenuPolicy) -> [String: NSMenuItem] {
        var result: [String: NSMenuItem] = [:]
        let scene = FinderScene(context)
        if policy.shows(FinderMenuPolicy.selectionID, in: scene), !context.selectedItemURLs.isEmpty, context.selectedItemURLs.allSatisfy({ !$0.lastPathComponent.hasPrefix(".") }) {
            let parent = NSMenuItem(title: L10n.tr("所选项目可见性"), action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for (index, label) in [L10n.tr("隐藏所选项目"), L10n.tr("取消隐藏所选项目")].enumerated() {
                let option = submenu.addItem(withTitle: label, action: #selector(setVisibility(_:)), keyEquivalent: "")
                option.image = NSImage(systemSymbolName: index == 0 ? "eye.slash" : "eye", accessibilityDescription: nil)
                option.tag = index
                option.target = self
            }
            parent.submenu = submenu
            result[FinderMenuPolicy.selectionID] = parent
            parent.image = NSImage(systemSymbolName: "eye.square", accessibilityDescription: nil)
        }
        if policy.shows(FinderMenuPolicy.visibilityID, in: scene) {
            let title = Self.showsHidden ? L10n.tr("不显示隐藏文件") : L10n.tr("显示隐藏文件")
            let item = NSMenuItem(title: title, action: #selector(toggleVisibility), keyEquivalent: "")
            item.target = self
            result[FinderMenuPolicy.visibilityID] = item
            item.image = NSImage(systemSymbolName: Self.showsHidden ? "eye.slash" : "eye", accessibilityDescription: nil)
        }
        return result
    }

    private func show(_ original: Snapshot, context: FinderMenuContext) {
        var snapshot = original
        snapshot.context = context
        if snapshot.background && context.directoryURL == nil {
            snapshot.backgroundTitle = snapshot.window?.string("AXTitle")
        }
        let scene = FinderScene(context)
        let policy = snapshot.trash ? self.policy.forTrash(scene) : self.policy
        let settings = FinderContextMenuSettings.load()
        let tools = services?.actionsMenu(context.forMenu(trash: snapshot.trash), settings: settings, trash: snapshot.trash)
        if pendingCut?.matches(.general) == false { pendingCut = nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let choices = populate(menu, entries: snapshot.entries, tools: tools, scene: scene,
                               policy: policy, visibility: visibilityItems(context, policy: policy), trash: snapshot.trash,
                               ejectableVolumes: snapshot.ejectableVolumes)
        if !snapshot.trash { FinderMenuCatalog.shared.record(choices, scene: scene) }
        let nested = menu.items.first { $0.title == L10n.tr("更多访达操作") }?.submenu
        if let item = (menu.items + (nested?.items ?? [])).first(where: { $0.title == L10n.tr("打开方式") }),
           context.selectedItemURLs.count == 1, let file = context.selectedItemURLs.first {
            let apps = NSWorkspace.shared.urlsForApplications(toOpen: file)
            if !apps.isEmpty {
                let submenu = NSMenu()
                for app in apps.prefix(48) {
                    let option = submenu.addItem(withTitle: app.deletingPathExtension().lastPathComponent,
                                                 action: #selector(openWith(_:)), keyEquivalent: "")
                    option.target = self
                    option.image = NSImage(systemSymbolName: "app", accessibilityDescription: nil)
                    option.representedObject = app
                }
                item.submenu = submenu
            }
        }
        let frame = NSScreen.screens.first { $0.frame.contains(snapshot.popup) }?.visibleFrame
        if let owner = snapshot.owner {
            let items = FinderMenuCatalog.shared.extensions[scene] ?? []
            let visible = policy.sorted(items, scene: scene, id: { $0.id }).filter { policy.shows($0.id, in: scene) }
            if !visible.isEmpty {
                separate(menu)
                let available = frame.map { $0.height - menu.size.height - 12 } ?? .greatestFiniteMagnitude
                let overflow = CGFloat(visible.count + (tools?.numberOfItems ?? 0) + 5) * 25 > available
                let destination = policy.groupExtensions || overflow ? submenu(L10n.tr("第三方应用"), in: menu) : menu
                let group = FinderNativeEntry(descriptor: .init(title: "服务", identifier: "", enabled: true,
                    checked: false, submenu: nil, role: "FinderTemplate"), element: owner)
                for item in visible {
                    let info = FinderAX.Descriptor(title: item.label,
                        identifier: item.service ? "_processRequest:" : "executePlugInCommand:",
                        enabled: true, checked: false, submenu: nil, role: "FinderExtensionTemplate")
                    append(.init(descriptor: info, element: owner), to: destination, parents: item.service ? [group] : [])
                }
            }
        }
        let systemCount = menu.numberOfItems
        if snapshot.background, !snapshot.trash, context.directoryURL == nil, settings.masterEnabled,
           let owner = snapshot.owner, FinderServices.extensionEnabled {
            appendExtensionActions(to: menu, owner: owner, settings: settings)
        }
        if let tools {
            separate(menu)
            for item in tools.items { tools.removeItem(item); menu.addItem(item) }
        }
        Self.applyIcons(to: menu)
        presenting = snapshot
        active = menu
        defer { active = nil; presenting = nil; paths.removeAll() }
        AppLogger.app.debug("[FinderMenu] scene=\(scene.rawValue, privacy: .public) native=\(systemCount, privacy: .public) actions=\(menu.numberOfItems - systemCount, privacy: .public)")
        let anchor = frame.map { Self.popupAnchor(snapshot.popup, size: Self.trackingSize(menu), frame: $0) } ?? snapshot.popup
        let modifiers = Self.trackModifiers(in: menu)
        defer { modifiers?.invalidate() }
        let selected = menu.popUp(positioning: nil, at: anchor, in: nil)
        if !selected, NSApp.isActive, snapshot.window?.isDesktopArea != true { finder?.activate() }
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
        func command(_ kind: FinderActionKind) -> FinderNativeEntry? {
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
        let pairs = settings.actionOrder.compactMap { kind in command(kind).map { (kind, $0) } }
        guard !pairs.isEmpty else { return }
        separate(menu)
        let nested = pairs.filter { settings.nestedActions.contains($0.0) }.map(\.1)
        var actions = pairs.filter { !settings.nestedActions.contains($0.0) }.map(\.1)
        if !nested.isEmpty { actions.append(entry("OneBoard", children: nested)) }
        for action in actions { append(action, to: menu, parents: []) }
    }

    // When Finder stays frontmost AppKit can keep displaying the base item even after
    // flagsChanged. Mirror the alternate's dispatch tag as well as its title while tracking.
    @MainActor
    struct AlternateRow {
        let base: NSMenuItem
        let alternate: NSMenuItem
        private let title: String
        private let image: NSImage?
        private let tag: Int

        init(base: NSMenuItem, alternate: NSMenuItem) {
            self.base = base
            self.alternate = alternate
            title = base.title
            image = base.image
            tag = base.tag
        }

        func update(_ flags: NSEvent.ModifierFlags) {
            let useAlternate = flags.isSuperset(of: alternate.keyEquivalentModifierMask)
            let selected = useAlternate ? alternate.tag : tag
            guard base.tag != selected else { return }
            base.image = useAlternate ? alternate.image : image
            base.title = useAlternate ? alternate.title : title
            base.tag = selected
        }
    }

    static func applyIcons(to menu: NSMenu) {
        for item in menu.items where !item.isSeparatorItem {
            if item.image == nil { item.image = FinderMenuSymbols.image("") }
            if let child = item.submenu { applyIcons(to: child) }
        }
    }

    private static func trackModifiers(in menu: NSMenu) -> Timer? {
        let menus = [menu] + menu.items.compactMap(\.submenu)
        let rows = menus.flatMap { menu -> [AlternateRow] in
            let items = menu.items
            return zip(items, items.dropFirst()).compactMap { base, alternate in
                alternate.isAlternate && !base.isSeparatorItem ? AlternateRow(base: base, alternate: alternate) : nil
            }
        }
        guard !rows.isEmpty else { return nil }
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated {
                let flags = NSEvent.modifierFlags
                for row in rows { row.update(flags) }
            }
        }
        timer.tolerance = 0.01
        RunLoop.main.add(timer, forMode: .eventTracking)
        timer.fire()
        return timer
    }

    // NSMenu.size includes alternate rows even though they share their base item's frame.
    static func trackingSize(_ menu: NSMenu) -> CGSize {
        var size = menu.size
        let alternatives = menu.items.filter(\.isAlternate)
        guard !alternatives.isEmpty else { return size }
        let probe = NSMenu()
        probe.font = menu.font
        probe.addItem(withTitle: "A", action: nil, keyEquivalent: "")
        let first = probe.size.height
        probe.addItem(withTitle: "B", action: nil, keyEquivalent: "")
        size.height -= CGFloat(alternatives.count) * (probe.size.height - first)
        return size
    }

    static func popupAnchor(_ point: CGPoint, size: CGSize, frame: CGRect) -> CGPoint {
        let safe = frame.insetBy(dx: 6, dy: 6)
        return CGPoint(x: max(safe.minX, min(point.x, safe.maxX - size.width)),
                       y: min(safe.maxY, max(point.y, safe.minY + size.height)))
    }

    private func submenu(_ title: String, in menu: NSMenu) -> NSMenu {
        let child = NSMenu(title: title)
        child.autoenablesItems = false
        let parent = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        parent.submenu = child
        parent.image = FinderMenuSymbols.image(title == L10n.tr("更多访达操作") ? "更多访达操作" : "第三方应用")
        return child
    }

    private func populateTemplates(_ menu: NSMenu, entries: [FinderNativeEntry], scene: FinderScene,
                                   policy: FinderMenuPolicy, visibility: [String: NSMenuItem]) -> [FinderMenuChoice] {
        let base = entries.filter { FinderMenuPolicy.alternateKeys[$0.choice.id] == nil }
        let keys = base.map { $0.choice.id } + FinderMenuPolicy.visibilityIDs(in: scene).filter { visibility[$0] != nil }
        let visible = policy.sorted(keys, scene: scene, id: { $0 }).filter { policy.shows($0, in: scene) }
        func add(_ key: String, to destination: NSMenu) {
            if let item = visibility[key] { destination.addItem(item); return }
            guard let entry = base.first(where: { $0.choice.id == key }) else { return }
            if destination === menu && ["移到废纸篓", "显示简介", "共享"].contains(key) { separate(destination) }
            if key == "剪切" {
                let item = destination.addItem(withTitle: L10n.tr("剪切"), action: #selector(cutSelection), keyEquivalent: "")
                item.target = self
                item.image = FinderMenuSymbols.image(key)
                return
            }
            if key == "粘贴项目", let cut = pendingCut {
                let item = destination.addItem(withTitle: L10n.tr("粘贴并移动"), action: #selector(pasteCut(_:)), keyEquivalent: "")
                item.target = self
                item.image = FinderMenuSymbols.image(key)
                item.tag = cut.revision
                return
            }
            append(entry, to: destination, parents: [])
            guard let alternate = entry.alternate,
                  policy.shows(alternate.descriptor.title, in: scene) else { return }
            append(alternate, to: destination, parents: [])
            destination.items.last?.isAlternate = true
            destination.items.last?.keyEquivalentModifierMask = alternate.modifiers
        }
        for key in visible where !policy.nested(key, in: scene) { add(key, to: menu) }
        let more = visible.filter { policy.nested($0, in: scene) }
        if !more.isEmpty {
            let child = submenu(L10n.tr("更多访达操作"), in: menu)
            for key in more { add(key, to: child) }
        }
        return entries.map(\.choice)
    }

    func populate(_ menu: NSMenu, entries: [FinderNativeEntry], tools: NSMenu?,
                  scene: FinderScene, policy: FinderMenuPolicy, visibility: [String: NSMenuItem] = [:],
                  trash: Bool = false, ejectableVolumes: [FinderAX.EjectableVolume] = []) -> [FinderMenuChoice] {
        remainingItems = 384
        paths.removeAll()
        if entries.first?.descriptor.role == "FinderTemplate" {
            let applicable: [FinderNativeEntry]
            if trash {
                applicable = entries.filter { !FinderMenuPolicy.excludedInTrash.contains($0.choice.id) }
            } else if !ejectableVolumes.isEmpty {
                applicable = entries.filter { !FinderMenuPolicy.excludedForEjectableVolume.contains($0.choice.id) }
            } else {
                applicable = entries
            }
            if trash {
                let commands = TrashCommand.commands(for: scene)
                for command in commands {
                    let item = menu.addItem(withTitle: command.title, action: #selector(runTrashCommand(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = command
                    item.image = NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil)
                }
                separate(menu)
            }
            let result = populateTemplates(menu, entries: applicable, scene: scene, policy: policy, visibility: visibility)
            if !trash && !ejectableVolumes.isEmpty && policy.shows("推出", in: scene) {
                insertEjectItem(for: ejectableVolumes, into: menu)
            }
            return result
        }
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
        let name = info.role.hasPrefix("FinderTemplate") ? FinderMenuChoice.localizedTitle(info.title) : (info.title.isEmpty ? L10n.tr("访达原菜单…") : info.title)
        let item = menu.addItem(withTitle: name, action: #selector(runOriginal(_:)), keyEquivalent: "")
        item.target = self
        if info.role == "FinderExtensionTemplate", info.identifier == "executePlugInCommand:" {
            let symbol: String? = switch name {
            case "OneBoard": "square.stack.3d.up"
            case "复制当前目录路径": "link"
            case "新建文件": "plus.square"
            case "在当前路径打开终端": "terminal"
            default: name.hasPrefix("在 ") && name.hasSuffix(" 中打开") ? "terminal" : nil
            }
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        }
        if info.role.hasPrefix("FinderTemplate") { item.image = FinderMenuSymbols.image(info.title) }
        if info.role != "FinderExtensionTemplate", let previous = menu.items.dropLast().last, !previous.isSeparatorItem,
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
            let isSortTemplate = info.role == "FinderTemplate" && info.title == "排序方式"
            for sub in entries where !sub.isService {
                if isSortTemplate, let sort = FinderSort(rawValue: sub.descriptor.title),
                   sort == .grid || sort == .name {
                    separate(submenu)
                }
                append(sub, to: submenu, parents: path)
            }
            if submenu.numberOfItems > 0 { item.submenu = submenu }
        }
    }

    static func isAlternate(previous: String, title: String, identifier: String) -> Bool {
        switch identifier {
        case "cmdArchiveWithOptions:": return previous == title
        case "cmdShowInspector:": return FinderMenuPolicy.category(previous) == "显示简介"
        case "cmdCopyAsPathname:": return FinderMenuPolicy.category(previous) == "拷贝"
        case "cmdSlideshow:": return FinderMenuPolicy.category(previous) == "快速查看"
        default: return false
        }
    }

    @objc private func openWith(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? URL, let files = presenting?.context?.selectedItemURLs,
              files.count == 1 else { return }
        NSWorkspace.shared.open(files, withApplicationAt: app, configuration: .init()) { _, error in
            if error != nil { DispatchQueue.main.async { NSSound.beep() } }
        }
    }

    enum TrashCommand {
        static func commands(for scene: FinderScene) -> [Self] {
            scene == .background ? [.empty] : [.putBack, .deleteImmediately]
        }

        case empty, putBack, deleteImmediately

        var title: String {
            switch self {
            case .empty: L10n.tr("清倒废纸篓")
            case .putBack: L10n.tr("放回原处")
            case .deleteImmediately: L10n.tr("立即删除")
            }
        }

        var symbol: String {
            switch self {
            case .empty: "trash"
            case .putBack: "arrow.uturn.backward"
            case .deleteImmediately: "trash.slash"
            }
        }

        // Finder handles confirmation. Never send the silent empty shortcut.
        var flags: CGEventFlags {
            switch self {
            case .empty: [.maskCommand, .maskShift]
            case .putBack: .maskCommand
            case .deleteImmediately: [.maskCommand, .maskAlternate]
            }
        }

        func accepts(files: [URL], current: [URL?], trashWindow: Bool) -> Bool {
            if self == .empty { return trashWindow && files.isEmpty && current.isEmpty }
            guard !files.isEmpty, files.count == current.count else { return false }
            return zip(files, current).allSatisfy { file, selected in
                file == selected?.standardizedFileURL && (trashWindow || FinderAX.inTrash(file))
            }
        }
    }

    @objc private func runTrashCommand(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? TrashCommand, let snapshot = presenting,
              snapshot.trash, snapshot.background == (command == .empty),
              let files = snapshot.context?.selectedItemURLs, let window = snapshot.window,
              let owner = snapshot.owner else { return }
        inFinder { [weak self] finder in
            guard let app = self?.application,
                  command.accepts(files: files, current: snapshot.selection.map { $0.fileURL },
                                  trashWindow: window.isTrashWindow),
                  snapshot.background || owner.stillSelects(snapshot.selection),
                  app.element("AXFocusedWindow")?.matches(window) == true, finder.isActive,
                  let down = CGEvent(keyboardEventSource: nil, virtualKey: 51, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: 51, keyDown: false) else { return }
            for event in [down, up] {
                event.flags = command.flags
                event.postToPid(finder.processIdentifier)
            }
        }
    }

    @objc private func runOriginal(_ sender: NSMenuItem) {
        guard let presenting, paths.indices.contains(sender.tag) else { return }
        let path = paths[sender.tag]
        let kind = path.first.flatMap { FinderMenuPolicy.category($0.descriptor.title) } ?? "other"
        AppLogger.app.debug("[FinderMenu] action=\(kind, privacy: .public) depth=\(path.count, privacy: .public)")
        if path.count == 1, let command = path.first?.descriptor,
           command.role == "FinderTemplate", command.identifier == "cmdMoveToTrash:" {
            // Recycle the captured URLs directly. Never replay a destructive command at the pointer.
            guard command.enabled, let files = presenting.context?.selectedItemURLs,
                  let window = presenting.window, let app = application,
                  app.ownsDesktop(window) || app.element("AXFocusedWindow")?.matches(window) == true,
                  Self.canRecycle(files, current: presenting.selection.enumerated().map { index, row in
                      if let url = row.fileURL { return url }
                      guard let url = presenting.recovered[index], row.filename == url.lastPathComponent,
                            let owner = presenting.owner,
                            app.selection(background: true, owner: owner)?.directoryURL?.path == url.deletingLastPathComponent().path
                      else { return nil }
                      return url
                  }),
                  presenting.owner?.stillSelects(presenting.selection) == true else { return }
            NSWorkspace.shared.recycle(files) { _, error in
                if let error {
                    DispatchQueue.main.async { NSApp.presentError(error) }
                }
            }
            return
        }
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
        if path.count == 2, kind == "显示", let option = path.last {
            guard presenting.background, let window = presenting.window, !window.isDesktopArea,
                  let mode = FinderViewMode(rawValue: option.descriptor.title) else { return }
            // Reopening the contextual menu can lose its submenu. Use the same View menu as the checkmark.
            inFinder { [weak self] finder in
                guard let app = self?.application, app.hasCommandFocus(window),
                      let entry = mode.command(in: app.viewOptions()),
                      finder.isActive, app.hasCommandFocus(window) else { return }
                if !entry.descriptor.checked && !entry.element.perform("AXPress") {
                    AppLogger.app.warning("[FinderMenu] view switch failed")
                    NSSound.beep()
                }
            }
            return
        }
        if path.count == 2, kind == "排序方式", let option = path.last {
            guard let sort = FinderSort(title: option.descriptor.title) else { NSSound.beep(); return }
            applySort(sort, to: presenting)
            return
        }
        restore(presenting, path: path)
    }

    private func inFinder(_ perform: @escaping (NSRunningApplication) -> Void) {
        guard let finder, !finder.isTerminated else { return }
        let session = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == session else { return }
            finder.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                guard self.generation == session, finder.isActive, AXIsProcessTrusted() else { return }
                perform(finder)
            }
        }
    }

    private func applySort(_ sort: FinderSort, to snapshot: Snapshot) {
        guard snapshot.background, let window = snapshot.window else { return }
        // The intercepted click can leave a folder focused. Target the actual
        // desktop directly instead of activating and sorting that folder.
        if let app = application, app.ownsDesktop(window), !app.hasCommandFocus(window) {
            applyDesktopSort(sort)
            return
        }
        inFinder { [weak self] finder in
            guard let self, let app = self.application else { return }
            if app.hasCommandFocus(window), let entry = sort.command(in: app.sortOptions()),
               entry.descriptor.enabled, finder.isActive, app.hasCommandFocus(window) {
                if entry.descriptor.checked || entry.element.perform("AXPress") { return }
            }
            if app.ownsDesktop(window) { self.applyDesktopSort(sort) }
            else { NSSound.beep() }
        }
    }

    private func applyDesktopSort(_ sort: FinderSort) {
        guard let arrangement = sort.desktopArrangement,
              sortQueue.tryEnqueue(taskId: "finder.desktop.sort") else {
            NSSound.beep()
            return
        }
        let script = """
        tell application id "com.apple.finder"
            set options to icon view options of window of desktop
            set arrangement of options to \(arrangement)
            if arrangement of options is not \(arrangement) then error number -10000
        end tell
        """
        Task { [sortQueue] in
            defer { _ = sortQueue.dequeue() }
            let result = await Task.detached(priority: .userInitiated) {
                ProcessRunner.run(executablePath: "/usr/bin/osascript", arguments: ["-e", script], timeout: 5)
            }.value
            if result.timedOut || result.exitCode != 0 {
                AppLogger.app.warning("[FinderMenu] desktop sort failed")
                NSSound.beep()
            }
        }
    }

    private func restore(_ snapshot: Snapshot, path: [FinderNativeEntry]) {
        inFinder { [weak self] finder in
            guard let self, let app = self.application else { return }
            let stable = snapshot.owner?.stillSelects(snapshot.selection) == true
            let sameWindow = snapshot.window.map { app.ownsDesktop($0) || app.element("AXFocusedWindow")?.matches($0) == true } ?? true
            AppLogger.app.debug("[FinderMenu] stable=\(stable, privacy: .public) window=\(sameWindow, privacy: .public)")
            guard sameWindow else { return }
            if stable, path.count == 2, let service = path.last,
               service.descriptor.role == "FinderExtensionTemplate", service.descriptor.identifier == "_processRequest:",
               let entries = app.selectedServices(),
               let match = service.resolveCommand(in: entries, original: []),
               match.descriptor.enabled, match.descriptor.submenu == nil,
               finder.isActive, snapshot.owner?.stillSelects(snapshot.selection) == true,
               let window = snapshot.window, app.element("AXFocusedWindow")?.matches(window) == true {
                _ = match.element.perform("AXPress")
                return
            }
            if path.count == 1, let command = path.first, command.descriptor.submenu == nil,
               command.descriptor.role != "FinderExtensionTemplate",
               stable, !["paste:", "cmdPasteExactly:", "cmdSetLabel:"].contains(command.descriptor.identifier),
               app.pressBarCommand(command.descriptor, stillValid: {
                   finder.isActive && snapshot.owner?.stillSelects(snapshot.selection) == true &&
                       (snapshot.window.map { app.hasCommandFocus($0) } ?? true)
               }) {
                AppLogger.app.debug("[FinderMenu] forwarded menu bar command")
                return
            }
            if path.count == 1, let command = path.first?.descriptor, command.role == "FinderTemplate",
               let shortcut = Self.shortcut(command.identifier, background: snapshot.background,
                                            desktop: snapshot.window?.isDesktopArea == true) {
                guard command.enabled, let owner = snapshot.owner, let window = snapshot.window else { return }
                if snapshot.background {
                    let current = app.selection(background: true, owner: owner, inspectIcons: true)?.directoryURL
                    if command.identifier == "cmdNewFolderAtMouseLocation:" {
                        // iCloud Drive can omit the directory URL. Never build a path from the title.
                        guard !snapshot.trash, !window.isTrashWindow,
                              (owner.element("AXWindow") ?? owner.ancestors().last)?.matches(window) == true,
                              Self.sameFolderTarget(original: snapshot.context?.directoryURL, current: current,
                                                    title: snapshot.backgroundTitle, currentTitle: window.string("AXTitle"))
                        else { return }
                        AppLogger.app.debug("[FinderMenu] new folder in verified Finder window")
                    } else if current != snapshot.context?.directoryURL { return }
                } else if !owner.stillSelects(snapshot.selection) { return }
                guard finder.isActive, app.hasCommandFocus(window),
                      let down = CGEvent(keyboardEventSource: nil, virtualKey: shortcut.key, keyDown: true),
                      let up = CGEvent(keyboardEventSource: nil, virtualKey: shortcut.key, keyDown: false) else { return }
                for event in [down, up] {
                    event.flags = shortcut.flags
                    event.postToPid(finder.processIdentifier)
                }
                return
            }
            let replay = Replay(snapshot: snapshot, path: path, until: self.now + 0.85)
            self.replay = replay
            self.reopen(replay, app: app, finder: finder)
        }
    }

    static func ejectTitle(for volumes: [FinderAX.EjectableVolume]) -> String {
        volumes.count == 1
            ? L10n.format("推出“%@”", volumes[0].name)
            : L10n.format("推出 %@ 个磁盘", String(volumes.count))
    }

    static func canEject(_ volumes: [URL], current: [URL?]) -> Bool {
        guard !volumes.isEmpty, volumes.count == current.count else { return false }
        return zip(volumes, current).allSatisfy { volume, selected in
            volume.isFileURL && volume.path != "/" && volume == selected?.standardizedFileURL &&
                !FinderAX.inTrash(volume)
        }
    }

    private func insertEjectItem(for volumes: [FinderAX.EjectableVolume], into menu: NSMenu) {
        let ejectItem = NSMenuItem(title: Self.ejectTitle(for: volumes), action: #selector(ejectSelection(_:)), keyEquivalent: "")
        ejectItem.target = self
        ejectItem.image = FinderMenuSymbols.image("推出")
        ejectItem.representedObject = volumes
        let openTitles = [L10n.tr("在新标签页中打开"), L10n.tr("打开")]
        if let openIndex = menu.items.firstIndex(where: { openTitles.contains($0.title) }) {
            var insertIndex = openIndex + 1
            while insertIndex < menu.items.count && menu.items[insertIndex].isAlternate {
                insertIndex += 1
            }
            if insertIndex > 0 && !menu.items[insertIndex - 1].isSeparatorItem {
                menu.insertItem(.separator(), at: insertIndex)
                insertIndex += 1
            }
            menu.insertItem(ejectItem, at: insertIndex)
            let afterIndex = insertIndex + 1
            if afterIndex < menu.items.count && !menu.items[afterIndex].isSeparatorItem {
                menu.insertItem(.separator(), at: afterIndex)
            }
        } else {
            menu.insertItem(ejectItem, at: 0)
            if menu.numberOfItems > 1 && !menu.items[1].isSeparatorItem {
                menu.insertItem(.separator(), at: 1)
            }
        }
    }

    nonisolated static func ejectVolumes(
        _ volumes: [FinderAX.EjectableVolume],
        inspectDisk: (URL) -> FinderAX.VolumeDiskInfo? = defaultInspectDisk,
        runCommand: (_ executable: String, _ arguments: [String]) -> ProcessRunResult = defaultRunEjectCommand,
        workspaceEject: (URL) throws -> Void = { try NSWorkspace.shared.unmountAndEjectDevice(at: $0) },
        volumeExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> [(FinderAX.EjectableVolume, Error)] {
        var detachedDevices: Set<String> = []
        var errors: [(FinderAX.EjectableVolume, Error)] = []
        for volume in volumes {
            if !volumeExists(volume.url) && !detachedDevices.isEmpty {
                continue
            }
            let diskInfo = volume.isLocal ? inspectDisk(volume.url) : nil
            let plan = FinderAX.ejectPlan(for: volume, diskInfo: diskInfo)
            do {
                switch plan {
                case .workspace(let url):
                    try workspaceEject(url)
                case .hdiutilDetach(let devices):
                    let pending = devices.filter { !detachedDevices.contains($0) }
                    if pending.isEmpty { continue }
                    AppLogger.app.info("[FinderMenu] eject physical-store-detach via hdiutil target=\(pending.joined(separator: ","), privacy: .public)")
                    for device in pending {
                        let result = runCommand("/usr/bin/hdiutil", ["detach", device])
                        if result.timedOut || result.exitCode != 0 {
                            throw makeEjectError(result: result, tool: "hdiutil detach", device: device)
                        }
                        detachedDevices.insert(device)
                    }
                case .diskutilEject(let devices):
                    let pending = devices.filter { !detachedDevices.contains($0) }
                    if pending.isEmpty { continue }
                    AppLogger.app.info("[FinderMenu] eject physical-store-detach via diskutil target=\(pending.joined(separator: ","), privacy: .public)")
                    for device in pending {
                        let result = runCommand("/usr/sbin/diskutil", ["eject", device])
                        if result.timedOut || result.exitCode != 0 {
                            throw makeEjectError(result: result, tool: "diskutil eject", device: device)
                        }
                        detachedDevices.insert(device)
                    }
                }
            } catch {
                errors.append((volume, error))
            }
        }
        return errors
    }

    nonisolated private static func defaultInspectDisk(url: URL) -> FinderAX.VolumeDiskInfo? {
        let result = ProcessRunner.run(
            executablePath: "/usr/sbin/diskutil",
            arguments: ["info", "-plist", url.path],
            timeout: 10
        )
        guard !result.timedOut, result.exitCode == 0 else { return nil }
        return FinderAX.parseVolumeDiskInfo(plistData: result.stdoutData)
    }

    nonisolated private static func defaultRunEjectCommand(executable: String, arguments: [String]) -> ProcessRunResult {
        ProcessRunner.run(executablePath: executable, arguments: arguments, timeout: 15)
    }

    nonisolated private static func makeEjectError(result: ProcessRunResult, tool: String, device: String) -> NSError {
        let stderr = result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
        let stdout = result.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
        let message: String
        if !stderr.isEmpty {
            message = stderr
        } else if !stdout.isEmpty {
            message = stdout
        } else if result.timedOut {
            message = "\(tool) \(device) timed out"
        } else {
            message = "\(tool) \(device) failed (exit \(result.exitCode))"
        }
        return NSError(
            domain: "com.oneboard.finder.eject",
            code: Int(result.exitCode),
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }

    @objc private func ejectSelection(_ sender: NSMenuItem) {
        guard let presenting, !presenting.ejectableVolumes.isEmpty,
              let window = presenting.window, let app = application,
              app.ownsDesktop(window) || app.element("AXFocusedWindow")?.matches(window) == true,
              Self.canEject(presenting.ejectableVolumes.map(\.url), current: presenting.selection.enumerated().map { index, row in
                  if let url = row.fileURL { return url }
                  guard let url = presenting.recovered[index], row.filename == url.lastPathComponent,
                        let owner = presenting.owner,
                        app.selection(background: true, owner: owner)?.directoryURL?.path == url.deletingLastPathComponent().path
                  else { return nil }
                  return url
              }),
              presenting.owner?.stillSelects(presenting.selection) == true,
              ejectQueue.tryEnqueue(taskId: "finder.eject") else {
            NSSound.beep()
            return
        }
        let volumes = presenting.ejectableVolumes
        Task { [ejectQueue] in
            defer { _ = ejectQueue.dequeue() }
            let failures = await Task.detached(priority: .userInitiated) { () -> [(FinderAX.EjectableVolume, Error)] in
                FinderMenuController.ejectVolumes(volumes)
            }.value
            if !failures.isEmpty {
                AppLogger.app.warning("[FinderMenu] eject failed count=\(failures.count, privacy: .public)")
                let alert = NSAlert()
                alert.messageText = failures.count == 1
                    ? L10n.format("无法推出“%@”", failures[0].0.name)
                    : L10n.format("有 %@ 个磁盘无法推出", String(failures.count))
                alert.informativeText = failures[0].1.localizedDescription
                alert.runModal()
            }
        }
    }

    static func canRecycle(_ files: [URL], current: [URL?]) -> Bool {
        guard !files.isEmpty, files.count == current.count else { return false }
        return zip(files, current).allSatisfy { file, selected in
            file.isFileURL && file.path != "/" && file == selected?.standardizedFileURL &&
                !FinderAX.inTrash(file)
        }
    }

    // Never substitute a window shortcut for a command targeting a specific folder.
    static func sameFolderTarget(original: URL?, current: URL?, title: String?, currentTitle: String) -> Bool {
        if let original { return current == original }
        return current == nil && !currentTitle.isEmpty && currentTitle == title
    }

    static func shortcut(_ identifier: String, background: Bool = false, desktop: Bool = false) -> (key: CGKeyCode, flags: CGEventFlags)? {
        if background {
            if identifier == "cmdNewFolderAtMouseLocation:", !desktop { return (45, [.maskCommand, .maskShift]) }
            return identifier == "cmdToggleViewOptions:" ? (38, .maskCommand) : nil
        }
        switch identifier {
        case "cmdRename:": return (36, [])
        case "cmdOpenInNewTab:": return (31, [.maskCommand, .maskControl])
        case "cmdOpen:": return (31, .maskCommand)
        case "cmdShowStaticInfo:": return (34, .maskCommand)
        case "cmdShowInspector:": return (34, [.maskCommand, .maskAlternate])
        case "cmdDuplicate:": return (2, .maskCommand)
        case "cmdDuplicateExactly:": return (2, [.maskCommand, .maskShift, .maskAlternate])
        case "cmdMakeAlias:": return (0, [.maskCommand, .maskControl])
        case "cmdQuickLook:": return (49, [])
        case "cmdSlideshow:": return (49, .maskAlternate)
        case "copy:": return (8, .maskCommand)
        case "cmdCopyAsPathname:": return (8, [.maskCommand, .maskAlternate])
        default: return nil
        }
    }

    private func reopen(_ request: Replay, app: FinderAX, finder: NSRunningApplication, retry: Bool = true) {
        guard replay?.until == request.until else { return }
        let snapshot = request.snapshot
        guard finder.isActive, now < request.until,
              snapshot.window.map({ app.ownsDesktop($0) || app.element("AXFocusedWindow")?.matches($0) == true }) ?? true else {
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
                event.setIntegerValueField(.mouseEventClickState, value: 1)
                event.flags = request.path.first?.eventFlags ?? []
                event.postToPid(finder.processIdentifier)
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
        guard now <= request.until, finder?.isActive == true,
              request.snapshot.window.map({ trackingWindow(menu, app: app)?.matches($0) == true }) ?? true,
              let original = request.snapshot.context,
              let entries = FinderNativeEntry.entries(menu) else { return }
        let stable = request.snapshot.owner?.stillSelects(request.snapshot.selection) == true
        if request.snapshot.background && !entries.contains(where: \.isBackgroundMarker) { return }
        if request.snapshot.background && original.directoryURL == nil {
            guard request.snapshot.window != nil, let owner = request.snapshot.owner,
                  menu.parent?.ancestors().contains(where: { $0.matches(owner) }) == true,
                  entries.contains(where: \.isBackgroundMarker), !entries.contains(where: \.isSelectionMarker)
            else { return }
        } else if !stable {
            guard let current = app.selection(background: request.snapshot.background, owner: request.snapshot.owner ?? menu.parent, inspectIcons: true),
                  current.copyTargetURLs.map(\.path).sorted() == original.copyTargetURLs.map(\.path).sorted() else {
                AppLogger.app.debug("[FinderMenu] original retained, selection unavailable")
                return
            }
        }
        // Learn passively from an already-open command menu. Never open one to sample it.
        if FinderMenuCatalog.shared.needsDiscovery(FinderScene(original)) ||
            entries.contains(where: { $0.descriptor.identifier == "executePlugInCommand:" }) ||
            request.path.last?.descriptor.role == "FinderExtensionTemplate" {
            learn(entries, context: original)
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
                guard match.descriptor.submenu == nil else { return }
                let pressed = match.element.perform("AXPress")
                AppLogger.app.debug("[FinderMenu] forwarded=\(pressed, privacy: .public)")
            } else {
                displayed = expected.children
                current = match.childEntries()
            }
        }
    }

    @objc private func cutSelection() {
        guard let files = presenting?.context?.selectedItemURLs, !files.isEmpty, files.count <= 512,
              cutQueue.tryEnqueue(taskId: "finder.cut") else { NSSound.beep(); return }
        let session = generation
        let revision = NSPasteboard.general.changeCount
        pendingCut = nil
        Task { [cutQueue] in
            defer { _ = cutQueue.dequeue() }
            let items = await Task.detached(priority: .userInitiated) {
                try? files.map(FinderMenuCut.Item.init)
            }.value
            guard generation == session, policy.enabled, NSPasteboard.general.changeCount == revision else { return }
            guard let items, let cut = FinderMenuCut.write(items, to: .general) else {
                let alert = NSAlert()
                alert.messageText = L10n.tr("无法剪切所选项目")
                alert.runModal()
                return
            }
            pendingCut = cut
        }
    }

    @objc private func pasteCut(_ sender: NSMenuItem) {
        guard let cut = pendingCut, cut.revision == sender.tag, cut.matches(.general),
              let context = presenting?.context, let directory = context.directoryURL,
              context.selectedItemURLs.isEmpty || context.selectedItemURLs == [directory],
              cutQueue.tryEnqueue(taskId: "finder.pasteCut") else { NSSound.beep(); return }
        pendingCut = nil
        let session = generation
        Task { [cutQueue] in
            defer { _ = cutQueue.dequeue() }
            guard generation == session else { return }
            let failed = await Task.detached(priority: .userInitiated) { cut.move(to: directory) }.value
            guard generation == session else { return }
            if cut.matches(.general) {
                if failed.isEmpty { NSPasteboard.general.clearContents() }
                else if policy.enabled { pendingCut = FinderMenuCut.write(failed, to: .general) }
            }
            if !failed.isEmpty {
                let alert = NSAlert()
                alert.messageText = L10n.format("有 %@ 项未移动", String(failed.count))
                alert.runModal()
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
}

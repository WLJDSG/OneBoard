import AppKit
import SwiftUI
import OSLog

@MainActor
public final class MenuBarOrganizer: NSObject, ObservableObject {
    public static let shared = MenuBarOrganizer()
    @Published var preferences: OrganizerPreferences
    @Published private(set) var items: [OrganizedMenuItem] = []
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    @Published private(set) var expanded = false
    private let dragSession = UUID().uuidString
    private let defaults: UserDefaults
    private var toggleItem: NSStatusItem?
    private var dividerItem: NSStatusItem?
    private var panel: NSPanel?
    private var menuDropWindow: NSPanel?
    @Published private(set) var panelDepartureID: CGWindowID?
    private var panelDragCancelled = false
    private var panelDragKeyMonitor: Any?
    private var panelTransition = UUID()
    private var panelAnchorX: CGFloat?
    private var panelTargetFrame: CGRect?
    private var pendingPanelToggle = false
    private var nextIdentityRefresh = Date.distantPast
    private var timer: Timer?
    private var nativeDragMonitor: Any?
    private var nativeDragLocalMonitor: Any?
    private var nativeDragItem: OrganizedMenuItem?
    private var nativeDragStart = CGPoint.zero
    private var nativeDragAnchor = CGRect.zero
    private var nativeDropBridge: OrganizerNativeDrop?
    private var nativeDropTask: Task<Void, Never>?

    private var operation: Task<Void, Never>?
    private var imageTask: Task<Void, Never>?
    private(set) var menuPreviewBackground: (image: NSImage, frame: CGRect)?
    private(set) var menuPreviewImages: [CGWindowID: NSImage] = [:]
    private var discoveryTask: Task<Void, Never>?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var activeItem: OrganizedMenuItem?
    private var interactionApplication: NSRunningApplication?
    private var dragApplication: NSRunningApplication?
    private var interactionStarted = Date.distantPast
    private var baselineWindows: Set<CGWindowID> = []
    private var returnNeighbor: CGWindowID?
    var dragging = false { didSet { MenuBarOrganizerSystem.isDraggingMenuItem = dragging } }
    private var sawMenu = false
    private var hasArranged = false
    private var retryRequired = false
    private var knownIDs: Set<CGWindowID> = []
    private var knownScreen: NSScreen?
    private var observedLayout = ""

    init(defaults: UserDefaults = .standard, initialItems: [OrganizedMenuItem] = []) {
        self.defaults = defaults
        self.preferences = OrganizerPreferences.load(from: defaults)
        self.items = initialItems
        super.init()
    }

    public func configure(toggle: NSStatusItem, divider: NSStatusItem) {
        toggleItem = toggle
        dividerItem = divider
        OrganizerStatusPersistence.seedTogglePosition(in: defaults)
        toggle.autosaveName = OrganizerStatusPersistence.toggleName
        divider.autosaveName = OrganizerStatusPersistence.dividerName
        toggle.button?.target = self
        toggle.button?.action = #selector(toggleClicked)
        toggle.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        toggle.button?.toolTip = L10n.tr("菜单栏管理")
        divider.button?.title = "│"
        divider.button?.isEnabled = false
        updateAppearance()
        setEnabled(preferences.enabled)
    }

    private var anchorItem: NSStatusItem? { MenuBarOrganizerSystem.ownItems.first?.0 ?? toggleItem }

    private var boundaryID: CGWindowID? {
        MenuBarOrganizerSystem.statusWindowID(dividerItem)
    }
    var availableKeys: Set<String> { OrganizerLayout.uniqueKeys(in: items) }
    func isHidden(_ item: OrganizedMenuItem) -> Bool {
        guard !item.isProtected else { return false }
        if let key = item.stableKey { return preferences.hiddenKeys.contains(key) }
        // 启动时第三方托管项的 AX 身份可能尚未就绪；实际已收起的图标仍须能被用户找到。
        guard preferences.enabled, let edge = boundaryID.flatMap(MenuBarOrganizerSystem.currentFrame) else { return false }
        return item.frame.maxX <= edge.minX + 1
    }
    func canConfigure(_ item: OrganizedMenuItem) -> Bool {
        !item.isProtected && item.stableKey.map { availableKeys.contains($0) } == true
    }

    func saveAppearance() {
        preferences.save(to: defaults)
        updateAppearance()
        if expanded { showPanel() }
    }

    private func updateAppearance() {
        let icon = OrganizerIcon(rawValue: preferences.icon) ?? .chevron
        let image = NSImage(systemSymbolName: icon.symbol(expanded: expanded), accessibilityDescription: L10n.tr("展开菜单栏图标"))
        image?.size = NSSize(width: 18, height: 18)
        image?.isTemplate = true
        toggleItem?.button?.image = image
    }

    func setEnabled(_ enabled: Bool) {
        preferences.enabled = enabled
        preferences.save(to: defaults)
        timer?.invalidate()
        timer = nil
        if let nativeDragMonitor { NSEvent.removeMonitor(nativeDragMonitor) }
        if let nativeDragLocalMonitor { NSEvent.removeMonitor(nativeDragLocalMonitor) }
        nativeDragMonitor = nil
        nativeDragLocalMonitor = nil
        pendingPanelToggle = false
        nativeDragItem = nil
        nativeDropBridge?.stop()
        nativeDropBridge = nil
        nativeDropTask?.cancel()
        nativeDropTask = nil
        operation?.cancel()
        imageTask?.cancel()
        discoveryTask?.cancel()
        discoveryTask = nil
        endPanelDrag()
        dismissPanel()
        hasArranged = false
        retryRequired = false
        activeItem = nil
        restoreInteractionApplication()
        dividerItem?.length = 1
        // AppKit 隐藏状态项可能清除已保存的位置；开关功能时保留用户自己的排序。
        for (item, name) in [(toggleItem, OrganizerStatusPersistence.toggleName), (dividerItem, OrganizerStatusPersistence.dividerName)] {
            let key = OrganizerStatusPersistence.positionKey(name)
            let position = defaults.object(forKey: key)
            item?.isVisible = enabled && name == OrganizerStatusPersistence.dividerName
            if let position { defaults.set(position, forKey: key) }
        }
        if !enabled { message = ""; return }
        refresh()
        let dragMask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        nativeDragMonitor = NSEvent.addGlobalMonitorForEvents(matching: dragMask) { [weak self] event in
            MainActor.assumeIsolated { self?.trackNativeDrag(event) }
        }
        nativeDragLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: dragMask) { [weak self] event in
            MainActor.assumeIsolated { self?.trackNativeDrag(event) }
            return event
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    public func stop() {
        nativeDropBridge?.stop()
        nativeDropBridge = nil
        pendingPanelToggle = false
        nativeDragItem = nil
        nativeDropBridge?.stop()
        nativeDropBridge = nil
        nativeDropTask?.cancel()
        nativeDropTask = nil
        discoveryTask?.cancel()
        discoveryTask = nil
        if let nativeDragMonitor { NSEvent.removeMonitor(nativeDragMonitor) }
        if let nativeDragLocalMonitor { NSEvent.removeMonitor(nativeDragLocalMonitor) }
        nativeDragMonitor = nil
        nativeDragLocalMonitor = nil
        operation?.cancel()
        imageTask?.cancel()
        timer?.invalidate()
        timer = nil
        dividerItem?.length = 1
        endPanelDrag()
        dismissPanel()
    }

    private func readItems() {
        var excluded: Set<CGWindowID> = []
        for control in [toggleItem, dividerItem] {
            if let number = MenuBarOrganizerSystem.statusWindowID(control) { excluded.insert(number) }
        }
        let old = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.image) })
        guard let boundaryFrame = boundaryID.flatMap(MenuBarOrganizerSystem.currentFrame) else { return }
        items = MenuBarOrganizerSystem.items(excluding: excluded).filter { item in
            // 只管理控制项所在屏幕的这一排，不跨屏拖动，也不把隐藏负坐标过滤掉。
            abs(item.frame.midY - boundaryFrame.midY) < 2
        }.map { value in
            var value = value
            value.image = value.image ?? old[value.id] ?? nil
            return value
        }
        resizePanelIfNeeded()
    }

    func refresh() {
        guard !busy else { return }
        readItems()
        retryRequired = false
        if preferences.enabled && !hasArranged { arrange(); return }
        imageTask?.cancel()
        imageTask = Task { @MainActor [weak self] in
            await MenuBarOrganizerSystem.refreshIdentities()
            guard let self, !Task.isCancelled, !self.dragging else { return }
            self.readItems()
            let images = (try? await MenuBarOrganizerSystem.images(for: self.items.filter { $0.image == nil || !self.isHidden($0) })) ?? [:]
            guard !Task.isCancelled, !self.busy, !self.dragging, self.activeItem == nil else { return }
            for index in self.items.indices { self.items[index].image = images[self.items[index].id] ?? self.items[index].image }
        }
    }

    private func tick() {
        guard preferences.enabled, !busy, !dragging, NSEvent.pressedMouseButtons == 0 else { return }
        if let activeItem {
            guard !retryRequired else { return }
            checkInteraction(activeItem)
            return
        }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else {
            dividerItem?.length = 1
            hasArranged = false
            message = L10n.tr("请开启辅助功能和屏幕录制权限后刷新。")
            return
        }
        readItems()
        let ids = Set(items.map(\.id))
        let unidentified = Set(items.filter { $0.stableKey == nil && !$0.isProtected }.map(\.id))
        let screenChanged = knownScreen != anchorItem?.button?.window?.screen
        if !hasArranged || screenChanged {
            // 失败不每秒重试并移动鼠标，等待显式刷新。
            if !retryRequired { arrange() }
        } else if !ids.subtracting(knownIDs).isEmpty || (!unidentified.isEmpty && Date() >= nextIdentityRefresh) {
            nextIdentityRefresh = Date().addingTimeInterval(5)
            reconcileNewItems(ids.subtracting(knownIDs).union(unidentified))
        } else {
            knownIDs = ids
            if let edge = boundaryID.flatMap(MenuBarOrganizerSystem.currentFrame) {
                let layout = items.map { "\($0.id):\($0.frame.maxX <= edge.minX + 1)" }.joined(separator: ",")
                if observedLayout == layout {
                    for item in items where canConfigure(item) {
                        guard let key = item.stableKey else { continue }
                        if item.frame.maxX <= edge.minX + 1 { preferences.hiddenKeys.insert(key) }
                        else { preferences.hiddenKeys.remove(key) }
                    }
                    preferences.orderedKeys = items.compactMap(\.stableKey)
                    preferences.save(to: defaults)
                }
                observedLayout = layout
            }
        }
    }

    /// 新应用/系统临时状态项出现只处理新增项，不重排已保存布局。
    private func reconcileNewItems(_ added: Set<CGWindowID>) {
        guard discoveryTask == nil else { return }
        discoveryTask = Task { @MainActor [weak self] in
            await MenuBarOrganizerSystem.refreshIdentities()
            guard let self, !Task.isCancelled else { return }
            defer { self.discoveryTask = nil }
            // 只读识别不禁用点击；交互进行中让下一次定时检查再接续。
            guard self.preferences.enabled, !self.busy, !self.dragging, self.activeItem == nil else { return }
            self.readItems()
            guard let boundaryID = self.boundaryID else { return }
            self.preferences.collectNewItems(self.items)
            self.preferences.save(to: self.defaults)
            self.knownIDs = Set(self.items.map(\.id))
            let pending = self.items.filter { added.contains($0.id) && self.canConfigure($0) && self.isHidden($0) }
            guard !pending.isEmpty else { return }
            self.run {
                for item in pending {
                    try await MenuBarOrganizerSystem.move(item, beside: boundaryID, hidden: true)
                }
                self.readItems()
            }
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        imageTask?.cancel()
        retryRequired = false
        operation = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.busy = false
                self.operation = nil
                self.resizePanelIfNeeded()
                if self.pendingPanelToggle {
                    self.pendingPanelToggle = false
                    self.togglePanel()
                }
            }
            do {
                try await action()
                self.message = ""
            } catch is CancellationError {
                if !self.preferences.enabled { self.dividerItem?.length = 1 }
            } catch {
                if !self.hasArranged { self.dividerItem?.length = 1 }
                self.traceDrag("operation failed: \(error.localizedDescription)")
                self.retryRequired = true
                self.message = error.localizedDescription
            }
        }
    }

    private func arrange() {
        guard preferences.enabled, !busy, activeItem == nil else { return }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else {
            message = L10n.tr("请开启辅助功能和屏幕录制权限后刷新。")
            dividerItem?.length = 1
            return
        }
        run { [self] in
            if !hasArranged { dividerItem?.length = 1 }
            try await MenuBarOrganizerSystem.waitForIdlePointer()
            await MenuBarOrganizerSystem.refreshIdentities()
            try Task.checkCancellation()
            readItems()
            guard let boundaryID, !items.isEmpty else { throw MenuBarOrganizerSystem.OperationError.missing }
            preferences.collectNewItems(items)
            preferences.save(to: defaults)
            // 折叠边界必须位于主入口左侧，否则首次启动会把 OneBoard 自己也收走。
            if let main = items.first(where: { $0.title == "OneBoard.Main" }),
               let dividerFrame = MenuBarOrganizerSystem.currentFrame(boundaryID) {
                let divider = OrganizedMenuItem(id: boundaryID, pid: getpid(), bundleID: Bundle.main.bundleIdentifier ?? "", title: "Divider", applicationName: "OneBoard", frame: dividerFrame)
                try await MenuBarOrganizerSystem.move(divider, beside: main.id, hidden: true)
            }
            let unique = availableKeys
            for item in items where canConfigure(item) {
                try Task.checkCancellation()
                let hidden = !item.isProtected && item.stableKey.map { unique.contains($0) && preferences.hiddenKeys.contains($0) } == true
                try await MenuBarOrganizerSystem.move(item, beside: boundaryID, hidden: hidden)
            }
            try Task.checkCancellation()
            readItems()
            if let order = preferences.orderedKeys {
                for hidden in [true, false] {
                    let group = items.filter { canConfigure($0) && isHidden($0) == hidden }
                    let sorted = group.sorted { (order.firstIndex(of: $0.stableKey!) ?? Int.max) < (order.firstIndex(of: $1.stableKey!) ?? Int.max) }
                    if group.map(\.id) != sorted.map(\.id) {
                        for item in hidden ? sorted : Array(sorted.reversed()) {
                            try await MenuBarOrganizerSystem.move(item, beside: boundaryID, hidden: hidden, force: true)
                        }
                    }
                }
            }
            guard preferences.enabled else { return }
            readItems()
            let previews = (try? await MenuBarOrganizerSystem.images(for: items)) ?? [:]
            try Task.checkCancellation()
            for index in items.indices { items[index].image = previews[items[index].id] ?? items[index].image }
            knownIDs = Set(items.map(\.id))
            knownScreen = anchorItem?.button?.window?.screen
            hasArranged = true
            message = ""
            dividerItem?.length = 10_000
            readItems()
        }
    }

    func traceDrag(_ event: String) {
        Logger(subsystem: "com.oneboard.mac", category: "MenuDrag").debug("\(event, privacy: .public) busy=\(self.busy) active=\(self.activeItem?.id ?? 0) dragging=\(self.dragging)")
    }

    func setHidden(_ item: OrganizedMenuItem, _ hidden: Bool) {
        traceDrag("hide id=\(item.id) configurable=\(canConfigure(item))")
        guard !busy, activeItem == nil, canConfigure(item), let key = item.stableKey else { return }
        if !preferences.enabled {
            if hidden { preferences.hiddenKeys.insert(key) } else { preferences.hiddenKeys.remove(key) }
            preferences.save(to: defaults)
            return
        }
        run { [self] in
            guard let boundaryID else { throw MenuBarOrganizerSystem.OperationError.missing }
            try await MenuBarOrganizerSystem.waitForIdlePointer()
            readItems()
            if let current = items.first(where: { $0.id == item.id }), current.image == nil {
                let previews = (try? await MenuBarOrganizerSystem.images(for: [current])) ?? [:]
                if let index = items.firstIndex(where: { $0.id == item.id }) { items[index].image = previews[item.id] }
            }
            try Task.checkCancellation()
            try await MenuBarOrganizerSystem.move(item, beside: boundaryID, hidden: hidden)
            try Task.checkCancellation()
            if hidden { preferences.hiddenKeys.insert(key) } else { preferences.hiddenKeys.remove(key) }
            preferences.save(to: defaults)
            if hasArranged { dividerItem?.length = 10_000 }
            readItems()
            if expanded { showPanel() }
        }
    }


    func dragPayload(_ item: OrganizedMenuItem) -> String { dragSession + ":" + String(item.id) }
    func receiveDrop(_ values: [String], hidden: Bool, before: CGWindowID? = nil) -> Bool {
        guard !busy, preferences.enabled, values.count == 1,
              values[0].hasPrefix(dragSession + ":"),
              let id = UInt32(values[0].dropFirst(dragSession.count + 1)),
              id != before,
              before == nil || items.contains(where: { $0.id == before && isHidden($0) == hidden }),
              let item = items.first(where: { $0.id == id }), canConfigure(item) else { return false }
        drop(id, hidden: hidden, before: before)
        return true
    }

    /// 只在本列表的有效投放、系统移动成功后保存分组和顺序。
    func drop(_ id: CGWindowID, hidden: Bool, before targetID: CGWindowID? = nil) {
        traceDrag("drop id=\(id) target=\(targetID ?? 0)")
        guard !busy, preferences.enabled, activeItem == nil,
              let item = items.first(where: { $0.id == id }), canConfigure(item),
              targetID != id else { return }
        let candidates = hidden ? items.filter { isHidden($0) } : menuDragPreviewItems
        let target = targetID.flatMap { target in candidates.first { $0.id == target } }
        if targetID != nil && target == nil { return }
        run { [self] in
            guard let boundaryID else { throw MenuBarOrganizerSystem.OperationError.missing }
            try await MenuBarOrganizerSystem.waitForIdlePointer()
            let last = items.last { $0.id != item.id && !isHidden($0) && canConfigure($0) }
            let destination = target?.id ?? (!hidden ? last?.id : nil) ?? boundaryID
            try await MenuBarOrganizerSystem.move(item, beside: destination, hidden: target != nil ? true : hidden, force: true)
            try Task.checkCancellation()
            if let key = item.stableKey {
                if hidden { preferences.hiddenKeys.insert(key) } else { preferences.hiddenKeys.remove(key) }
            }
            readItems()
            preferences.orderedKeys = items.compactMap(\.stableKey)
            preferences.save(to: defaults)
            if hasArranged { dividerItem?.length = 10_000 }
            readItems()
        }
    }

    /// macOS 原生菜单栏按住 Command 拖动；投到主入口后仅收纳本次拖动项。
    private func trackNativeDrag(_ event: NSEvent) {
        guard preferences.enabled,
              event.cgEvent?.getIntegerValueField(.eventSourceUserData) != MenuBarOrganizerSystem.eventMarker,
              let cgPoint = event.cgEvent?.location, let primary = NSScreen.screens.first else { return }
        let point = CGPoint(x: cgPoint.x, y: primary.frame.maxY - cgPoint.y)
        if event.type == .leftMouseDown && !dragging && event.modifierFlags.contains(.command) {
            // 状态数字可改变邻居宽度；按下时取实际位置，不能使用上一轮定时快照命中图标。
            readItems()
            nativeDragItem = items.first { canConfigure($0) && $0.frame.contains(cgPoint) }
            traceDrag("native down=\(cgPoint) candidate=\(nativeDragItem?.id ?? 0)")
            if let item = nativeDragItem, item.image == nil {
                nativeDragItem?.image = MenuBarOrganizerSystem.statusImage(item)
            }
            if nativeDragItem != nil {
                // 用户的新拖动优先于上一轮位置校验，不能因 busy 丢掉鼠标按下。
                operation?.cancel()
                nativeDropTask?.cancel()
                nativeDragStart = point
                nativeDragAnchor = anchorItem?.button?.window?.frame ?? .zero
                dragging = true
                nativeDropBridge?.stop()
                if let item = nativeDragItem, let boundaryID {
                    let rect = OrganizerDragHitRegion.collectionTarget(anchor: nativeDragAnchor)
                    let target = CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
                    nativeDropBridge = OrganizerNativeDrop(target: target, boundary: boundaryID, item: item) { [weak self] point in
                        guard let self else { return }
                        self.nativeDragItem = nil
                        self.dragging = false
                        self.nativeDropBridge = nil
                        self.showCollectionFeedback(item, at: CGPoint(x: point.x, y: primary.frame.maxY - point.y))
                        self.run { [self] in
                            // 本次原生 mouseUp 已负责移动；这里只核对位置并保存，禁止再模拟一次拖动。
                            for _ in 0..<20 {
                                try await Task.sleep(for: .milliseconds(20))
                                if let actual = MenuBarOrganizerSystem.currentFrame(item.id),
                                   let edge = MenuBarOrganizerSystem.currentFrame(boundaryID), actual.maxX <= edge.minX + 1 {
                                    if let key = item.stableKey { self.preferences.hiddenKeys.insert(key) }
                                    self.preferences.save(to: self.defaults)
                                    self.readItems()
                                    return
                                }
                            }
                            throw MenuBarOrganizerSystem.OperationError.failed
                        }
                    }
                }
            }
        }
        if event.type == .leftMouseDragged, nativeDragItem != nil {
            let rect = OrganizerDragHitRegion.collectionTarget(anchor: anchorItem?.button?.window?.frame ?? nativeDragAnchor)
            nativeDropBridge?.target = CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
        if event.type == .leftMouseUp, let item = nativeDragItem {
            nativeDropBridge?.stop()
            nativeDropBridge = nil
            nativeDragItem = nil
            dragging = false
            let target = OrganizerDragHitRegion.collectionTarget(anchor: anchorItem?.button?.window?.frame ?? nativeDragAnchor)
            traceDrag("native up=\(point) target=\(target) hit=\(target.contains(point))")
            if event.modifierFlags.contains(.command), hypot(point.x - nativeDragStart.x, point.y - nativeDragStart.y) > 4 && target.contains(point) {
                nativeDropTask = Task { @MainActor [weak self] in
                    guard let self else { return }
                    while self.busy {
                        do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
                    }
                    guard !Task.isCancelled, self.preferences.enabled else { return }
                    self.setHidden(item, true)
                }
            }
        }
    }

    private func showCollectionFeedback(_ item: OrganizedMenuItem, at point: CGPoint) {
        guard let image = item.image else { return }
        OrganizerCollectionEffect.show(image: image, at: point)
    }

    func finishDragOnMenuBar(_ item: OrganizedMenuItem, at point: NSPoint) {
        guard !panelDragCancelled, let screen = anchorItem?.button?.window?.screen,
              point.y >= screen.visibleFrame.maxY, point.y <= screen.frame.maxY else { return }
        let target = menuDragPreviewItems.first { $0.id != item.id && $0.frame.midX > point.x }
        drop(item.id, hidden: false, before: target?.id)
    }

    /// 控制项不参与设置列表，但让位预览必须包含入口的真实按钮图像。
    var menuDragPreviewItems: [OrganizedMenuItem] {
        var result = items.filter { !isHidden($0) }
        if let anchor = anchorItem, let id = MenuBarOrganizerSystem.statusWindowID(anchor),
           !result.contains(where: { $0.id == id }), let frame = MenuBarOrganizerSystem.currentFrame(id) {
            var entry = OrganizedMenuItem(id: id, pid: getpid(), bundleID: Bundle.main.bundleIdentifier ?? "",
                title: "OneBoard.Main", applicationName: "OneBoard", frame: frame)
            entry.image = MenuBarOrganizerSystem.statusImage(entry)
            result.append(entry)
        }
        return result.sorted { $0.frame.minX < $1.frame.minX }
    }

    func previewPanelDeparture(_ id: CGWindowID?) {
        guard dragging, panelDepartureID != id else { return }
        panelDepartureID = id
        resizePanelIfNeeded(duringDrag: true)
    }

    func updatePanelDrag(_ item: OrganizedMenuItem, at point: CGPoint) {
        guard dragging else { return }
        let outside = panel?.frame.insetBy(dx: -4, dy: -4).contains(point) != true
        previewPanelDeparture(outside ? item.id : nil)
        guard let window = menuDropWindow, let view = window.contentView as? OrganizerMenuDropTarget else { return }
        if window.frame.contains(point) { view.preview(item: item, at: point) }
        else { view.clearPreview() }
    }

    func beginPanelDrag() {
        dragging = true
        panelDragCancelled = false
        dragApplication = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        panelDragKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.panelDragCancelled = true }
            return event
        }
        guard let screen = anchorItem?.button?.window?.screen else { return }
        let rect = NSRect(x: screen.frame.minX, y: screen.visibleFrame.maxY,
                          width: screen.frame.width, height: screen.frame.maxY - screen.visibleFrame.maxY)
        let window = OrganizerPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .popUpMenu
        window.contentView = OrganizerMenuDropTarget(model: self)
        window.orderFrontRegardless()
        menuDropWindow = window
    }

    func endPanelDrag() {
        let dropWindow = menuDropWindow
        menuDropWindow = nil
        dragging = false
        if let panelDragKeyMonitor { NSEvent.removeMonitor(panelDragKeyMonitor) }
        panelDragKeyMonitor = nil
        if busy, let dropWindow {
            Task { @MainActor [weak self] in
                while self?.busy == true { try? await Task.sleep(for: .milliseconds(20)) }
                dropWindow.orderOut(nil)
                self?.panelDepartureID = nil
                self?.resizePanelIfNeeded()
                self?.restoreDragApplication()
            }
        } else {
            dropWindow?.orderOut(nil)
            panelDepartureID = nil
            restoreDragApplication()
        }
        resizePanelIfNeeded()
    }

    private func restoreDragApplication() {
        defer { dragApplication = nil }
        if NSApp.isActive { dragApplication?.activate() }
    }

    @objc private func toggleClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            SettingsWindowManager.shared.show(selectedTab: .menuBarOrganizer)
        } else { togglePanel() }
    }

    func togglePanel() {
        guard preferences.enabled, !dragging,
              NSApp.currentEvent?.modifierFlags.contains(.command) != true else { return }
        if busy { pendingPanelToggle.toggle(); return }
        if activeItem != nil {
            pendingPanelToggle = true
            finishInteraction()
            return
        }
        if expanded { dismissPanel(); return }
        readItems()
        showPanel()
        imageTask?.cancel()
        let snapshot = items.filter { $0.image == nil || !isHidden($0) }
        menuPreviewBackground = nil
        menuPreviewImages = [:]
        let previewItems = menuDragPreviewItems.filter { $0.frame.minX >= 0 }
        let backgroundAnchor = previewItems.first?.frame
        imageTask = Task { @MainActor [weak self] in
            guard CGPreflightScreenCaptureAccess() else { return }
            do {
                if let backgroundAnchor {
                    let background = try await MenuBarOrganizerSystem.menuBarBackground(near: backgroundAnchor, items: previewItems)
                    try Task.checkCancellation()
                    guard let self, self.expanded, !self.busy, !self.dragging else { return }
                    self.menuPreviewBackground = background.map { ($0.image, $0.frame) }
                    self.menuPreviewImages = background?.icons ?? [:]
                }
                let images = try await MenuBarOrganizerSystem.images(for: snapshot)
                try Task.checkCancellation()
                guard let self, self.expanded, !self.busy, !self.dragging, self.activeItem == nil else { return }
                for index in self.items.indices { self.items[index].image = images[self.items[index].id] ?? self.items[index].image }
            } catch is CancellationError {} catch {
                self?.message = L10n.tr("部分图标预览不可用，请刷新重试。")
            }
        }
    }

    var panelContentSize: CGSize {
        let style = OrganizerStyle(rawValue: preferences.style) ?? .rounded
        return CGSize(width: max(120, items.filter { isHidden($0) && $0.id != panelDepartureID }.reduce(CGFloat(0)) { $0 + $1.displayWidth + 4 } + 43 + style.padding * 2),
                      height: 30 + style.padding * 2)
    }

    /// 拖放成功与项目刷新共用此路径；保留当前 HostingView 和鼠标下方的原锚点。
    private func resizePanelIfNeeded(duringDrag: Bool = false) {
        guard expanded, !busy, (!dragging || duringDrag), let panel, let anchor = anchorItem?.button?.window,
              let screen = anchor.screen else { return }
        let position = OrganizerPosition(rawValue: preferences.position) ?? .icon
        let x = position == .center ? screen.frame.midX : position == .mouse ? (panelAnchorX ?? panel.frame.midX) : anchor.frame.midX
        let rect = OrganizerLayout.panelFrame(screen: screen.frame, top: anchor.frame.minY, anchorX: x, size: panelContentSize)
        guard rect != panelTargetFrame else { return }
        panelTargetFrame = rect
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrame(rect, display: true)
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
                panel.animator().setFrame(rect, display: true)
            }
        }
    }

    private func showPanel() {
        guard let anchor = anchorItem?.button?.window,
              let screen = anchor.screen else { return }
        let position = OrganizerPosition(rawValue: preferences.position) ?? .icon
        let x = position == .center ? screen.frame.midX : position == .mouse ? NSEvent.mouseLocation.x : anchor.frame.midX
        if expanded { resizePanelIfNeeded(); return }
        panelAnchorX = x
        let size = panelContentSize
        let rect = OrganizerLayout.panelFrame(screen: screen.frame, top: anchor.frame.minY, anchorX: x, size: size)
        let window = panel ?? OrganizerPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let opening = !expanded
        panelTransition = UUID()
        window.animationBehavior = .none
        window.contentView = NSHostingView(rootView: OrganizerBarView(model: self))
        window.contentView?.wantsLayer = true
        window.alphaValue = opening && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 1
        window.setFrame(rect, display: true)
        panelTargetFrame = rect
        window.orderFrontRegardless()
        panel = window
        if opening && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let reveal = CABasicAnimation(keyPath: "transform.translation.y")
            reveal.fromValue = 4
            reveal.toValue = 0
            reveal.duration = 0.15
            reveal.timingFunction = CAMediaTimingFunction(controlPoints: 0.05, 0.7, 0.1, 1)
            window.contentView?.layer?.add(reveal, forKey: "reveal")
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                window.animator().alphaValue = 1
            }
        }
        expanded = true
        updateAppearance()
        installMonitors()
    }

    private func installMonitors() {
        guard localMonitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .keyDown]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handleEvent(event) }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            Task { @MainActor in self?.handleEvent(event) }
        }
    }

    private func handleEvent(_ event: NSEvent) {
        guard activeItem == nil, !dragging, !busy else { return } // 原应用菜单生命周期由窗口消失检测管理。
        if event.type == .keyDown {
            if event.keyCode == 53 { dismissPanel() }
            return
        }
        let point = NSEvent.mouseLocation
        if panel?.frame.contains(point) == true || anchorItem?.button?.window?.frame.contains(point) == true { return }
        dismissPanel()
    }

    private func dismissPanel(animated: Bool = true) {
        let transition = UUID()
        panelTransition = transition
        if animated, expanded, !dragging, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let panel {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.1
                panel.animator().alphaValue = 0
            } completionHandler: { [weak self, weak panel] in
                MainActor.assumeIsolated {
                    guard self?.panelTransition == transition else { return }
                    panel?.orderOut(nil)
                }
            }
        } else { panel?.orderOut(nil) }
        expanded = false
        imageTask?.cancel()
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
        updateAppearance()
    }

    func activate(_ item: OrganizedMenuItem, right: Bool) {
        guard !busy, activeItem == nil else { return }
        run { [self] in
            guard let boundaryID else { throw MenuBarOrganizerSystem.OperationError.missing }
            let group = items.filter { isHidden($0) && $0.id != item.id }
            returnNeighbor = group.first(where: { $0.frame.minX > item.frame.minX })?.id
            dismissPanel(animated: false)
            // 保持其他隐藏图标折叠，仅把当前图标移动到分隔项右侧。
            baselineWindows = Set(MenuBarOrganizerSystem.windows().filter { $0[kCGWindowIsOnscreen as String] as? Bool == true }.compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
            try await MenuBarOrganizerSystem.waitForIdlePointer()
            interactionApplication = NSWorkspace.shared.frontmostApplication
            var opened = false
            defer { if !opened { restoreInteractionApplication() } }
            try await MenuBarOrganizerSystem.withHiddenPointer(restoreFocus: false) {
                try await MenuBarOrganizerSystem.move(item, beside: boundaryID, hidden: false)
                activeItem = item
                interactionStarted = Date()
                sawMenu = false
                try Task.checkCancellation()
                try await MenuBarOrganizerSystem.click(item, right: right)
            }
            opened = true
        }
    }

    private func restoreInteractionApplication() {
        defer { interactionApplication = nil }
        if NSApp.isActive { interactionApplication?.activate() }
    }

    private func checkInteraction(_ item: OrganizedMenuItem) {
        let popupVisible = MenuBarOrganizerSystem.windows().contains { window in
            guard window[kCGWindowIsOnscreen as String] as? Bool == true,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  pid == item.pid || pid == item.applicationPID,
                  let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = MenuBarOrganizerSystem.frame(window), bounds.height > 40 else { return false }
            return !baselineWindows.contains(id)
        }
        if popupVisible { sawMenu = true }
        if !popupVisible && (sawMenu || Date().timeIntervalSince(interactionStarted) > 2) { finishInteraction() }
    }

    private func finishInteraction() {
        guard let item = activeItem, !busy, NSEvent.pressedMouseButtons == 0 else { return }
        guard isHidden(item), preferences.enabled else { activeItem = nil; restoreInteractionApplication(); return }
        run { [self] in
            defer { restoreInteractionApplication() }
            guard let boundaryID else { return }
            // 仅归还临时显示的目标，不能展开全部隐藏图标。
            if MenuBarOrganizerSystem.currentFrame(item.id) != nil {
                let neighbor = returnNeighbor.flatMap { MenuBarOrganizerSystem.currentFrame($0) == nil ? nil : $0 }
                try await MenuBarOrganizerSystem.move(item, beside: neighbor ?? boundaryID, hidden: true, force: neighbor != nil)
            }
            readItems()
            try Task.checkCancellation()
            activeItem = nil
            if hasArranged { dividerItem?.length = 10_000 }
        }
    }
}

private final class OrganizerPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

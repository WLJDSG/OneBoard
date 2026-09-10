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
    private let previews = OrganizerPreviewStore()
    private var discoveryTask: Task<Void, Never>?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var interaction: OrganizerInteractionSession?
    private var interactionMonitor: Task<Void, Never>?
    private var restorationBlocked = false
    private var nextRestoreAttempt: TimeInterval = 0
    var activeItem: OrganizedMenuItem? { interaction?.item }
    var dragging = false { didSet { MenuBarOrganizerSystem.isDraggingMenuItem = dragging } }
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

    private var anchorItem: NSStatusItem? { OrganizerItemCatalog.ownItems.first?.0 ?? toggleItem }

    private var boundaryID: CGWindowID? {
        OrganizerItemCatalog.statusWindowID(dividerItem)
    }
    var availableKeys: Set<String> { OrganizerLayout.uniqueKeys(in: items) }
    func isHidden(_ item: OrganizedMenuItem) -> Bool {
        guard !item.isProtected else { return false }
        if let key = item.stableKey { return preferences.hiddenKeys.contains(key) }
        // 启动时第三方托管项的 AX 身份可能尚未就绪；实际已收起的图标仍须能被用户找到。
        guard preferences.enabled, let edge = boundaryID.flatMap(OrganizerItemCatalog.currentFrame) else { return false }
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
        interactionMonitor?.cancel()
        interactionMonitor = nil
        imageTask?.cancel()
        previews.cancelPublication()
        discoveryTask?.cancel()
        discoveryTask = nil
        endPanelDrag()
        dismissPanel()
        hasArranged = false
        retryRequired = false
        interaction = nil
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
        interaction = nil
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
        interactionMonitor?.cancel()
        interactionMonitor = nil
        imageTask?.cancel()
        previews.cancelPublication()
        timer?.invalidate()
        timer = nil
        dividerItem?.length = 1
        endPanelDrag()
        dismissPanel()
    }

    private func readItems() {
        // 单次刷新共用窗口快照，避免每个自有图标重复跨进程枚举整个桌面。
        let snapshot = OrganizerItemCatalog.windows()
        var excluded: Set<CGWindowID> = []
        for control in [toggleItem, dividerItem] {
            if let number = OrganizerItemCatalog.statusWindowID(control, in: snapshot) { excluded.insert(number) }
        }
        previews.reconcile(items)
        guard let boundary = OrganizerItemCatalog.statusWindowID(dividerItem, in: snapshot),
              let boundaryFrame = snapshot.first(where: { ($0[kCGWindowNumber as String] as? CGWindowID) == boundary }).flatMap(OrganizerItemCatalog.frame) else { return }
        items = OrganizerItemCatalog.items(excluding: excluded, in: snapshot).filter { item in
            // 只管理控制项所在屏幕的这一排，不跨屏拖动，也不把隐藏负坐标过滤掉。
            abs(item.frame.midY - boundaryFrame.midY) < 2
        }.map { value in
            var value = value
            value.image = value.image ?? previews.image(for: value)
            return value
        }
        previews.reconcile(items)
        resizePanelIfNeeded()
    }

    func refresh() {
        guard !busy else { return }
        if activeItem != nil { finishInteraction(retry: true); return }
        readItems()
        retryRequired = false
        if preferences.enabled && !hasArranged { arrange(); return }
        imageTask?.cancel()
        previews.cancelPublication()
        imageTask = Task { @MainActor [weak self] in
            await OrganizerItemCatalog.refreshIdentities()
            guard let self, !Task.isCancelled, !self.dragging else { return }
            self.readItems()
            let images = (try? await self.previews.refresh(self.items.filter { $0.image == nil || self.expanded },
                capture: OrganizerImageCapture.images(for:))) ?? [:]
            guard !Task.isCancelled, !self.busy, !self.dragging, self.activeItem == nil else { return }
            for index in self.items.indices { self.items[index].image = images[self.items[index].id] ?? self.items[index].image }
        }
    }

    private func tick() {
        guard preferences.enabled, !busy, !dragging, NSEvent.pressedMouseButtons == 0 else { return }
        if activeItem != nil { return }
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
            if let edge = boundaryID.flatMap(OrganizerItemCatalog.currentFrame) {
                recordObservedLayout(items, boundary: edge)
            }
        }
    }

    /// 只有明确结束临时交互后，系统排序快照才允许成为用户配置。
    func recordObservedLayout(_ items: [OrganizedMenuItem], boundary edge: CGRect) {
        guard activeItem == nil, !busy, !dragging else { return }
        let layout = items.map { "\($0.id):\($0.frame.maxX <= edge.minX + 1)" }.joined(separator: ",")
        if observedLayout == layout {
            let previous = preferences
            for item in items where canConfigure(item) {
                guard let key = item.stableKey else { continue }
                if item.frame.maxX <= edge.minX + 1 { preferences.hiddenKeys.insert(key) }
                else { preferences.hiddenKeys.remove(key) }
            }
            preferences.orderedKeys = items.compactMap(\.stableKey)
            if preferences != previous { preferences.save(to: defaults) }
        }
        observedLayout = layout
    }

    /// 新应用/系统临时状态项出现只处理新增项，不重排已保存布局。
    private func reconcileNewItems(_ added: Set<CGWindowID>) {
        guard discoveryTask == nil else { return }
        discoveryTask = Task { @MainActor [weak self] in
            await OrganizerItemCatalog.refreshIdentities()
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

    private func run(onFailure: (() -> Void)? = nil, _ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        imageTask?.cancel()
        previews.cancelPublication()
        retryRequired = false
        operation = Task { @MainActor [weak self] in
            guard let self else { return }
            var succeeded = false
            defer {
                self.busy = false
                self.operation = nil
                self.resizePanelIfNeeded()
                if self.pendingPanelToggle && succeeded {
                    self.pendingPanelToggle = false
                    self.togglePanel()
                } else if self.restorationBlocked || self.activeItem == nil {
                    self.pendingPanelToggle = false
                }
            }
            do {
                try await action()
                self.message = ""
                succeeded = true
            } catch is CancellationError {
                if !self.preferences.enabled { self.dividerItem?.length = 1 }
            } catch {
                if !self.hasArranged { self.dividerItem?.length = 1 }
                self.traceDrag("operation failed: \(error.localizedDescription)")
                self.retryRequired = true
                self.message = error.localizedDescription
                onFailure?()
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
            await OrganizerItemCatalog.refreshIdentities()
            try Task.checkCancellation()
            readItems()
            guard let boundaryID, !items.isEmpty else { throw MenuBarOrganizerSystem.OperationError.missing }
            preferences.collectNewItems(items)
            preferences.save(to: defaults)
            // 折叠边界必须位于主入口左侧，否则首次启动会把 OneBoard 自己也收走。
            if let main = items.first(where: { $0.title == "OneBoard.Main" }),
               let dividerFrame = OrganizerItemCatalog.currentFrame(boundaryID) {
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
            let previews = (try? await OrganizerImageCapture.images(for: items)) ?? [:]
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
                let previews = (try? await OrganizerImageCapture.images(for: [current])) ?? [:]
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
        let candidates = hidden ? items.filter { isHidden($0) } : nativeDropItems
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
                                if let actual = OrganizerItemCatalog.currentFrame(item.id),
                                   let edge = OrganizerItemCatalog.currentFrame(boundaryID), actual.maxX <= edge.minX + 1 {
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
        let target = nativeDropItems.first { $0.id != item.id && $0.frame.midX > point.x }
        drop(item.id, hidden: false, before: target?.id)
    }

    /// 原生落点包含入口本身；直接读取系统几何，不用截图覆盖菜单栏。
    var nativeDropItems: [OrganizedMenuItem] {
        var result = items.filter { !isHidden($0) }
        if let anchor = anchorItem, let id = OrganizerItemCatalog.statusWindowID(anchor),
           !result.contains(where: { $0.id == id }), let frame = OrganizerItemCatalog.currentFrame(id) {
            var entry = OrganizedMenuItem(id: id, pid: getpid(), bundleID: Bundle.main.bundleIdentifier ?? "",
                title: "OneBoard.Main", applicationName: "OneBoard", frame: frame)
            entry.image = anchor.button?.image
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

    }

    func beginPanelDrag() {
        imageTask?.cancel()
        previews.cancelPublication()
        dragging = true
        panelDragCancelled = false
        panelDragKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.panelDragCancelled = true }
            return event
        }
    }

    func endPanelDrag() {
        dragging = false
        if let panelDragKeyMonitor { NSEvent.removeMonitor(panelDragKeyMonitor) }
        panelDragKeyMonitor = nil
        panelDepartureID = nil
        resizePanelIfNeeded()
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
            finishInteraction(retry: true)
            return
        }
        if expanded { dismissPanel(); return }
        readItems()
        showPanel()
        imageTask?.cancel()
        previews.cancelPublication()
        let snapshot = items.filter { isHidden($0) }
        imageTask = Task { @MainActor [weak self] in
            guard CGPreflightScreenCaptureAccess() else { return }
            do {
                guard let self else { return }
                let images = try await self.previews.refresh(snapshot, capture: OrganizerImageCapture.images(for:))
                try Task.checkCancellation()
                guard self.expanded, !self.busy, !self.dragging, self.activeItem == nil else { return }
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
        previews.cancelPublication()
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
        updateAppearance()
    }

    func activate(_ item: OrganizedMenuItem, right: Bool) {
        guard !busy, activeItem == nil else { return }
        run(onFailure: { [weak self] in self?.showPanel() }) { [self] in
            dismissPanel(animated: false)
            guard let boundaryID, let screen = anchorItem?.button?.window?.screen,
                  let primary = NSScreen.screens.first else { throw MenuBarOrganizerSystem.OperationError.missing }
            let snapshot = OrganizerItemCatalog.windows()
            guard let boundaryFrame = OrganizerItemCatalog.currentFrame(boundaryID, in: snapshot) else {
                throw MenuBarOrganizerSystem.OperationError.missing
            }
            let boundary = OrganizedMenuItem(id: boundaryID, pid: getpid(), bundleID: "", title: "",
                applicationName: "", frame: boundaryFrame)
            let screenFrame = CGRect(x: screen.frame.minX, y: primary.frame.maxY - screen.frame.maxY,
                                     width: screen.frame.width, height: screen.frame.height)
            guard let destination = OrganizerLayout.temporaryShowDestination(item: item, boundary: boundary,
                candidates: OrganizerItemCatalog.items(excluding: [item.id, boundaryID], in: snapshot), screen: screenFrame) else {
                throw MenuBarOrganizerSystem.OperationError.missing
            }
            let group = items.filter { isHidden($0) && $0.id != item.id }
            let returnNeighbor = group.first(where: { $0.frame.minX > item.frame.minX })?.id
            // 临时插入本屏第一个可见图标左侧，归位仍使用原隐藏邻居。
            let windows = interactionWindows()
            let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            try await MenuBarOrganizerSystem.waitForIdlePointer(requireStationary: false)
            try await MenuBarOrganizerSystem.withHiddenPointer {
                try await performTemporaryInteraction(item: item, returnNeighbor: returnNeighbor, windows: windows,
                    frontmostPID: frontmostPID, prepare: {
                    try await MenuBarOrganizerSystem.move(item, beside: destination.id, hidden: destination.left, force: true, edgeInset: 0)
                    let placed = OrganizerItemCatalog.windows()
                    guard let actual = OrganizerItemCatalog.currentFrame(item.id, in: placed),
                          let edge = OrganizerItemCatalog.currentFrame(boundaryID, in: placed),
                          let anchor = OrganizerItemCatalog.currentFrame(destination.id, in: placed),
                          OrganizerLayout.temporaryFrameIsVisible(actual, boundary: edge, anchor: anchor, screen: screenFrame) else {
                        throw MenuBarOrganizerSystem.OperationError.failed
                    }
                }, click: {
                    try await MenuBarOrganizerSystem.click(item, right: right)
                })
            }
        }
    }

    func performTemporaryInteraction(item: OrganizedMenuItem, returnNeighbor: CGWindowID?,
                                     windows: [OrganizerInteractionSession.Window], frontmostPID: pid_t?,
                                     prepare: () async throws -> Void, click: () async throws -> Void) async throws {
        // 系统可能先移动窗口、再报告失败；记录必须早于任何系统写入。
        interaction = OrganizerInteractionSession(item: item, returnNeighbor: returnNeighbor, windows: windows,
            frontmostPID: frontmostPID, now: ProcessInfo.processInfo.systemUptime)
        restorationBlocked = false
        nextRestoreAttempt = 0
        observedLayout = ""
        monitorInteraction()
        do {
            try await prepare()
        } catch {
            interaction?.requestReturn()
            throw error
        }
        try Task.checkCancellation()
        interaction?.beginClick(now: ProcessInfo.processInfo.systemUptime)
        try await click()
    }

    private func interactionWindows() -> [OrganizerInteractionSession.Window] {
        OrganizerItemCatalog.windows().compactMap { window in
            guard window[kCGWindowIsOnscreen as String] as? Bool == true,
                  let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  let bounds = OrganizerItemCatalog.frame(window) else { return nil }
            return .init(id: id, pid: pid, layer: layer, frame: bounds)
        }
    }

    /// 仅交互期间观察目标菜单，闲置时没有高频窗口轮询。
    private func monitorInteraction() {
        interactionMonitor?.cancel()
        interactionMonitor = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                guard let self, self.preferences.enabled, self.interaction != nil else { return }
                guard !self.busy, !self.dragging, NSEvent.pressedMouseButtons == 0 else { continue }
                let progress = self.interaction?.observe(windows: self.interactionWindows(),
                    frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                    now: ProcessInfo.processInfo.systemUptime)
                if progress == .finished {
                    // 归位取消后仍保留观察任务；仅成功归位或显式停用才结束会话。
                    self.finishInteraction()
                }
            }
        }
    }

    private func finishInteraction(retry: Bool = false) {
        guard let item = activeItem, !busy, NSEvent.pressedMouseButtons == 0 else { return }
        guard preferences.enabled else { interaction = nil; return }
        if retry { restorationBlocked = false; nextRestoreAttempt = 0 }
        guard !restorationBlocked, ProcessInfo.processInfo.systemUptime >= nextRestoreAttempt else { return }
        nextRestoreAttempt = ProcessInfo.processInfo.systemUptime + 0.5
        run(onFailure: { [weak self] in
            self?.restorationBlocked = true
            self?.showPanel()
        }) { [self] in
            guard let boundaryID else { throw MenuBarOrganizerSystem.OperationError.missing }
            // 归位失败不能丢失会话，也不能把临时位置写为常驻；不展开整个隐藏区。
            if OrganizerItemCatalog.currentFrame(item.id) != nil {
                let neighbor = interaction?.returnNeighbor.flatMap { OrganizerItemCatalog.currentFrame($0) == nil ? nil : $0 }
                try await MenuBarOrganizerSystem.move(item, beside: neighbor ?? boundaryID, hidden: true, force: neighbor != nil)
                let snapshot = OrganizerItemCatalog.windows()
                if let actual = OrganizerItemCatalog.currentFrame(item.id, in: snapshot) {
                    guard let edge = OrganizerItemCatalog.currentFrame(boundaryID, in: snapshot),
                          actual.maxX <= edge.minX + 1 else { throw MenuBarOrganizerSystem.OperationError.failed }
                }
            }
            try Task.checkCancellation()
            interaction = nil
            observedLayout = ""
            readItems()
            if hasArranged { dividerItem?.length = 10_000 }
        }
    }

}

private final class OrganizerPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

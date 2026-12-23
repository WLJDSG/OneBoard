import AppKit
import Foundation
import OneBoardCore

/// 跨 `.bundle` 零 Swift ABI 耦合的受保护窗口协议。
/// 宿主 `OneBoardManagedWindow` / `OneBoardManagedPanel` 与插件 SDK 的 `PluginManagedWindow` / `PluginManagedPanel`
/// 共享相同的 `@objc` 选择器，使宿主 `WindowSessionCoordinator` 能统一对所有主窗口与业务子窗口施加/解除后台屏蔽。
@objc(OneBoardShieldableWindow)
public protocol OneBoardShieldableWindow: AnyObject {
    @MainActor func oneBoardSetOrderingSuppressed(_ suppressed: Bool)
    @MainActor func oneBoardIsOrderingSuppressed() -> Bool
    @MainActor func oneBoardSetExplicitClickHandler(_ handler: (() -> Void)?)
}

/// 宿主受保护常驻窗口基类：在会话屏蔽期间阻止 AppKit 自动将后台窗口提升为 key/main 或置前，
/// 用户直接点击窗口时在 `sendEvent` 派发前解除抑制并通知协调器收起未固定小弹窗，确保首击生效。
open class OneBoardManagedWindow: NSWindow, OneBoardShieldableWindow {
    private var orderingSuppressed = false
    private var explicitClickHandler: (() -> Void)?

    public var suppressAutomaticKeyOrdering: Bool {
        get { orderingSuppressed }
        set { orderingSuppressed = newValue }
    }

    public var onExplicitUserInteraction: (() -> Void)? {
        get { explicitClickHandler }
        set { explicitClickHandler = newValue }
    }

    @MainActor public func oneBoardSetOrderingSuppressed(_ suppressed: Bool) {
        orderingSuppressed = suppressed
    }

    @MainActor public func oneBoardIsOrderingSuppressed() -> Bool {
        orderingSuppressed
    }

    @MainActor public func oneBoardSetExplicitClickHandler(_ handler: (() -> Void)?) {
        explicitClickHandler = handler
    }

    open override var canBecomeKey: Bool {
        !orderingSuppressed && super.canBecomeKey
    }

    open override var canBecomeMain: Bool {
        !orderingSuppressed && super.canBecomeMain
    }

    open override func makeKeyAndOrderFront(_ sender: Any?) {
        guard !orderingSuppressed else { return }
        super.makeKeyAndOrderFront(sender)
    }

    open override func orderFront(_ sender: Any?) {
        guard !orderingSuppressed else { return }
        super.orderFront(sender)
    }

    open override func orderFrontRegardless() {
        guard !orderingSuppressed else { return }
        super.orderFrontRegardless()
    }

    open override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        if orderingSuppressed && place == .above {
            return
        }
        super.order(place, relativeTo: otherWin)
    }

    open override func sendEvent(_ event: NSEvent) {
        if orderingSuppressed {
            switch event.type {
            case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                orderingSuppressed = false
                explicitClickHandler?()
            default:
                break
            }
        }
        super.sendEvent(event)
    }
}

/// 宿主受保护常驻面板基类。
open class OneBoardManagedPanel: NSPanel, OneBoardShieldableWindow {
    private var orderingSuppressed = false
    private var explicitClickHandler: (() -> Void)?

    @MainActor public func oneBoardSetOrderingSuppressed(_ suppressed: Bool) {
        orderingSuppressed = suppressed
    }

    @MainActor public func oneBoardIsOrderingSuppressed() -> Bool {
        orderingSuppressed
    }

    @MainActor public func oneBoardSetExplicitClickHandler(_ handler: (() -> Void)?) {
        explicitClickHandler = handler
    }

    open override var canBecomeKey: Bool {
        !orderingSuppressed && super.canBecomeKey
    }

    open override var canBecomeMain: Bool {
        !orderingSuppressed && super.canBecomeMain
    }

    open override func makeKeyAndOrderFront(_ sender: Any?) {
        guard !orderingSuppressed else { return }
        super.makeKeyAndOrderFront(sender)
    }

    open override func orderFront(_ sender: Any?) {
        guard !orderingSuppressed else { return }
        super.orderFront(sender)
    }

    open override func orderFrontRegardless() {
        guard !orderingSuppressed else { return }
        super.orderFrontRegardless()
    }

    open override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        if orderingSuppressed && place == .above {
            return
        }
        super.order(place, relativeTo: otherWin)
    }

    open override func sendEvent(_ event: NSEvent) {
        if orderingSuppressed {
            switch event.type {
            case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                orderingSuppressed = false
                explicitClickHandler?()
            default:
                break
            }
        }
        super.sendEvent(event)
    }
}

/// 窗口三级角色模型：
/// - `persistent`: 主设置窗与所有业务子窗口；同级受保护，任一可见/最小化时保持 `.regular` Dock 形态。
/// - `transientPopover`: 未固定的瞬态小弹窗（日历/Mac状态/网关/待办/顶部剪贴板/快捷搜索/启动台/截图历史/主菜单）；同层互斥并沿用同一焦点快照。
/// - `referenceFloating`: 可对照或已固定悬浮窗（翻译窗、已 Pin 面板、贴图、权限引导卡等）；点外部不自动关闭，不阻塞焦点归还。
public enum OneBoardWindowRole: String, Sendable {
    case persistent
    case transientPopover
    case referenceFloating
}

/// 宿主统一窗口会话与焦点协调器（Single Source of Truth）。
@MainActor
public final class WindowSessionCoordinator: NSObject {
    public static let shared = WindowSessionCoordinator()

    enum ActivationMouseTarget: Equatable {
        case persistentWindow(ObjectIdentifier)
        case auxiliaryWindow
        case none
    }

    final class WeakWindowBox {
        weak var window: NSWindow?
        init(_ window: NSWindow) {
            self.window = window
        }
    }

    enum FocusTarget {
        case externalApp(NSRunningApplication)
        case oneBoardWindow(WeakWindowBox)
        case none
    }

    private struct Entry {
        weak var window: NSWindow?
        var role: OneBoardWindowRole
        var windowID: String
        var dismissHandler: (() -> Void)?
    }

    private let notifications: NotificationCenter
    private let workspaceNotifications: NotificationCenter?
    private var observers: [NSObjectProtocol] = []
    private var workspaceObserver: NSObjectProtocol?

    private var entries: [ObjectIdentifier: Entry] = [:]
    private var activeTransientIDs: [ObjectIdentifier] = []
    private var activePresentationIDs: Set<ObjectIdentifier> = []
    private var shieldedWindowIDs: Set<ObjectIdentifier> = []
    private var sessionSnapshot: FocusTarget?
    private var permissionFlowOrigin: FocusTarget?
    private var isPermissionFlowActive = false
    private var lastExternalApplication: NSRunningApplication?
    private var isDismissingMutuallyExclusive = false
    private var restoreGeneration: UInt64 = 0
    private var legacyAuxiliarySessionActive = false
    private var legacyDeferredClosePending = false

    private let restoreFocusHandler: (NSRunningApplication) -> Void
    private let frontmostExternalAppProvider: () -> NSRunningApplication?
    private let activeAppWindowProvider: () -> NSWindow?
    private let isAppActiveProvider: () -> Bool
    private let canRestoreFocusProvider: (() -> Bool)?
    private let activationMouseTargetProvider: (() -> ActivationMouseTarget)?
    private let activateSelfHandler: () -> Void
    private let setActivationPolicyHandler: (NSApplication.ActivationPolicy) -> Void

    nonisolated static func isExternalApplication(_ app: NSRunningApplication) -> Bool {
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return false
        }
        if let bundleID = Bundle.main.bundleIdentifier, app.bundleIdentifier == bundleID {
            return false
        }
        return true
    }

    nonisolated static func defaultRestoreFocus(to app: NSRunningApplication) {
        guard !app.isTerminated else { return }
        if NSApp != nil {
            NSApp.yieldActivation(to: app)
        }
        if !app.activate(from: .current, options: []) {
            app.activate(options: [])
        }
    }

    nonisolated static func defaultActivateSelf() {
        guard NSApp != nil else { return }
        // 仅激活当前进程，不传 .activateAllWindows，配合窗口屏蔽避免拉起后台常驻窗口。
        NSRunningApplication.current.activate(options: .activateIgnoringOtherApps)
    }

    nonisolated static func defaultSetActivationPolicy(_ policy: NSApplication.ActivationPolicy) {
        guard NSApp != nil, NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
    }

    init(
        notifications: NotificationCenter = .default,
        workspaceNotifications: NotificationCenter? = NSWorkspace.shared.notificationCenter,
        restoreFocusHandler: @escaping (NSRunningApplication) -> Void = WindowSessionCoordinator.defaultRestoreFocus(to:),
        frontmostExternalAppProvider: @escaping () -> NSRunningApplication? = {
            guard let front = NSWorkspace.shared.frontmostApplication,
                  WindowSessionCoordinator.isExternalApplication(front) else {
                return nil
            }
            return front
        },
        activeAppWindowProvider: @escaping () -> NSWindow? = {
            guard NSApp != nil else { return nil }
            return NSApp.keyWindow ?? NSApp.mainWindow
        },
        isAppActiveProvider: @escaping () -> Bool = {
            NSApp == nil || NSApp.isActive
        },
        canRestoreFocusProvider: (() -> Bool)? = nil,
        activationMouseTargetProvider: (() -> ActivationMouseTarget)? = nil,
        activateSelfHandler: @escaping () -> Void = WindowSessionCoordinator.defaultActivateSelf,
        setActivationPolicyHandler: @escaping (NSApplication.ActivationPolicy) -> Void = WindowSessionCoordinator.defaultSetActivationPolicy
    ) {
        self.notifications = notifications
        self.workspaceNotifications = workspaceNotifications
        self.restoreFocusHandler = restoreFocusHandler
        self.frontmostExternalAppProvider = frontmostExternalAppProvider
        self.activeAppWindowProvider = activeAppWindowProvider
        self.isAppActiveProvider = isAppActiveProvider
        self.canRestoreFocusProvider = canRestoreFocusProvider
        self.activationMouseTargetProvider = activationMouseTargetProvider
        self.activateSelfHandler = activateSelfHandler
        self.setActivationPolicyHandler = setActivationPolicyHandler
        self.lastExternalApplication = frontmostExternalAppProvider()
        super.init()
        installObservers()
    }

    deinit {
        for observer in observers {
            notifications.removeObserver(observer)
        }
        if let workspaceObserver, let workspaceNotifications {
            workspaceNotifications.removeObserver(workspaceObserver)
        }
    }

    // MARK: - 只读诊断状态（供测试与日志使用）

    public var hasActiveSession: Bool {
        sessionSnapshot != nil || legacyAuxiliarySessionActive
    }

    public var hasActivePermissionFlow: Bool {
        isPermissionFlowActive
    }

    public var isWindowShielded: (NSWindow) -> Bool {
        { [weak self] window in
            self?.shieldedWindowIDs.contains(ObjectIdentifier(window)) == true
        }
    }

    public var shouldUseRegularActivationPolicy: Bool {
        pruneDeallocatedEntries()
        return entries.values.contains { entry in
            guard entry.role == .persistent, let window = entry.window else { return false }
            return window.isVisible || window.isMiniaturized
        }
    }

    // MARK: - 注册与角色管理

    public func register(
        window: NSWindow,
        role: OneBoardWindowRole,
        windowID: String,
        dismissHandler: (() -> Void)? = nil
    ) {
        pruneDeallocatedEntries()
        let id = ObjectIdentifier(window)
        let resolvedDismiss = dismissHandler ?? entries[id]?.dismissHandler
        entries[id] = Entry(window: window, role: role, windowID: windowID, dismissHandler: resolvedDismiss)

        if role == .persistent {
            setExplicitClickHandler(on: window) { [weak self, weak window] in
                guard let self, let window else { return }
                self.handleExplicitClickOnPersistentWindow(window)
            }
        }
        syncDockActivationPolicy()
    }

    public func unregister(window: NSWindow) {
        let id = ObjectIdentifier(window)
        setOrderingSuppressed(false, on: window)
        setExplicitClickHandler(on: window, handler: nil)
        entries.removeValue(forKey: id)
        activeTransientIDs.removeAll { $0 == id }
        activePresentationIDs.remove(id)
        shieldedWindowIDs.remove(id)
        syncDockActivationPolicy()
    }

    public func updateRole(window: NSWindow, role: OneBoardWindowRole) {
        let id = ObjectIdentifier(window)
        guard var entry = entries[id] else {
            register(window: window, role: role, windowID: window.identifier?.rawValue ?? "window.\(id.hashValue)")
            return
        }
        let previousRole = entry.role
        entry.role = role
        entries[id] = entry

        if previousRole == .transientPopover && role != .transientPopover {
            activeTransientIDs.removeAll { $0 == id }
        } else if previousRole != .transientPopover && role == .transientPopover && window.isVisible {
            if !activeTransientIDs.contains(id) {
                activeTransientIDs.append(id)
            }
        }
        if role == .persistent {
            setExplicitClickHandler(on: window) { [weak self, weak window] in
                guard let self, let window else { return }
                self.handleExplicitClickOnPersistentWindow(window)
            }
        }
        syncDockActivationPolicy()
    }

    public func registeredRole(of window: NSWindow) -> OneBoardWindowRole? {
        entries[ObjectIdentifier(window)]?.role
    }

    // MARK: - 会话呈现与焦点归还

    public func beginPresentation(
        for window: NSWindow,
        role: OneBoardWindowRole,
        activateApp: Bool = true
    ) {
        pruneDeallocatedEntries()
        let targetID = ObjectIdentifier(window)
        if entries[targetID] == nil {
            register(window: window, role: role, windowID: window.identifier?.rawValue ?? "window.\(targetID.hashValue)")
        } else if entries[targetID]?.role != role {
            updateRole(window: window, role: role)
        }

        restoreGeneration &+= 1
        legacyDeferredClosePending = false

        // 仅在会话开始时快照一次原焦点；弹窗互斥切换沿用同一份快照。
        if sessionSnapshot == nil {
            let allowTransientOrigin = false
            sessionSnapshot = captureCurrentFocusTarget(excluding: window, allowTransient: allowTransientOrigin)
        }

        // 未固定瞬态小弹窗互相互斥，沿用同一份会话快照。
        if role == .transientPopover {
            dismissOtherTransientPopovers(except: targetID)
        }

        if activateApp {
            shieldPersistentWindows(except: targetID)
        }

        unshieldWindow(window)
        activePresentationIDs.insert(targetID)
        if role == .transientPopover {
            activeTransientIDs.removeAll { $0 == targetID }
            activeTransientIDs.append(targetID)
        }

        if window.isMiniaturized {
            window.deminiaturize(nil)
        }

        if activateApp {
            window.makeKeyAndOrderFront(nil)
            activateSelfHandler()
            orderBackShieldedWindows()
            AppLogger.app.debug("[WindowSessionCoordinator] unifiedSession.v1 present role=\(role.rawValue) id=\(self.entries[targetID]?.windowID ?? "unknown")")
        } else {
            window.orderFrontRegardless()
        }

        syncDockActivationPolicy()
    }

    public func endPresentation(for window: NSWindow, restoreFocus: Bool = true) {
        pruneDeallocatedEntries()
        let targetID = ObjectIdentifier(window)
        activeTransientIDs.removeAll { $0 == targetID }
        activePresentationIDs.remove(targetID)
        syncDockActivationPolicy()

        if isDismissingMutuallyExclusive || !restoreFocus {
            return
        }

        // 若仍有其他未固定瞬态小弹窗可见，暂不归还焦点。
        if hasActiveVisibleTransientPopover() {
            return
        }

        restoreSessionSnapshot()
    }

    /// 用户直接点击任意受保护后台常驻窗口：立即收起未固定瞬态小弹窗并解除该窗口屏蔽，确保首击生效。
    public func handleExplicitClickOnPersistentWindow(_ window: NSWindow) {
        restoreGeneration &+= 1
        legacyDeferredClosePending = false
        legacyAuxiliarySessionActive = false
        dismissOtherTransientPopovers(except: nil)
        sessionSnapshot = nil
        unshieldWindow(window)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard !self.hasActiveVisibleTransientPopover(), !self.isPermissionFlowActive else { return }
            self.clearAllShields()
        }
    }

    // MARK: - 权限流程发起方快照

    /// 开始权限请求、跳转系统设置、安装/卸载 Helper 或弹出系统授权框前记录发起方。
    public func beginPermissionFlow(explicitOrigin: NSWindow? = nil) {
        pruneDeallocatedEntries()
        if isPermissionFlowActive && permissionFlowOrigin != nil {
            // 已在权限流程中（例如 PermissionGuideWindowManager.show 内部再调 openPrivacySetting），保留最初发起方。
            return
        }
        isPermissionFlowActive = true

        if let explicitOrigin, explicitOrigin.isVisible || explicitOrigin.isMiniaturized {
            permissionFlowOrigin = .oneBoardWindow(WeakWindowBox(explicitOrigin))
            shieldPersistentWindows(except: ObjectIdentifier(explicitOrigin))
            return
        }

        let captured = captureCurrentFocusTarget(excluding: nil, allowTransient: true)
        switch captured {
        case .oneBoardWindow(let box):
            permissionFlowOrigin = .oneBoardWindow(box)
            if let win = box.window {
                shieldPersistentWindows(except: ObjectIdentifier(win))
            }
        case .externalApp(let app):
            permissionFlowOrigin = .externalApp(app)
            shieldPersistentWindows(except: nil)
        case .none:
            // 若当前是从已打开的瞬态小弹窗发起且该弹窗正处于活跃态，优先回到该弹窗；否则回退会话快照。
            if let activeTransient = activeTransientIDs.last.flatMap({ entries[$0]?.window }),
               activeTransient.isVisible {
                permissionFlowOrigin = .oneBoardWindow(WeakWindowBox(activeTransient))
            } else if let snapshot = sessionSnapshot {
                permissionFlowOrigin = snapshot
            } else {
                permissionFlowOrigin = .none
            }
            shieldPersistentWindows(except: nil)
        }
    }

    /// 权限流程完成、取消或系统设置关闭后，仅恢复发起方窗口或外部应用，绝不唤醒后台设置窗或其他子窗口。
    public func completePermissionFlow(restoreOrigin: Bool = true) {
        pruneDeallocatedEntries()
        let origin = permissionFlowOrigin
        permissionFlowOrigin = nil
        isPermissionFlowActive = false

        guard restoreOrigin, let origin else {
            if !hasActiveVisibleTransientPopover() && !legacyAuxiliarySessionActive {
                clearAllShields()
            }
            return
        }

        switch origin {
        case .oneBoardWindow(let box):
            if let win = box.window, win.isVisible || win.isMiniaturized {
                let role = entries[ObjectIdentifier(win)]?.role ?? .persistent
                beginPresentation(for: win, role: role, activateApp: true)
                return
            }
            // 原小弹窗已关闭时，若仍有会话快照则归还给快照。
            if sessionSnapshot != nil {
                restoreSessionSnapshot()
            } else {
                clearAllShields()
            }
        case .externalApp(let app):
            guard !app.isTerminated else {
                clearAllShields()
                return
            }
            if isCanRestoreFocusAllowed() {
                orderBackShieldedWindows()
                restoreFocusHandler(app)
                scheduleShieldClearFallback()
            } else {
                clearAllShields()
            }
        case .none:
            if !hasActiveVisibleTransientPopover() && !legacyAuxiliarySessionActive {
                clearAllShields()
            }
        }
    }

    // MARK: - Dock 激活策略统一计算

    public func syncDockActivationPolicy() {
        let target: NSApplication.ActivationPolicy = shouldUseRegularActivationPolicy ? .regular : .accessory
        setActivationPolicyHandler(target)
    }

    // MARK: - 应用级事件与兼容通知

    func handleApplicationWillBecomeActive() {
        switch resolveActivationMouseTarget() {
        case .persistentWindow(let id):
            if let window = entries[id]?.window {
                handleExplicitClickOnPersistentWindow(window)
            }
        case .auxiliaryWindow:
            shieldPersistentWindows(except: nil)
        case .none:
            if hasActiveSession || isPermissionFlowActive || !shieldedWindowIDs.isEmpty {
                orderBackShieldedWindows()
            }
        }
    }

    func handleApplicationDidBecomeActive() {
        guard hasActiveSession || isPermissionFlowActive || !shieldedWindowIDs.isEmpty else { return }
        orderBackShieldedWindows()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.hasActiveSession || self.isPermissionFlowActive || !self.shieldedWindowIDs.isEmpty else { return }
            self.orderBackShieldedWindows()
        }
    }

    func handleApplicationDidResignActive() {
        if hasActiveVisibleTransientPopover() || isPermissionFlowActive {
            restoreGeneration &+= 1
            legacyDeferredClosePending = false
            return
        }
        clearSessionAndShields()
    }

    private func handleLegacyWillActivateAuxiliaryWindow() {
        restoreGeneration &+= 1
        legacyDeferredClosePending = false
        if sessionSnapshot == nil {
            let captured = captureCurrentFocusTarget(excluding: nil, allowTransient: false)
            if case .oneBoardWindow(let box) = captured, let win = box.window,
               entries[ObjectIdentifier(win)]?.role == .persistent, isAppActiveProvider(), win.isKeyWindow {
                // 主设置窗或子窗口本身已在前台焦点时，不把它们误踢到后台。
                return
            }
            sessionSnapshot = captured
        }
        legacyAuxiliarySessionActive = true
        shieldPersistentWindows(except: nil)
    }

    private func handleLegacyDidCloseAuxiliaryWindow(restoreFocus: Bool, deferred: Bool) {
        guard legacyAuxiliarySessionActive || sessionSnapshot != nil else { return }
        if !deferred && !restoreFocus {
            restoreGeneration &+= 1
            legacyDeferredClosePending = false
            orderBackShieldedWindows()
            return
        }
        func finish(expectedGeneration: UInt64?) {
            if let expectedGeneration, expectedGeneration != restoreGeneration { return }
            legacyDeferredClosePending = false
            guard legacyAuxiliarySessionActive || sessionSnapshot != nil else { return }
            if hasActiveVisibleTransientPopover() || hasOtherUnregisteredVisibleInteractiveWindow() {
                return
            }
            if !restoreFocus {
                orderBackShieldedWindows()
                return
            }
            restoreSessionSnapshot()
        }
        if deferred {
            let generation = restoreGeneration
            guard !legacyDeferredClosePending else { return }
            legacyDeferredClosePending = true
            DispatchQueue.main.async { [weak self] in
                guard self != nil else { return }
                finish(expectedGeneration: generation)
            }
        } else {
            restoreGeneration &+= 1
            legacyDeferredClosePending = false
            finish(expectedGeneration: nil)
        }
    }

    // MARK: - 内部辅助方法

    private func captureCurrentFocusTarget(excluding: NSWindow?, allowTransient: Bool) -> FocusTarget {
        if let external = frontmostExternalAppProvider() {
            lastExternalApplication = external
            return .externalApp(external)
        }
        if let active = activeAppWindowProvider(),
           active !== excluding,
           active.isVisible,
           !active.isMiniaturized {
            let role = entries[ObjectIdentifier(active)]?.role
            if role == .persistent || role == .referenceFloating || (allowTransient && role == .transientPopover) {
                return .oneBoardWindow(WeakWindowBox(active))
            }
            // 未注册但可见的自身窗口也应记录为 OneBoard 窗口，绝不误跳回旧外部 App。
            if role == nil {
                return .oneBoardWindow(WeakWindowBox(active))
            }
        }
        return .none
    }

    private func restoreSessionSnapshot() {
        guard let snapshot = sessionSnapshot else {
            legacyAuxiliarySessionActive = false
            clearAllShields()
            return
        }

        switch snapshot {
        case .externalApp(let app):
            guard isCanRestoreFocusAllowed() else {
                legacyAuxiliarySessionActive = false
                sessionSnapshot = nil
                clearAllShields()
                return
            }
            orderBackShieldedWindows()
            sessionSnapshot = nil
            legacyAuxiliarySessionActive = false
            let target = (!app.isTerminated ? app : validLastExternalApplication())
            if let target {
                restoreFocusHandler(target)
                scheduleShieldClearFallback()
            } else {
                clearAllShields()
            }
        case .oneBoardWindow(let box):
            sessionSnapshot = nil
            legacyAuxiliarySessionActive = false
            if let origin = box.window, origin.isVisible, !origin.isMiniaturized {
                unshieldWindow(origin)
                origin.makeKeyAndOrderFront(nil)
            }
            clearAllShields()
        case .none:
            sessionSnapshot = nil
            legacyAuxiliarySessionActive = false
            clearAllShields()
        }
    }

    private func dismissOtherTransientPopovers(except excludedID: ObjectIdentifier?) {
        let targets = activeTransientIDs.filter { $0 != excludedID }
        guard !targets.isEmpty else { return }
        let previousFlag = isDismissingMutuallyExclusive
        isDismissingMutuallyExclusive = true
        defer { isDismissingMutuallyExclusive = previousFlag }

        for id in targets {
            activeTransientIDs.removeAll { $0 == id }
            activePresentationIDs.remove(id)
            guard let entry = entries[id], let window = entry.window, window.isVisible else { continue }
            if let dismiss = entry.dismissHandler {
                dismiss()
            } else {
                window.orderOut(nil)
            }
        }
    }

    private func shieldPersistentWindows(except excludedID: ObjectIdentifier?) {
        pruneDeallocatedEntries()
        for (id, entry) in entries where entry.role == .persistent && id != excludedID {
            guard let window = entry.window, window.isVisible, !window.isMiniaturized else { continue }
            setOrderingSuppressed(true, on: window)
            shieldedWindowIDs.insert(id)
            window.orderBack(nil)
        }
    }

    private func unshieldWindow(_ window: NSWindow) {
        let id = ObjectIdentifier(window)
        setOrderingSuppressed(false, on: window)
        shieldedWindowIDs.remove(id)
    }

    private func orderBackShieldedWindows() {
        pruneDeallocatedEntries()
        for id in shieldedWindowIDs {
            guard let window = entries[id]?.window, window.isVisible, !window.isMiniaturized else { continue }
            window.orderBack(nil)
        }
    }

    private func clearAllShields() {
        for id in shieldedWindowIDs {
            if let window = entries[id]?.window {
                setOrderingSuppressed(false, on: window)
            }
        }
        shieldedWindowIDs.removeAll()
    }

    private func clearSessionAndShields() {
        sessionSnapshot = nil
        legacyAuxiliarySessionActive = false
        legacyDeferredClosePending = false
        restoreGeneration &+= 1
        clearAllShields()
    }

    private func scheduleShieldClearFallback() {
        let generation = restoreGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.restoreGeneration == generation else { return }
            guard !self.hasActiveVisibleTransientPopover(), !self.isPermissionFlowActive else { return }
            self.clearAllShields()
        }
    }

    private func hasActiveVisibleTransientPopover() -> Bool {
        activeTransientIDs.contains { id in
            guard let entry = entries[id], entry.role == .transientPopover,
                  let window = entry.window else { return false }
            return window.isVisible && !window.isMiniaturized
        }
    }

    /// 仅检查尚未迁移注册到协调器的外部辅助窗口，绝不把后台 `.persistent` 或 `.referenceFloating` 算作阻塞。
    private func hasOtherUnregisteredVisibleInteractiveWindow() -> Bool {
        guard NSApp != nil else { return false }
        return NSApp.windows.contains { win in
            let id = ObjectIdentifier(win)
            if let entry = entries[id] {
                return entry.role == .transientPopover && win.isVisible && !win.isMiniaturized
            }
            guard win.isVisible, !win.isMiniaturized, win.alphaValue > 0.01, win.canBecomeKey else { return false }
            let className = NSStringFromClass(type(of: win))
            return !className.contains("StatusBar") && !className.contains("CarbonMenu")
        }
    }

    private func isCanRestoreFocusAllowed() -> Bool {
        if let canRestoreFocusProvider {
            return canRestoreFocusProvider()
        }
        guard NSApp == nil || (NSApp.isActive && NSApp.modalWindow == nil) else { return false }
        if NSApp != nil,
           let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           frontPID != ProcessInfo.processInfo.processIdentifier {
            return false
        }
        return true
    }

    private func validLastExternalApplication() -> NSRunningApplication? {
        guard let lastExternalApplication, !lastExternalApplication.isTerminated else { return nil }
        return lastExternalApplication
    }

    private func resolveActivationMouseTarget() -> ActivationMouseTarget {
        if let activationMouseTargetProvider {
            return activationMouseTargetProvider()
        }
        guard NSApp != nil, NSEvent.pressedMouseButtons != 0 else { return .none }
        let hitNumber = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        guard hitNumber > 0 else { return .none }
        for (id, entry) in entries {
            guard let window = entry.window, window.windowNumber == hitNumber else { continue }
            return entry.role == .persistent ? .persistentWindow(id) : .auxiliaryWindow
        }
        if NSApp.windows.contains(where: { $0.windowNumber == hitNumber }) {
            return .auxiliaryWindow
        }
        return .none
    }

    private func pruneDeallocatedEntries() {
        let deadIDs = entries.compactMap { $0.value.window == nil ? $0.key : nil }
        for id in deadIDs {
            entries.removeValue(forKey: id)
            activeTransientIDs.removeAll { $0 == id }
            activePresentationIDs.remove(id)
            shieldedWindowIDs.remove(id)
        }
    }

    private func setOrderingSuppressed(_ suppressed: Bool, on window: NSWindow) {
        if let shieldable = window as? OneBoardShieldableWindow {
            shieldable.oneBoardSetOrderingSuppressed(suppressed)
        } else {
            let selector = NSSelectorFromString("oneBoardSetOrderingSuppressed:")
            if window.responds(to: selector) {
                typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
                let imp = window.method(for: selector)
                unsafeBitCast(imp, to: Setter.self)(window, selector, suppressed)
            }
        }
    }

    private func setExplicitClickHandler(on window: NSWindow, handler: (() -> Void)?) {
        if let shieldable = window as? OneBoardShieldableWindow {
            shieldable.oneBoardSetExplicitClickHandler(handler)
        } else {
            let selector = NSSelectorFromString("oneBoardSetExplicitClickHandler:")
            if window.responds(to: selector) {
                let block = handler.map { $0 as @convention(block) () -> Void }
                window.perform(selector, with: block)
            }
        }
    }

    private func installObservers() {
        if let workspaceNotifications {
            workspaceObserver = workspaceNotifications.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: nil
            ) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated {
                    guard let self, let app, Self.isExternalApplication(app) else { return }
                    self.lastExternalApplication = app
                }
            }
        }

        observers.append(notifications.addObserver(
            forName: NSApplication.willBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleApplicationWillBecomeActive() }
        })

        observers.append(notifications.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleApplicationDidBecomeActive() }
        })

        observers.append(notifications.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleApplicationDidResignActive() }
        })

        observers.append(notifications.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            let sender = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, let sender,
                      self.shieldedWindowIDs.contains(ObjectIdentifier(sender)),
                      sender.isVisible, !sender.isMiniaturized else { return }
                sender.orderBack(nil)
            }
        })

        observers.append(notifications.addObserver(
            forName: NSWindow.didBecomeMainNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            let sender = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, let sender,
                      self.shieldedWindowIDs.contains(ObjectIdentifier(sender)),
                      sender.isVisible, !sender.isMiniaturized else { return }
                sender.orderBack(nil)
            }
        })

        observers.append(notifications.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            let sender = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, let sender else { return }
                let id = ObjectIdentifier(sender)
                if self.entries[id] != nil {
                    self.activeTransientIDs.removeAll { $0 == id }
                    self.activePresentationIDs.remove(id)
                    self.shieldedWindowIDs.remove(id)
                    DispatchQueue.main.async { [weak self] in
                        self?.syncDockActivationPolicy()
                    }
                }
                if self.legacyAuxiliarySessionActive, !self.shieldedWindowIDs.contains(id) {
                    self.handleLegacyDidCloseAuxiliaryWindow(restoreFocus: true, deferred: true)
                }
            }
        })

        // 兼容历史通知名（第三方或尚未完全迁移的插件）
        for auxName in ["OneBoardWillActivateAuxiliaryWindow", "com.oneboard.willActivateAuxiliaryWindow", "oneBoardWillActivateAuxiliaryWindow"] {
            observers.append(notifications.addObserver(
                forName: Notification.Name(auxName),
                object: nil,
                queue: nil
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleLegacyWillActivateAuxiliaryWindow() }
            })
        }
        for closeName in ["OneBoardDidCloseAuxiliaryWindow", "com.oneboard.didCloseAuxiliaryWindow"] {
            observers.append(notifications.addObserver(
                forName: Notification.Name(closeName),
                object: nil,
                queue: nil
            ) { [weak self] note in
                let restoreFocus = (note.userInfo?["restoreFocus"] as? Bool) ?? true
                MainActor.assumeIsolated {
                    self?.handleLegacyDidCloseAuxiliaryWindow(restoreFocus: restoreFocus, deferred: false)
                }
            })
        }
        observers.append(notifications.addObserver(
            forName: Notification.Name("OneBoardBringSettingsToFrontIfVisible"),
            object: nil,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.isPermissionFlowActive {
                    self.completePermissionFlow(restoreOrigin: true)
                }
            }
        })
    }
}

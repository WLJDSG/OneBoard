import AppKit
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// 屏幕时光机低功耗事件驱动采集器：
/// - 绝不固定 FPS 轮询，仅在前台应用切换或定时静默检查（带 3s 最小间隔）时触发
/// - 先算 64-bit 感知哈希，汉明距离 < 6 直接丢弃
/// - 严格跳过 OneBoard 自身窗口、密码安全输入态、无痕浏览器窗口及隐私 App 黑名单
@MainActor
final class ScreenMemoryCaptureScheduler: ObservableObject {
    static let shared = ScreenMemoryCaptureScheduler()

    nonisolated static let enabledDefaultsKey = "screenMemory.enabled"
    nonisolated static let retentionDaysDefaultsKey = "screenMemory.retentionDays"
    nonisolated static let sessionRetentionDaysDefaultsKey = "screenMemory.sessionRetentionDays"
    nonisolated static let blacklistDefaultsKey = "screenMemory.blacklistBundleIDs"
    // 自适应探测与存储闸门（全部可在设置页覆盖）
    nonisolated static let probeIdleIntervalKey = "screenMemory.probeIdleInterval"      // 静止探测间隔，默认 20s
    nonisolated static let probeActiveIntervalKey = "screenMemory.probeActiveInterval"  // 变化探测间隔，默认 1s
    nonisolated static let dailyBudgetMBKey = "screenMemory.dailyBudgetMB"              // 日预算，默认 120MB
    nonisolated static let hardCapGBKey = "screenMemory.hardCapGB"                      // 硬上限，默认 2GB
    nonisolated static let captureQualityKey = "screenMemory.captureQuality"            // HEIC 质量，默认 0.55
    nonisolated static let inputIntentEnabledKey = "screenMemory.inputIntentEnabled"    // 输入意图采集，默认开
    nonisolated static let inputBurstGapKey = "screenMemory.inputBurstGap"              // 连续操作判定间隔，默认 3s
    nonisolated static let fastScrollThresholdKey = "screenMemory.fastScrollThreshold"  // 快滑位移阈值，默认 12

    nonisolated static func probeIdleInterval() -> TimeInterval {
        let v = UserDefaults.standard.double(forKey: probeIdleIntervalKey)
        return v > 0 ? v : 20
    }
    nonisolated static func probeActiveInterval() -> TimeInterval {
        let v = UserDefaults.standard.double(forKey: probeActiveIntervalKey)
        return v > 0 ? v : 1
    }
    nonisolated static func inputBurstGap() -> TimeInterval {
        let v = UserDefaults.standard.double(forKey: inputBurstGapKey)
        return v > 0 ? v : 3
    }
    nonisolated static func fastScrollThreshold() -> Int {
        let v = UserDefaults.standard.integer(forKey: fastScrollThresholdKey)
        return v > 0 ? v : 12
    }

    nonisolated static let defaultBlacklist = ScreenMemoryWindowPolicy.defaultBlacklist
    nonisolated static func isOwnAppBundleID(_ bundleID: String) -> Bool {
        ScreenMemoryWindowPolicy.isOwnAppBundleID(bundleID)
    }

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledDefaultsKey)
            if isEnabled { startIfPermitted() } else { stop() }
        }
    }
    @Published private(set) var pausedUntil: Date?
    @Published private(set) var lastCapturedAt: Date?

    private var appSwitchObserver: NSObjectProtocol?
    private var captureGeneration: UInt64 = 0
    private var pruneTimer: Timer?
    private var probeTimer: Timer?
    private var lastCaptureTimestamp: Date = .distantPast
    private var lastHashes: [CGDirectDisplayID: UInt64] = [:]
    private var lastProbeHashes: [CGDirectDisplayID: UInt64] = [:]
    private struct OCRFrame: Sendable {
        let frameID: String
        let appName: String
        let windowTitle: String
        let image: CGImage
    }
    /// 由主线程管理排队和出队，首项包含正在识别的帧。停用采集后已入库的帧继续按序收尾。
    private var pendingOCR: [OCRFrame] = []

    // 自适应：连续变化计数决定探测频率；快滑/慢滑判定；输入突发段。
    private var consecutiveChanges = 0
    private var lastScrollDirectionChange: Date = .distantPast
    private var inputBurstStart: Date?
    private var lastInputEvent: Date = .distantPast
    private var pendingInputText: String = ""
    private var inputEventTap: CFMachPort?
    private var inputTapRunLoopSource: CFRunLoopSource?
    // 目录基线、预算检查和写入按顺序执行，启动和首次采集共用同一次目录统计。
    private nonisolated static let storageQueue = DispatchQueue(label: "com.oneboard.screenMemory.storage", qos: .utility)
    nonisolated(unsafe) private static var writeDayStamp: String = ""
    nonisolated(unsafe) private static var writtenTodayBytes: Int64 = 0
    nonisolated(unsafe) private static var cachedDirectoryBytes: Int64 = 0

    private init() {
        self.isEnabled = UserDefaults.standard.bool(forKey: Self.enabledDefaultsKey)
    }

    var isPaused: Bool {
        guard let pausedUntil else { return false }
        return pausedUntil > Date()
    }

    func pause(minutes: Int) {
        #if ONEBOARD_MAC_APP_STORE
        cachedFilterEntries.removeAll()
        filteredWindow = nil
        #endif
        pausedUntil = Date().addingTimeInterval(Double(max(1, minutes) * 60))
        AppLogger.shared.info("[ScreenMemory] 已暂停记录 \(minutes) 分钟")
    }

    func resume() {
        pausedUntil = nil
    }

    /// 设置页改动采集参数后调用，重建定时器与事件监听。
    func restartIfPermitted() {
        guard isEnabled else { return }
        startIfPermitted()
    }

    func startIfPermitted() {
        stop()
        guard isEnabled else { return }
        guard PermissionManager.shared.hasScreenRecordingPermission else { return }
        let generation = captureGeneration
        Self.refreshDirectoryBytes()

        appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                Task { @MainActor in
                    await self?.captureIfChanged(generation: generation, intent: 0)
                }
            }
        }

        // 自适应探测：静止用低频间隔，连续变化自动切到高频，只算缩略图哈希不落盘。
        scheduleNextProbe(interval: Self.probeIdleInterval(), generation: generation)

        // 输入意图：监听键盘/鼠标突发段，静默后抓当前画面并记录输入文字。
        if UserDefaults.standard.object(forKey: Self.inputIntentEnabledKey) as? Bool ?? true {
            installInputMonitor()
        }

        // 启动热点目录（桌面/文稿/下载）FSEvents 实时监听，新保存的文档秒级增量入库。
        ScreenMemoryFileIndexer.shared.startHotspotWatcher()

        let pTimer = Timer(timeInterval: 3600, repeats: true) { _ in
            Task.detached(priority: .background) {
                let rawDays = UserDefaults.standard.integer(forKey: Self.retentionDaysDefaultsKey)
                let frameDays = rawDays > 0 ? rawDays : 7
                let rawSessionDays = UserDefaults.standard.integer(forKey: Self.sessionRetentionDaysDefaultsKey)
                let sessionDays = rawSessionDays > 0 ? rawSessionDays : 180
                try? ScreenMemoryStore.shared.pruneExpired(retentionDays: frameDays, sessionRetentionDays: sessionDays)
            }
        }
        pTimer.tolerance = 300
        RunLoop.main.add(pTimer, forMode: .common)
        pruneTimer = pTimer
    }

    func stop() {
        captureGeneration &+= 1
        cachedFilterEntries.removeAll()
        #if ONEBOARD_MAC_APP_STORE
        filteredWindow = nil
        #endif
        contentRefreshedAt = 0
        if let appSwitchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appSwitchObserver)
            self.appSwitchObserver = nil
        }
        pruneTimer?.invalidate()
        pruneTimer = nil
        probeTimer?.invalidate()
        probeTimer = nil
        teardownInputTap()
        inputBurstStart = nil
        lastInputEvent = .distantPast
        pendingInputText = ""
    }

    private func isActive(_ generation: UInt64) -> Bool {
        captureGeneration == generation && isEnabled && appSwitchObserver != nil
    }

    private func scheduleNextProbe(interval: TimeInterval, generation: UInt64) {
        guard isActive(generation) else { return }
        probeTimer?.invalidate()
        let timer = Timer(timeInterval: max(0.5, interval), repeats: false) { [weak self] _ in
            Task { @MainActor in
                await self?.probeOnce(generation: generation)
            }
        }
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        probeTimer = timer
    }

    // MARK: - ScreenCaptureKit 内容缓存

    // SCShareableContent 枚举是重操作（可达百毫秒级），自适应探测每秒执行绝不能重复枚举。
    // 官网按显示器缓存。商店只包含当前允许的窗口，身份变化即失效。
    private typealias DisplayEntry = (displayID: CGDirectDisplayID, filter: SCContentFilter, width: Int, height: Int)
    private var cachedFilterEntries: [DisplayEntry] = []
    private var contentRefreshedAt: TimeInterval = 0
    #if ONEBOARD_MAC_APP_STORE
    private var filteredWindow: ScreenMemoryWindowPolicy?

    private func eligibleWindow() -> ScreenMemoryWindowPolicy? {
        guard PermissionManager.shared.hasScreenRecordingPermission,
              let front = NSWorkspace.shared.frontmostApplication, let bundle = front.bundleIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                  kCGNullWindowID) as? [[String: Any]],
              let window = windows.first(where: {
                  ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == front.processIdentifier &&
                  ($0[kCGWindowLayer as String] as? Int) == 0
              }),
              let id = window[kCGWindowNumber as String] as? UInt32,
              let title = window[kCGWindowName as String] as? String else { return nil }
        return ScreenMemoryWindowPolicy(pid: front.processIdentifier, windowID: id, bundleID: bundle, title: title,
            secure: SecureInputMonitor.inspectSystemState().isLocked,
            blocked: Set(UserDefaults.standard.stringArray(forKey: Self.blacklistDefaultsKey) ?? []))
    }

    private func permits(_ window: ScreenMemoryWindowPolicy, generation: UInt64) -> Bool {
        isActive(generation) && !isPaused && window == filteredWindow && window == eligibleWindow()
    }
    #endif

    /// 获取全部显示器的采集过滤器（带 TTL 缓存）。探测用 30s、落盘用 5s。
    private func currentFilters(maxAge: TimeInterval, generation: UInt64) async throws -> [DisplayEntry] {
        guard isActive(generation), !isPaused else { return [] }
        let now = Date().timeIntervalSince1970
        #if ONEBOARD_MAC_APP_STORE
        guard let target = eligibleWindow() else { return [] }
        if target != filteredWindow { cachedFilterEntries.removeAll() }
        #endif
        if !cachedFilterEntries.isEmpty, now - contentRefreshedAt < maxAge {
            return cachedFilterEntries
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard isActive(generation), !isPaused else { return [] }
        #if ONEBOARD_MAC_APP_STORE
        guard target == eligibleWindow(), let window = content.windows.first(where: {
            $0.windowID == target.windowID && $0.owningApplication?.processID == target.pid &&
            $0.owningApplication?.bundleIdentifier == target.bundleID && $0.title == target.title && $0.isOnScreen
        }) else { return [] }
        let entries = content.displays.filter { $0.frame.intersects(window.frame) }.map {
            (displayID: $0.displayID, filter: SCContentFilter(display: $0, including: [window]),
             width: $0.width, height: $0.height)
        }
        filteredWindow = target
        #else
        let entries = content.displays.map {
            (displayID: $0.displayID, filter: SCContentFilter(display: $0, excludingWindows: []), width: $0.width, height: $0.height)
        }
        #endif
        cachedFilterEntries = entries
        contentRefreshedAt = now
        return entries
    }

    /// L0 轻量探测：抓各显示器 320×200 缩略图算哈希，只决定是否加速/落盘，不写文件。
    private func probeOnce(generation: UInt64) async {
        guard isActive(generation) else { return }
        guard !isPaused else {
            scheduleNextProbe(interval: Self.probeIdleInterval(), generation: generation)
            return
        }
        guard ProcessInfo.processInfo.thermalState != .critical else {
            scheduleNextProbe(interval: Self.probeIdleInterval() * 2, generation: generation)
            return
        }
        let hashes = await captureThumbnailHashes(generation: generation)
        guard isActive(generation) else { return }
        var changed = false
        if let hashes, !hashes.isEmpty {
            if !lastProbeHashes.isEmpty {
                // 任一显示器画面变化超过阈值即判定「在变化」。
                for (displayID, hash) in hashes {
                    if let prev = lastProbeHashes[displayID],
                       PerceptualHash64.hammingDistance(prev, hash) >= Self.fastScrollThreshold() {
                        changed = true
                        break
                    }
                }
                if changed {
                    consecutiveChanges += 1
                    lastScrollDirectionChange = Date()
                } else {
                    consecutiveChanges = max(0, consecutiveChanges - 1)
                }
            }
            lastProbeHashes = hashes
        }

        if changed {
            // 连续变化 → 进入滚动判定；否则按普通关键帧落盘。
            await captureIfChanged(generation: generation, intent: 0)
            scheduleNextProbe(interval: Self.probeActiveInterval(), generation: generation)
        } else if consecutiveChanges > 0, Date().timeIntervalSince(lastScrollDirectionChange) < 1.5 {
            // 急停：刚还在滚动、现在画面稳定 → 补一张高清帧作为「找到了」的瞬间。
            await captureIfChanged(generation: generation, intent: 4)
            guard isActive(generation) else { return }
            consecutiveChanges = 0
            scheduleNextProbe(interval: Self.probeIdleInterval(), generation: generation)
        } else {
            scheduleNextProbe(interval: Self.probeIdleInterval(), generation: generation)
        }
    }

    /// 抓低分辨率缩略图算感知哈希，成本远低于全分辨率截图 + OCR。
    private nonisolated func captureThumbnailHashes(generation: UInt64) async -> [CGDirectDisplayID: UInt64]? {
        do {
            #if ONEBOARD_MAC_APP_STORE
            guard let target = await eligibleWindow() else { return nil }
            #endif
            let entries = try await currentFilters(maxAge: 30, generation: generation)
            var result: [CGDirectDisplayID: UInt64] = [:]
            for entry in entries {
                guard await isActive(generation) else { return nil }
                #if ONEBOARD_MAC_APP_STORE
                guard await permits(target, generation: generation) else { return nil }
                #endif
                let config = SCStreamConfiguration()
                config.width = 320
                config.height = 200
                config.showsCursor = false
                let image = try await SCScreenshotManager.captureImage(contentFilter: entry.filter, configuration: config)
                #if ONEBOARD_MAC_APP_STORE
                guard await permits(target, generation: generation) else { return nil }
                #endif
                result[entry.displayID] = PerceptualHash64.compute(from: image)
            }
            return result
        } catch {
            return nil
        }
    }

    // MARK: - 输入意图采集

    /// listen-only 会话级 CGEventTap：复用辅助功能权限观察全局按键（不弹 Input Monitoring 授权框），
    /// 模式与录屏按键回显 KeystrokeOverlayMonitor 一致；无辅助功能权限时静默降级不安装。
    private func installInputMonitor() {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        guard AXIsProcessTrusted() else {
            AppLogger.shared.info("[ScreenMemory] 未授予辅助功能权限，输入意图采集不安装")
            return
        }
        let mask = CGEventMask(
            (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.scrollWheel.rawValue)
        )
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let scheduler = Unmanaged<ScreenMemoryCaptureScheduler>.fromOpaque(userInfo).takeUnretainedValue()
                // 此 tap 只安装在 CFRunLoopGetMain()。延迟处理的输入不能串到下一次启动。
                let generation = MainActor.assumeIsolated { scheduler.captureGeneration }
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    let trusted = AXIsProcessTrusted()
                    if type == .tapDisabledByUserInput || !trusted {
                        if let tap = scheduler.inputEventTap {
                            CGEvent.tapEnable(tap: tap, enable: false)
                        }
                        Task { @MainActor in
                            guard scheduler.isActive(generation) else { return }
                            scheduler.teardownInputTap()
                        }
                    } else {
                        Task { @MainActor in
                            guard scheduler.isActive(generation) else { return }
                            scheduler.reEnableInputTapIfNeeded()
                        }
                    }
                    return Unmanaged.passUnretained(event)
                }
                let nsType: NSEvent.EventType
                switch type {
                case .keyDown: nsType = .keyDown
                case .leftMouseDown: nsType = .leftMouseDown
                default: nsType = .scrollWheel
                }
                let characters: String? = type == .keyDown ? NSEvent(cgEvent: event)?.characters : nil
                Task { @MainActor in
                    guard scheduler.isActive(generation) else { return }
                    scheduler.noteInputEvent(type: nsType, characters: characters)
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else {
            AppLogger.shared.warning("[ScreenMemory] 输入意图 CGEventTap 创建失败，已自动降级")
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        inputEventTap = tap
        inputTapRunLoopSource = source
        #endif
    }

    private func reEnableInputTapIfNeeded() {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        guard AXIsProcessTrusted(), let tap = inputEventTap else {
            teardownInputTap()
            return
        }
        CGEvent.tapEnable(tap: tap, enable: true)
        #endif
    }

    private func teardownInputTap() {
        if let tap = inputEventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            inputEventTap = nil
        }
        if let source = inputTapRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            inputTapRunLoopSource = nil
        }
    }

    /// 私有用区字符（方向键/功能键的 F700–F8FF）不进入输入文本。
    private static func isTextCharacters(_ chars: String) -> Bool {
        !chars.unicodeScalars.contains { $0.value >= 0xF700 && $0.value <= 0xF8FF }
    }

    private func noteInputEvent(type: NSEvent.EventType, characters: String?) {
        let now = Date()
        let gap = now.timeIntervalSince(lastInputEvent)
        if gap > Self.inputBurstGap() {
            // 新突发段开始：先把上一段收尾。
            finishInputBurst()
            inputBurstStart = now
            pendingInputText = ""
        }
        lastInputEvent = now

        guard type == .keyDown else { return }
        // 安全输入态下完全不记录任何输入内容。
        guard !SecureInputMonitor.inspectSystemState().isLocked else { return }
        // OneBoard 自身窗口（启动器/时光机搜索框等）里的输入不算输入意图：
        // 否则搜索词会被绑定到画面上，下次搜索第一条就是这次搜索本身。
        if let front = NSWorkspace.shared.frontmostApplication,
           Self.isOwnAppBundleID(front.bundleIdentifier ?? "") {
            pendingInputText = ""
            return
        }
        if let chars = characters, !chars.isEmpty, Self.isTextCharacters(chars) {
            if chars == "\u{0D}" || chars == "\u{03}" {
                // 回车/发送：抓一张，并把这段输入文字绑定上去。
                let text = pendingInputText.trimmingCharacters(in: .whitespacesAndNewlines)
                pendingInputText = ""
                if !text.isEmpty {
                    Task { @MainActor [generation = captureGeneration] in
                        await self.captureIfChanged(generation: generation, intent: 1, inputText: text)
                    }
                }
            } else if chars == "\u{08}" {
                if !pendingInputText.isEmpty { pendingInputText.removeLast() }
            } else {
                pendingInputText += chars
            }
        }
    }

    private func finishInputBurst() {
        guard inputBurstStart != nil else { return }
        inputBurstStart = nil
        pendingInputText = ""
    }

    /// 从焦点输入框读真实文字（不受输入法合成事件影响），用于 AX 兜底。
    private nonisolated func focusedTextFieldValue() -> String? {
        #if ONEBOARD_MAC_APP_STORE
        return nil
        #else
        guard PermissionManager.shared.hasAccessibilityPermission else { return nil }
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 0.2)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let element = focusedRef else { return nil }
        let el = element as! AXUIElement
        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef)
        guard let role = roleRef as? String, role == kAXTextFieldRole || role == kAXTextAreaRole else { return nil }
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &valueRef) == .success,
              let value = valueRef as? String else { return nil }
        // 密码框即使拿到值也不记录。
        var protectedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, "AXProtected" as CFString, &protectedRef) == .success,
           let protected = protectedRef as? Bool, protected { return nil }
        return value
        #endif
    }

    /// 隐私判定：OneBoard 自身、密码框、无痕浏览器或黑名单 App 一律跳过。
    nonisolated static func shouldSkipCapture(bundleID: String, windowTitle: String, isSecureInput: Bool, customBlacklist: Set<String> = []) -> Bool {
        ScreenMemoryWindowPolicy.shouldSkipCapture(bundleID: bundleID, windowTitle: windowTitle,
            isSecureInput: isSecureInput, customBlacklist: customBlacklist)
    }

    private func captureIfChanged(generation: UInt64, intent: Int, inputText: String? = nil) async {
        guard isActive(generation), !isPaused else { return }
        guard Date().timeIntervalSince(lastCaptureTimestamp) >= 3.0 else { return }
        guard ProcessInfo.processInfo.thermalState != .critical else { return }
        let allowed = await Self.passesStorageGate()
        guard isActive(generation), !isPaused, Date().timeIntervalSince(lastCaptureTimestamp) >= 3.0 else { return }
        guard allowed else {
            AppLogger.shared.info("[ScreenMemory] 存储闸门拦截：已达预算上限，只探测不落盘")
            return
        }

        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return }
        let bundleID = frontApp.bundleIdentifier ?? ""
        let appName = frontApp.localizedName ?? "macOS"
        #if ONEBOARD_MAC_APP_STORE
        guard let target = eligibleWindow(), target.pid == frontApp.processIdentifier,
              target.bundleID == bundleID else { return }
        let windowTitle = target.title
        #else
        let windowTitle = Self.frontmostWindowTitle(pid: frontApp.processIdentifier) ?? ""
        #endif

        let customList = Set(UserDefaults.standard.stringArray(forKey: Self.blacklistDefaultsKey) ?? [])
        if Self.shouldSkipCapture(
            bundleID: bundleID,
            windowTitle: windowTitle,
            isSecureInput: SecureInputMonitor.inspectSystemState().isLocked,
            customBlacklist: customList
        ) {
            return
        }

        lastCaptureTimestamp = Date()

        do {
            let entries = try await currentFilters(maxAge: 5, generation: generation)
            guard !entries.isEmpty else { return }

            // AX 兜底读输入框真实文字（比 CGEvent 字符拼接近真实）+ URL/路径解析：
            // AX 调用是同步的，放后台执行避免阻塞主线程。
            let pid = frontApp.processIdentifier
            let (resolvedInput, resolvedURL) = await Task.detached(priority: .utility) { [self] in
                let raw = inputText ?? (intent == 1 ? self.focusedTextFieldValue() : nil)
                return (raw.map(ScreenMemoryInputSanitizer.sanitize), Self.resolveURLOrPath(bundleID: bundleID, pid: pid))
            }.value

            // 多显示器逐屏采集：每屏独立哈希去重与落盘（intent=1 输入帧例外，画面没变也存）。
            for entry in entries {
                guard isActive(generation), !isPaused else { return }
                let config = SCStreamConfiguration()
                config.width = min(entry.width, 1440)
                config.height = min(entry.height, 900)
                config.showsCursor = false

                #if ONEBOARD_MAC_APP_STORE
                guard permits(target, generation: generation) else { return }
                #endif
                let cgImage = try await SCScreenshotManager.captureImage(contentFilter: entry.filter, configuration: config)
                guard isActive(generation), !isPaused else { return }
                #if ONEBOARD_MAC_APP_STORE
                guard permits(target, generation: generation) else { return }
                #endif
                let hash = PerceptualHash64.compute(from: cgImage)
                if intent != 1, let prev = lastHashes[entry.displayID], prev != 0,
                   PerceptualHash64.hammingDistance(prev, hash) < 6 {
                    continue
                }

                #if !ONEBOARD_MAC_APP_STORE
                lastHashes[entry.displayID] = hash
                #endif
                let frameID = UUID().uuidString
                let colors = DominantColorClassifier.extractTags(from: cgImage)
                let fileName = "\(Int(Date().timeIntervalSince1970))_\(frameID.prefix(8)).heic"
                let destURL = ScreenMemoryStore.framesDirectory.appendingPathComponent(fileName)
                let quality = UserDefaults.standard.object(forKey: Self.captureQualityKey) as? Double ?? 0.55

                let saved = await Self.storeFrame(cgImage, to: destURL, quality: quality)
                guard saved.ok else { continue }

                let record = ScreenMemoryFrameRecord(
                    id: frameID,
                    capturedAt: Date().timeIntervalSince1970,
                    sessionId: nil,
                    appBundleID: bundleID,
                    appName: appName,
                    windowTitle: windowTitle,
                    urlOrPath: resolvedURL,
                    imageRelPath: fileName,
                    dominantColors: colors,
                    ocrText: nil,
                    ocrStatus: 0,
                    embedding: nil,
                    isEncrypted: saved.encrypted ? 1 : 0,
                    inputText: resolvedInput,
                    captureIntent: intent,
                    displayID: Int(entry.displayID)
                )
                try await ScreenMemoryStore.shared.saveFrameAsync(record)
                #if ONEBOARD_MAC_APP_STORE
                guard isActive(generation), !isPaused else { return }
                lastHashes[entry.displayID] = hash
                #endif
                lastCapturedAt = Date()

                // 低优先级后台 Vision OCR + 轻量向量索引（与近 20 帧去重，带积压上限）
                await enqueueOCR(frameID: frameID, appName: appName, windowTitle: windowTitle, image: cgImage)
            }
        } catch {
            AppLogger.shared.debug("[ScreenMemory] 关键帧采集跳过: \(error.localizedDescription)")
        }
    }

    /// 存储闸门：日预算 + 硬上限。总大小用增量缓存，避免每次落盘都全目录枚举（帧多了会是 O(n) 磁盘扫描）。
    private nonisolated static func passesStorageGate() async -> Bool {
        await withCheckedContinuation { continuation in
            storageQueue.async {
                let today = todayStamp()
                if writeDayStamp != today { rebuildStorageBaseline(day: today) }
                let daily = UserDefaults.standard.integer(forKey: dailyBudgetMBKey)
                let hard = UserDefaults.standard.integer(forKey: hardCapGBKey)
                let dailyCap = Int64(max(10, daily == 0 ? 120 : daily)) * 1_048_576
                let hardCap = Int64(max(1, hard == 0 ? 2 : hard)) * 1_073_741_824
                continuation.resume(returning: writtenTodayBytes < dailyCap && cachedDirectoryBytes < hardCap)
            }
        }
    }

    nonisolated static func refreshDirectoryBytes() {
        storageQueue.async { rebuildStorageBaseline(day: todayStamp()) }
    }

    /// 只在启动、跨天、删除后统计目录。同日重新启用不重置已写入的日预算。
    private nonisolated static func rebuildStorageBaseline(day: String) {
        if writeDayStamp != day {
            writeDayStamp = day
            writtenTodayBytes = 0
        }
        let dir = ScreenMemoryStore.framesDirectory
        var total: Int64 = 0
        if let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let fileURL as URL in enumerator {
                total += Int64((try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        cachedDirectoryBytes = total
    }

    private nonisolated static func storeFrame(_ image: CGImage, to url: URL, quality: CGFloat) async -> (ok: Bool, encrypted: Bool) {
        await withCheckedContinuation { continuation in
            storageQueue.async {
                let saved = autoreleasepool { writeFrame(cgImage: image, to: url, quality: quality) }
                if saved.ok, let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber {
                    writtenTodayBytes += size.int64Value
                    cachedDirectoryBytes += size.int64Value
                }
                continuation.resume(returning: saved)
            }
        }
    }

    private nonisolated static func todayStamp() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    private func enqueueOCR(frameID: String, appName: String, windowTitle: String, image: CGImage) async {
        guard pendingOCR.count < 8 else {
            // 保留已入库的图片，标记为空闲时补识别。满队列时也不在主线程写数据库。
            await Task.detached(priority: .background) {
                try? ScreenMemoryStore.shared.updateFrameOCR(frameID: frameID, ocrText: nil, status: 3, embedding: nil)
            }.value
            return
        }
        pendingOCR.append(OCRFrame(frameID: frameID, appName: appName, windowTitle: windowTitle, image: image))
        guard pendingOCR.count == 1 else { return }
        Task.detached(priority: .background) { [self] in
            var current = await pendingOCR.first
            while let frame = current {
                await Self.processOCR(frame)
                current = await finishOCRAndTakeNext()
            }
        }
    }

    // 一次主线程操作完成出队和取下一项，只有空队列收到第一帧才启动新任务。
    private func finishOCRAndTakeNext() -> OCRFrame? {
        pendingOCR.removeFirst()
        return pendingOCR.first
    }

    private nonisolated static func processOCR(_ frame: OCRFrame) async {
        let frameID = frame.frameID
        let appName = frame.appName
        let windowTitle = frame.windowTitle
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        do {
            let text = try ScreenMemoryVisionOCR.analyzer.recognizeFrame(frame.image)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            // 增量去重：与最近 20 帧 OCR 高度重叠说明没有新信息，跳过（保留帧但不重复索引文本）。
            if !text.isEmpty {
                let recent = (try? ScreenMemoryStore.shared.recentOCRTexts(limit: 20, excluding: frameID)) ?? []
                if ScreenMemoryTextIndex.isRedundant(text, in: recent) {
                    try? ScreenMemoryStore.shared.updateFrameOCR(frameID: frameID, ocrText: text, status: 1, embedding: nil)
                    return
                }
            }

            let combined = "\(appName) \(windowTitle)\n\(text)"
            let embedding = LightweightTextEmbedder.embed(combined)
            try ScreenMemoryStore.shared.updateFrameOCR(
                frameID: frameID,
                ocrText: text.isEmpty ? nil : text,
                status: text.isEmpty ? 2 : 1,
                embedding: embedding
            )
            // Tier 1 语义向量：模型已装才算（查询/回填路径不会触发下载），失败静默留给空闲回填。
            let embedText = String("\(appName)\n\(windowTitle)\n\(text)".prefix(1200))
            if let vector = await ScreenMemorySemanticEmbedder.shared.embed(embedText) {
                try? ScreenMemoryStore.shared.saveModelVector(frameID: frameID, vector: vector)
            }
        } catch {
            try? ScreenMemoryStore.shared.updateFrameOCR(frameID: frameID, ocrText: nil, status: 2, embedding: nil)
        }
    }

    /// HEIC 编码 + 落盘加密。密钥可用时密文写盘并标记 encrypted，
    /// 商店沙盒取钥失败时拒绝写入。官网沿用原有兼容策略。
    private nonisolated static func writeFrame(cgImage: CGImage, to url: URL, quality: CGFloat) -> (ok: Bool, encrypted: Bool) {
        let typeIdentifier = UTType.heic.identifier as CFString
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        if ScreenMemoryFileVault.isAvailable {
            let data = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(data, typeIdentifier, 1, nil) else { return (false, false) }
            CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
            guard CGImageDestinationFinalize(dest), let plain = data as Data?,
                  let cipher = try? ScreenMemoryFileVault.encrypt(plain),
                  (try? cipher.write(to: url, options: [.atomic])) != nil else {
                return (false, false)
            }
            return (true, true)
        }
        #if ONEBOARD_MAC_APP_STORE
        return (false, false)
        #else
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, typeIdentifier, 1, nil) else { return (false, false) }
        CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
        return (CGImageDestinationFinalize(dest), false)
        #endif
    }

    // MARK: - urlOrPath 解析

    /// 尽力解析当前画面的浏览器 URL 或 Finder 选中路径，失败返回 nil 不影响采集。
    /// 通过 AX 属性（AXURL / 选中元素）读取，覆盖 Finder、Safari 与暴露 AXURL 的网页区域。
    private nonisolated static func resolveURLOrPath(bundleID: String, pid: pid_t) -> String? {
        #if ONEBOARD_MAC_APP_STORE
        return nil
        #else
        let lower = bundleID.lowercased()
        let isFinder = lower == "com.apple.finder"
        let isKnownBrowser = ["com.apple.safari", "com.google.chrome", "com.microsoft.edgemac", "com.brave.browser", "company.thebrowser.arc", "com.vivaldi.vivaldi"].contains(lower)
        guard isFinder || isKnownBrowser else { return nil }
        guard AXIsProcessTrusted() else { return nil }

        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)

        if isFinder {
            // Finder：主窗口 → 选中元素 → AXURL / AXValue（文件路径）。
            var windowRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute as CFString, &windowRef) == .success,
                  let window = windowRef else { return nil }
            var selectionRef: CFTypeRef?
            // 「AXSelectedElements」无 Swift 导出常量，直接用属性名字符串。
            guard AXUIElementCopyAttributeValue(window as! AXUIElement, "AXSelectedElements" as CFString, &selectionRef) == .success,
                  let selection = selectionRef as? [AXUIElement], let first = selection.first else { return nil }
            if let url = axStringAttribute(first, "AXURL") { return url }
            if let value = axStringAttribute(first, kAXValueAttribute as String) { return value }
            return nil
        }

        // 浏览器：窗口 → 深度受限查找带 AXURL 的元素（Safari 网页区域暴露 AXURL）。
        var windowRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute as CFString, &windowRef) == .success,
              let window = windowRef as! AXUIElement? else { return nil }
        return findURLAttribute(in: window, depth: 4)
        #endif
    }

    private nonisolated static func axStringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        #if ONEBOARD_MAC_APP_STORE
        return nil
        #else
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &valueRef) == .success, let valueRef else { return nil }
        if let url = valueRef as? URL { return url.absoluteString }
        if let str = valueRef as? String { return str }
        return nil
        #endif
    }

    private nonisolated static func findURLAttribute(in element: AXUIElement, depth: Int) -> String? {
        #if ONEBOARD_MAC_APP_STORE
        return nil
        #else
        if let url = axStringAttribute(element, "AXURL") { return url }
        guard depth > 0 else { return nil }
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else { return nil }
        for child in children {
            if let url = findURLAttribute(in: child, depth: depth - 1) { return url }
        }
        return nil
        #endif
    }

    private static func frontmostWindowTitle(pid: pid_t) -> String? {
        #if ONEBOARD_MAC_APP_STORE
        return nil
        #else
        guard PermissionManager.shared.hasAccessibilityPermission else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let winRef else { return nil }
        var titleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(winRef as! AXUIElement, kAXTitleAttribute as CFString, &titleRef) == .success,
           let title = titleRef as? String {
            return title
        }
        return nil
        #endif
    }
}

enum ScreenMemoryVisionOCR {
    static let analyzer = FileImageWorkerClient(
        executable: Bundle(for: OneBoardLocalIntelligencePluginEntry.self).bundleURL
            .appendingPathComponent("Contents/Helpers/OneBoardFileImageWorker", isDirectory: false)
    )

    static func recognizeText(in image: NSImage) async throws -> String {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return "" }
        return try await Task.detached(priority: .utility) {
            try analyzer.recognizeFrame(cgImage)
        }.value
    }
}

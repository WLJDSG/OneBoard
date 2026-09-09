import AppKit
import ScreenCaptureKit

/// WindowServer 只读枚举和菜单栏事件适配，复用辅助功能权限确认自身合成事件，不安装输入监控。
@MainActor
enum MenuBarOrganizerSystem {
    static var isSynthesizingPointer = false
    static var isDraggingMenuItem = false
    static let eventMarker: Int64 = 0x4F424D454E55
    static var ownItems: [(NSStatusItem?, String, String, String)] = []
    struct Identity {
        let pid: pid_t
        let bundle: String
        let name: String
        let identifier: String
        let label: String?
        let frame: CGRect
    }
    private static var accessibilityItems: [Identity] = []
    private static var identityCache: [CGWindowID: Identity] = [:]
    private static var identityFramesFresh = false
    private static var stableIdentityIDs: Set<CGWindowID> = []
    private static let statusWindowIDs = NSMapTable<NSStatusItem, NSNumber>(keyOptions: .weakMemory, valueOptions: .strongMemory)

    /// AX 可能等待目标进程响应，放后台并为每个目标设置短超时。
    static func refreshIdentities() async {
        let before = Dictionary(uniqueKeysWithValues: windows().compactMap { window -> (CGWindowID, CGRect)? in
            guard let id = window[kCGWindowNumber as String] as? CGWindowID, let rect = frame(window) else { return nil }
            return (id, rect)
        })
        let apps = NSWorkspace.shared.runningApplications.map {
            ($0.processIdentifier, $0.bundleIdentifier ?? "", $0.localizedName ?? "App")
        }
        let values = await Task.detached(priority: .utility) {
            func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
                var value: CFTypeRef?
                guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
                return value
            }
            var result: [Identity] = []
            for (pid, bundle, name) in apps {
                let root = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(root, 0.08)
                guard let bar = attribute(root, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID(),
                      let children = attribute(bar as! AXUIElement, "AXChildren") as? [AXUIElement] else { continue }
                for child in children {
                    guard let position = attribute(child, "AXPosition"), CFGetTypeID(position) == AXValueGetTypeID(),
                          let sizeValue = attribute(child, "AXSize"), CFGetTypeID(sizeValue) == AXValueGetTypeID() else { continue }
                    var point = CGPoint.zero
                    var size = CGSize.zero
                    guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
                          AXValueGetValue(sizeValue as! AXValue, .cgSize, &size), size.width > 0, size.height > 0 else { continue }
                    // AX 描述可能包含电量/网速，不能用作持久化标识。
                    let identifier = attribute(child, "AXIdentifier") as? String ?? ""
                    result.append(Identity(pid: pid, bundle: bundle, name: name, identifier: identifier,
                                           label: attribute(child, "AXDescription") as? String,
                                           frame: CGRect(origin: point, size: size)))
                }
            }
            return result
        }.value
        accessibilityItems = values
        stableIdentityIDs = Set(windows().compactMap { window in
            guard let id = window[kCGWindowNumber as String] as? CGWindowID, let old = before[id], let current = frame(window),
                  abs(old.midX - current.midX) < 3, abs(old.midY - current.midY) < 3 else { return nil }
            return id
        })
        identityFramesFresh = true
    }

    static func statusWindowID(_ item: NSStatusItem?) -> CGWindowID? {
        guard let item, let button = item.button, let window = button.window else { return nil }
        let localID = CGWindowID(exactly: window.windowNumber)
        let list = windows().filter { ($0[kCGWindowLayer as String] as? Int) == Int(CGWindowLevelForKey(.statusWindow)) }
        if let name = item.autosaveName {
            // 托管窗口沿用 autosaveName；启动布局尚未稳定时也不能按旧坐标认领邻居。
            let named = list.filter { $0[kCGWindowName as String] as? String == name }
            guard named.count == 1, let id = named[0][kCGWindowNumber as String] as? CGWindowID else { return nil }
            statusWindowIDs.setObject(NSNumber(value: id), forKey: item)
            return id
        }
        // 托管状态项的 AppKit 几何在折叠/移动期间会滞后，不得用旧位置把邻居认作自身。
        if let cached = statusWindowIDs.object(forKey: item)?.uint32Value,
           list.contains(where: { ($0[kCGWindowNumber as String] as? CGWindowID) == cached }) { return cached }
        if let localID, list.contains(where: { ($0[kCGWindowNumber as String] as? CGWindowID) == localID }) {
            statusWindowIDs.setObject(NSNumber(value: localID), forKey: item)
            return localID
        }
        guard let primary = NSScreen.screens.first else { return nil }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        let point = CGPoint(x: rect.midX, y: primary.frame.maxY - rect.midY)
        let match = list.first(where: { frame($0)?.contains(point) == true })
        guard let id = match?[kCGWindowNumber as String] as? CGWindowID else { return nil }
        statusWindowIDs.setObject(NSNumber(value: id), forKey: item)
        return id
    }

    static func windows() -> [[String: Any]] {
        CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
    }

    static func frame(_ window: [String: Any]) -> CGRect? {
        guard let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: bounds)
    }

    static func verifiedIdentity(_ identity: Identity?, ownerBundle: String?, windowTitle: String) -> Identity? {
        if ownerBundle == "com.apple.controlcenter", windowTitle.hasPrefix("Item-"), identity?.bundle == ownerBundle {
            return nil
        }
        let canonical = OrganizerPreferences.canonicalTitle(windowTitle)
        if ownerBundle == "com.apple.controlcenter", canonical != windowTitle || canonical.hasPrefix("com.apple.menuextra.") {
            guard identity?.bundle == ownerBundle, identity?.identifier == canonical else { return nil }
        }
        return identity
    }

    static func items(excluding: Set<CGWindowID>) -> [OrganizedMenuItem] {
        let own = Dictionary(uniqueKeysWithValues: ownItems.compactMap { item -> (CGWindowID, (String, String, String))? in
            guard let id = statusWindowID(item.0) else { return nil }
            return (id, (item.1, item.2, item.3))
        })
        let windowList = windows()
        let liveIDs = Set(windowList.compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
        identityCache = identityCache.filter { liveIDs.contains($0.key) }
        defer { identityFramesFresh = false }
        return windowList.compactMap { window in
            guard let layer = window[kCGWindowLayer as String] as? Int,
                  layer == Int(CGWindowLevelForKey(.statusWindow)),
                  let id = window[kCGWindowNumber as String] as? CGWindowID, !excluding.contains(id),
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = frame(window), bounds.width > 0, bounds.height > 0, bounds.height <= 64,
                  bounds.width < 1000 else { return nil }
            if let identity = own[id] {
                return OrganizedMenuItem(id: id, pid: pid, bundleID: Bundle.main.bundleIdentifier ?? "com.oneboard.mac",
                    title: identity.0, applicationName: "OneBoard", frame: bounds,
                    image: ownItems.first(where: { $0.1 == identity.0 })?.0?.button?.image,
                    applicationPID: getpid(), displayLabel: L10n.tr(identity.1))
            }
            let app = NSRunningApplication(processIdentifier: pid)
            let matches = accessibilityItems.filter {
                abs($0.frame.midX - bounds.midX) < 3 && abs($0.frame.midY - bounds.midY) < 3
            }
            if identityFramesFresh && stableIdentityIDs.contains(id) && matches.count == 1 { identityCache[id] = matches[0] }
            let title = window[kCGWindowName as String] as? String ?? ""
            let cached = identityCache[id].flatMap { NSRunningApplication(processIdentifier: $0.pid) == nil ? nil : $0 }
            // 系统图标已有明确标识时，拒绝坐标快照误配到相邻应用的身份。
            let identity = verifiedIdentity(cached, ownerBundle: app?.bundleIdentifier, windowTitle: title)
            let nativeLabel = ["WiFi": "Wi-Fi", "Bluetooth": "蓝牙", "Battery": "电池", "Clock": "时钟", "BentoBox-0": "控制中心", "AudioVideo": "音频和视频控制"][title]
            // macOS 托管窗口保留事件接收 PID，但规则和名称属于实际应用。
            return OrganizedMenuItem(id: id, pid: pid, bundleID: identity?.bundle ?? app?.bundleIdentifier ?? "",
                                     title: identity?.identifier.isEmpty == false ? identity!.identifier : (app?.bundleIdentifier == "com.apple.controlcenter" ? OrganizerPreferences.canonicalTitle(title) : title),
                                     applicationName: identity?.name ?? app?.localizedName ?? (window[kCGWindowOwnerName as String] as? String ?? "App"),
                                     frame: bounds, applicationPID: identity?.pid, displayLabel: identity?.label ?? nativeLabel.map(L10n.tr))
        }.sorted { $0.frame.minX < $1.frame.minX }
    }

    static func currentFrame(_ id: CGWindowID) -> CGRect? {
        windows().first { ($0[kCGWindowNumber as String] as? CGWindowID) == id }.flatMap(frame)
    }

    // 新 SDK 已移除 Swift 声明，运行时按可选的公开符号加载；不存在时回退 SCK。
    private typealias WindowCapture = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
    private static let windowCapture: WindowCapture? = {
        guard let library = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let symbol = dlsym(library, "CGWindowListCreateImageFromArray") else { return nil }
        return unsafeBitCast(symbol, to: WindowCapture.self)
    }()

    // ScreenCaptureKit 未枚举部分托管/屏外菜单栏项；保留独立窗口捕获兼容路径。
    static func statusImage(_ item: OrganizedMenuItem) -> NSImage? {
        var pointer = UnsafeRawPointer(bitPattern: UInt(item.id))
        guard let array = CFArrayCreate(nil, &pointer, 1, nil),
              let capture = windowCapture,
              let pixels = capture(.null, array, CGWindowImageOption.boundsIgnoreFraming.union(.bestResolution).rawValue)?.takeRetainedValue() else { return nil }
        return previewImage(pixels, size: item.frame.size)
    }

    /// 排除状态项宿主后捕获系统合成背景，避免独立窗口捕获丢失透明层下的壁纸。
    static func menuBarBackground(near frame: CGRect, items: [OrganizedMenuItem]) async throws -> (image: NSImage, frame: CGRect, icons: [CGWindowID: NSImage])? {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }) else { return nil }
        let bounds = CGRect(x: display.frame.minX, y: display.frame.minY, width: display.frame.width, height: frame.height)
        let owners = Set(windows().filter {
            ($0[kCGWindowLayer as String] as? Int) == 25 && Self.frame($0)?.intersects(bounds) == true
        }.compactMap { $0[kCGWindowOwnerPID as String] as? pid_t })
        let excluded = content.applications.filter { owners.contains($0.processID) }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        filter.includeMenuBar = true
        let scale = CGFloat(CGDisplayPixelsWide(display.displayID)) / display.frame.width
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(origin: .zero, size: bounds.size)
        config.width = max(1, Int(bounds.width * scale))
        config.height = max(1, Int(bounds.height * scale))
        config.showsCursor = false
        let pixels = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        try Task.checkCancellation()
        let visibleFilter = SCContentFilter(display: display, excludingWindows: [])
        visibleFilter.includeMenuBar = true
        let visible = try await SCScreenshotManager.captureImage(contentFilter: visibleFilter, configuration: config)
        try Task.checkCancellation()
        var icons: [CGWindowID: NSImage] = [:]
        for item in items where bounds.contains(item.frame) {
            let crop = CGRect(x: (item.frame.minX - bounds.minX) * scale,
                              y: (item.frame.minY - bounds.minY) * scale,
                              width: item.frame.width * scale, height: item.frame.height * scale).integral
            if let icon = visible.cropping(to: crop) { icons[item.id] = NSImage(cgImage: icon, size: item.frame.size) }
        }
        return (NSImage(cgImage: pixels, size: bounds.size), bounds, icons)
    }

    /// 拒绝窗口移动或离屏捕获返回的纯色帧，不用空白覆盖已缓存的真实图标。
    static func previewImage(_ pixels: CGImage, size: CGSize) -> NSImage? {
        var bytes = [UInt8](repeating: 0, count: 16 * 16 * 4)
        guard let context = CGContext(data: &bytes, width: 16, height: 16, bitsPerComponent: 8,
                                      bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(pixels, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        let hasDetail = (0..<4).contains { channel in
            let values = stride(from: channel, to: bytes.count, by: 4).map { Int(bytes[$0]) }
            return (values.max() ?? 0) - (values.min() ?? 0) > 12
        }
        guard hasDetail else { return nil }
        let image = NSImage(cgImage: pixels, size: size)
        image.isTemplate = isMonochromeGlyph(pixels)
        return image
    }

    /// 仅透明背景的单色图形随外观着色；彩色状态及不透明截图保留原色。
    static func isMonochromeGlyph(_ image: CGImage) -> Bool {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return false }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var transparent = 0, visible = 0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            if bytes[i + 3] < 16 { transparent += 1; continue }
            visible += 1
            let channels = [Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2])]
            if channels.max()! - channels.min()! > 12 { return false }
        }
        return visible > 0 && transparent > width * height / 10
    }

    /// 同一次展开内获取真实状态图；后台逐项捕获，不截图整个桌面。
    static func images(for items: [OrganizedMenuItem]) async throws -> [CGWindowID: NSImage] {
        var result: [CGWindowID: NSImage] = [:]
        for item in items {
            try Task.checkCancellation()
            result[item.id] = statusImage(item)
        }
        if result.count == items.count { return result }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        for item in items {
            try Task.checkCancellation()
            guard result[item.id] == nil, let window = content.windows.first(where: { $0.windowID == item.id }) else { continue }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let config = SCStreamConfiguration()
            let scale = CGFloat(filter.pointPixelScale)
            config.width = max(1, Int(filter.contentRect.width * scale))
            config.height = max(1, Int(filter.contentRect.height * scale))
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            config.captureResolution = .best
            if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                result[item.id] = previewImage(image, size: item.frame.size)
            }
        }
        // macOS 的托管状态项不一定出现在 SCWindow 列表中。对可见项目仅捕获菜单栏条带后裁剪。
        let onScreenIDs = Set(windows().filter { $0[kCGWindowIsOnscreen as String] as? Bool == true }.compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
        for display in content.displays {
            let strip = CGRect(x: display.frame.minX, y: display.frame.minY, width: display.frame.width, height: min(64, display.frame.height))
            let screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == display.displayID }
            let rightOfNotch = screen?.auxiliaryTopRightArea
            let missing = items.filter { item in
                guard result[item.id] == nil, onScreenIDs.contains(item.id), strip.contains(item.frame) else { return false }
                if let rightOfNotch { return item.frame.minX >= rightOfNotch.minX && item.frame.maxX <= rightOfNotch.maxX }
                return true
            }
            guard !missing.isEmpty else { continue }
            try Task.checkCancellation()
            let scale = CGFloat(CGDisplayPixelsWide(display.displayID)) / max(1, display.frame.width)
            let config = SCStreamConfiguration()
            config.sourceRect = CGRect(x: 0, y: 0, width: strip.width, height: strip.height)
            config.width = max(1, Int(strip.width * scale))
            config.height = max(1, Int(strip.height * scale))
            config.showsCursor = false
            let filter = SCContentFilter(display: display, excludingWindows: [])
            guard let stripImage = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { continue }
            for item in missing {
                let crop = CGRect(x: (item.frame.minX - strip.minX) * scale, y: (item.frame.minY - strip.minY) * scale,
                                  width: item.frame.width * scale, height: item.frame.height * scale).integral
                if let image = stripImage.cropping(to: crop) { result[item.id] = previewImage(image, size: item.frame.size) }
            }
        }
        return result
    }

    enum OperationError: LocalizedError {
        case permission, missing, failed
        var errorDescription: String? {
            switch self {
            case .permission: return L10n.tr("需要辅助功能权限")
            case .missing: return L10n.tr("图标已退出或位置不可用，请刷新后重试。")
            case .failed: return L10n.tr("系统未完成图标移动，请重试或使用 ⌘ 拖动调整。")
            }
        }
    }

    /// 系统菜单栏拖动依赖目标窗口事件字段；集中封装，移动后必须验证实际位置。
    private static func event(_ type: CGEventType, item: OrganizedMenuItem, point: CGPoint,
                              command: Bool, right: Bool = false) -> CGEvent? {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return nil }
        source.localEventsSuppressionInterval = 0
        source.setLocalEventsFilterDuringSuppressionState([.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents], state: .eventSuppressionStateSuppressionInterval)
        source.setLocalEventsFilterDuringSuppressionState([.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents], state: .eventSuppressionStateRemoteMouseDrag)
        guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: point, mouseButton: right ? .right : .left) else { return nil }
        event.flags = command ? .maskCommand : []
        event.setIntegerValueField(.eventSourceUserData, value: eventMarker)
        event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(item.pid))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(item.id))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(item.id))
        if let windowField = CGEventField(rawValue: 0x33) {
            event.setIntegerValueField(windowField, value: Int64(item.id))
        }
        event.setIntegerValueField(.mouseEventClickState, value: command ? 0 : 1)
        return event
    }

    /// 用户松开鼠标和修饰键并停稳后才开始系统移动，避免与拖放结束抢事件。
    static func waitForIdlePointer() async throws {
        var point = NSEvent.mouseLocation
        var stable = 0
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(20))
            let next = NSEvent.mouseLocation
            let modifiers = CGEventSource.flagsState(.hidSystemState).intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift])
            if !CGEventSource.buttonState(.hidSystemState, button: .left) && !CGEventSource.buttonState(.hidSystemState, button: .right) && modifiers.isEmpty && hypot(next.x - point.x, next.y - point.y) < 1 {
                stable += 1
                if stable >= 5 { return }
            } else { stable = 0 }
            point = next
        }
        throw CancellationError()
    }

    private static var pointerDepth = 0
    private static var pointerOrigin: CGPoint?
    private static let sessionSource: CGEventSource? = {
        let source = CGEventSource(stateID: .combinedSessionState)
        source?.localEventsSuppressionInterval = 0
        for state in [CGEventSuppressionState.eventSuppressionStateRemoteMouseDrag, .eventSuppressionStateSuppressionInterval] {
            source?.setLocalEventsFilterDuringSuppressionState([.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents], state: state)
        }
        return source
    }()

    /// 整次移动与点击共用原始 CG 坐标；不绘制第二个指针，也不累计合成事件的移动量。
    static func withHiddenPointer(restoreFocus: Bool = true, _ operation: () async throws -> Void) async rethrows {
        let outermost = pointerDepth == 0
        let originalLocation = outermost ? CGEvent(source: nil)?.location : nil
        let previousApplication = outermost ? NSWorkspace.shared.frontmostApplication : nil
        let needsActivation = outermost && !NSApp.isActive
        if needsActivation {
            NSApp.activate(ignoringOtherApps: true)
            // 后台调用隐藏光标可返回成功但不生效，必须等待前台状态再投递鼠标事件。
            for _ in 0..<15 where !NSApp.isActive {
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        if outermost { pointerOrigin = originalLocation }
        _ = sessionSource
        let hidden = outermost && CGDisplayHideCursor(CGMainDisplayID()) == .success
        pointerDepth += 1
        isSynthesizingPointer = true
        defer {
            pointerDepth -= 1
            if outermost {
                if let originalLocation, !isDraggingMenuItem { CGWarpMouseCursorPosition(originalLocation) }
                if hidden { CGDisplayShowCursor(CGMainDisplayID()) }
                pointerOrigin = nil
                isSynthesizingPointer = false
                if restoreFocus, needsActivation, NSApp.isActive { previousApplication?.activate() }
            }
        }
        try await operation()
    }

    static func move(_ item: OrganizedMenuItem, beside boundary: CGWindowID, hidden: Bool, force: Bool = false) async throws {
        if !isSynthesizingPointer { try await waitForIdlePointer() }
        try await withHiddenPointer {
            for attempt in 0..<3 {
                do {
                    try await performMove(item, beside: boundary, hidden: hidden, force: force)
                    return
                } catch OperationError.failed where attempt < 2 {
                    // 系统托管进程偶尔还在结束上一轮拖动；重新读取位置后有限重试。
                    try await Task.sleep(nanoseconds: 150_000_000)
                }
            }
        }
    }

    private static func performMove(_ item: OrganizedMenuItem, beside boundary: CGWindowID, hidden: Bool, force: Bool = false) async throws {
        guard AXIsProcessTrusted() else { throw OperationError.permission }
        guard let start = currentFrame(item.id), let divider = currentFrame(boundary) else { throw OperationError.missing }
        if !force && (hidden ? start.maxX <= divider.minX + 1 : start.minX >= divider.maxX - 1) { return }
        let destination = CGPoint(x: hidden ? divider.minX - 1 : divider.maxX + 1, y: divider.midY)
        let origin = CGPoint(x: 20_000, y: 20_000)
        let destinationItem = OrganizedMenuItem(id: boundary, pid: item.pid, bundleID: "", title: "", applicationName: "", frame: divider)
        guard let down = event(.leftMouseDown, item: item, point: origin, command: true),
              let up = event(.leftMouseUp, item: destinationItem, point: destination, command: false) else { throw OperationError.failed }
        up.setIntegerValueField(.mouseEventClickState, value: 0)
        var released = false
        defer {
            if !released { up.post(tap: .cgSessionEventTap) }
        }
        // 托管状态项由进程入口唤起、会话路由后送回所属进程；不模拟可见拖拽轨迹。
        try await postAndReceive(down, relayPID: item.pid)
        // 进程入口收到按下后仍需时间进入状态项移动状态。
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(10))
            if currentFrame(item.id) != start { break }
        }
        try await postAndReceive(up, relayPID: item.pid)
        released = true
        for _ in 0..<8 {
            try await Task.sleep(nanoseconds: 60_000_000)
            guard let actual = currentFrame(item.id), let edge = currentFrame(boundary) else { throw OperationError.missing }
            if hidden ? actual.maxX <= edge.minX + 1 : actual.minX >= edge.maxX - 1 {
                if !force { return }
                let between = items(excluding: [item.id, boundary]).contains {
                    abs($0.frame.midY - actual.midY) < 2 &&
                    (hidden ? $0.frame.midX > actual.midX && $0.frame.midX < edge.midX : $0.frame.midX < actual.midX && $0.frame.midX > edge.midX)
                }
                if !between { return }
            }
        }
        throw OperationError.failed
    }

    /// 在会话尾端收到本次事件后才继续；固定 sleep 不能证明系统已经处理 mouseUp。
    /// defaultTap 复用 AX 权限，短暂订阅单一鼠标事件并原样放行，不申请输入监控。
    private static func postAndReceive(_ event: CGEvent, relayPID: pid_t? = nil, throughHID: Bool = false) async throws {
        try Task.checkCancellation()
        // 回执返回即还原位置，不让指针停在屏外或目标上等待后续帧校验。
        defer {
            if pointerDepth > 0, let origin = pointerOrigin, !isDraggingMenuItem { CGWarpMouseCursorPosition(origin) }
        }
        let receipt = PointerEventReceipt(event: event, relayPID: relayPID)
        let mask = CGEventMask(1) << event.type.rawValue
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { _, type, received, context in
                if let context {
                    MainActor.assumeIsolated {
                        let receipt = Unmanaged<PointerEventReceipt>.fromOpaque(context).takeUnretainedValue()
                        if receipt.matches(received, type: type) {
                            if let pid = receipt.relayPID { received.postToPid(pid) }
                            receipt.complete(nil)
                        } else if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                            receipt.complete(MenuBarOrganizerSystem.OperationError.failed)
                        }
                    }
                }
                return Unmanaged.passUnretained(received)
            }, userInfo: Unmanaged.passUnretained(receipt).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { throw OperationError.permission }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        defer {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFMachPortInvalidate(tap)
        }
        var processTap: CFMachPort?
        var processSource: CFRunLoopSource?
        defer {
            if let processTap { CGEvent.tapEnable(tap: processTap, enable: false); CFMachPortInvalidate(processTap) }
            if let processSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), processSource, .commonModes) }
        }
        if let relayPID {
            guard let tap = CGEvent.tapCreateForPid(pid: relayPID, place: .tailAppendEventTap, options: .defaultTap,
                eventsOfInterest: 1 << CGEventType.null.rawValue, callback: { _, type, received, context in
                    guard let context else { return Unmanaged.passUnretained(received) }
                    return MainActor.assumeIsolated {
                        let receipt = Unmanaged<PointerEventReceipt>.fromOpaque(context).takeUnretainedValue()
                        guard type == .null, received.getIntegerValueField(.eventSourceUserData) == receipt.wakeupMarker else {
                            return Unmanaged.passUnretained(received)
                        }
                        receipt.event.post(tap: .cgSessionEventTap)
                        return nil
                    }
                }, userInfo: Unmanaged.passUnretained(receipt).toOpaque()),
                let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { throw OperationError.permission }
            processTap = tap
            processSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                receipt.continuation = continuation
                if let relayPID, let wakeup = CGEvent(source: nil) {
                    wakeup.setIntegerValueField(.eventSourceUserData, value: receipt.wakeupMarker)
                    wakeup.postToPid(relayPID)
                } else { event.post(tap: throughHID ? .cghidEventTap : .cgSessionEventTap) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { receipt.complete(MenuBarOrganizerSystem.OperationError.failed) }
            }
        } onCancel: {
            Task { @MainActor in receipt.complete(CancellationError()) }
        }
        try Task.checkCancellation()
    }

    private final class PointerEventReceipt {
        let event: CGEvent
        let relayPID: pid_t?
        let wakeupMarker = Int64.random(in: 1...Int64.max)
        var continuation: CheckedContinuation<Void, Error>?
        init(event: CGEvent, relayPID: pid_t?) { self.event = event; self.relayPID = relayPID }
        func matches(_ received: CGEvent, type: CGEventType) -> Bool {
            guard continuation != nil, type == event.type else { return false }
            return [CGEventField.eventSourceUserData, .mouseEventWindowUnderMousePointer,
                    .mouseEventWindowUnderMousePointerThatCanHandleThisEvent].allSatisfy {
                received.getIntegerValueField($0) == event.getIntegerValueField($0)
            }
        }
        func complete(_ error: Error?) {
            guard let continuation else { return }
            self.continuation = nil
            if let error { continuation.resume(throwing: error) }
            else { continuation.resume() }
        }
    }

    static func click(_ item: OrganizedMenuItem, right: Bool) async throws {
        guard AXIsProcessTrusted() else { throw OperationError.permission }
        if !isSynthesizingPointer { try await waitForIdlePointer() }
        guard let frame = currentFrame(item.id) else { throw OperationError.missing }
        let point = CGPoint(x: frame.midX, y: frame.midY)
        // 通过会话路由点击已验证的目标窗口，不先 warp 到图标中心，不走 HID 命中重定向。
        guard let down = event(right ? .rightMouseDown : .leftMouseDown, item: item, point: point, command: false, right: right),
              let up = event(right ? .rightMouseUp : .leftMouseUp, item: item, point: point, command: false, right: right) else {
            throw OperationError.failed
        }
        try Task.checkCancellation()
        try await withHiddenPointer {
            var released = false
            defer { if !released { up.post(tap: .cgSessionEventTap) } }
            try await postAndReceive(down)
            try await postAndReceive(up)
            released = true
        }
    }
}

/// 在原生 Command 拖动的 mouseUp 到达系统之前改写落点，避免先回弹再另起一次拖动。
@MainActor
final class OrganizerNativeDrop {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    var target: CGRect
    private let start = CGEvent(source: nil)?.location ?? .zero
    private let boundary: CGWindowID
    private let item: OrganizedMenuItem
    private let completion: (CGPoint) -> Void

    init?(target: CGRect, boundary: CGWindowID, item: OrganizedMenuItem, completion: @escaping (CGPoint) -> Void) {
        self.target = target
        self.boundary = boundary
        self.item = item
        self.completion = completion
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: 1 << CGEventType.leftMouseUp.rawValue, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                MainActor.assumeIsolated {
                    let bridge = Unmanaged<OrganizerNativeDrop>.fromOpaque(context).takeUnretainedValue()
                    if type == .leftMouseUp { bridge.receive(event) }
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return nil }
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func receive(_ event: CGEvent) {
        guard event.getIntegerValueField(.eventSourceUserData) != MenuBarOrganizerSystem.eventMarker,
              event.flags.contains(.maskCommand),
              hypot(event.location.x - start.x, event.location.y - start.y) > 4,
              target.contains(event.location), let edge = MenuBarOrganizerSystem.currentFrame(boundary) else { return }
        let original = event.location
        event.location = CGPoint(x: edge.minX - 1, y: edge.midY)
        event.flags = []
        event.setIntegerValueField(.mouseEventClickState, value: 0)
        event.setIntegerValueField(.eventSourceUserData, value: MenuBarOrganizerSystem.eventMarker)
        event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(item.pid))
        for field in [CGEventField.mouseEventWindowUnderMousePointer, .mouseEventWindowUnderMousePointerThatCanHandleThisEvent, CGEventField(rawValue: 0x33)!] {
            event.setIntegerValueField(field, value: Int64(boundary))
        }
        // 回调返回后再释放 tap；保留系统原始 down/drag/up 序列。
        DispatchQueue.main.async { [self] in
            stop()
            completion(original)
        }
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }
}

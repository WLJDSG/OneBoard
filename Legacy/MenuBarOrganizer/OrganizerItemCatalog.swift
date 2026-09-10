import AppKit

/// 只负责系统窗口目录、来源身份与自有状态项，不绘制、不移动图标。
@MainActor
enum OrganizerItemCatalog {
    static var ownItems: [(NSStatusItem?, String, String, String)] = []
    struct Identity {
        let pid: pid_t
        let bundle: String
        let name: String
        let identifier: String
        let label: String?
        let frame: CGRect
        var element: AXUIElement? = nil
        var isElectron = false
    }
    private static var accessibilityItems: [Identity] = []
    static private(set) var identityCache: [CGWindowID: Identity] = [:]
    private static var identityFramesFresh = false
    private static var stableIdentityIDs: Set<CGWindowID> = []
    private static let statusWindowIDs = NSMapTable<NSStatusItem, NSNumber>(keyOptions: .weakMemory, valueOptions: .strongMemory)

    private static var identityRefreshTask: Task<Void, Never>?

    /// 合并同时发生的展开、设置刷新与自动发现，避免多个 AX 扫描争用目标进程。
    static func refreshIdentities() async {
        if let task = identityRefreshTask { await task.value; return }
        let task = Task { await scanIdentities() }
        identityRefreshTask = task
        await task.value
        identityRefreshTask = nil
    }

    /// AX 可能等待目标进程响应，放后台并为每个目标设置短超时。
    private static func scanIdentities() async {
        let before = Dictionary(uniqueKeysWithValues: windows().compactMap { window -> (CGWindowID, CGRect)? in
            guard let id = window[kCGWindowNumber as String] as? CGWindowID, let rect = frame(window) else { return nil }
            return (id, rect)
        })
        let apps = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated && $0.isFinishedLaunching }.map {
            ($0.processIdentifier, $0.bundleIdentifier ?? "", $0.localizedName ?? "App", $0.bundleURL)
        }
        let values = await Task.detached(priority: .utility) {
            func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
                var value: CFTypeRef?
                guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
                return value
            }
            var result: [Identity] = []
            for (pid, bundle, name, bundleURL) in apps {
                // 仅在后台身份扫描检测运行时，不让普通菜单点击逐项等待 AXPress。
                let frameworks = bundleURL.flatMap { Bundle(url: $0)?.privateFrameworksURL }
                let isElectron = frameworks.map {
                    FileManager.default.fileExists(atPath: $0.appendingPathComponent("Electron Framework.framework").path)
                } ?? false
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
                                           frame: CGRect(origin: point, size: size), element: child, isElectron: isElectron))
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

    static func statusWindowID(_ item: NSStatusItem?, in snapshot: [[String: Any]]? = nil) -> CGWindowID? {
        guard let item, let button = item.button, let window = button.window else { return nil }
        let localID = CGWindowID(exactly: window.windowNumber)
        let list = (snapshot ?? windows()).filter { ($0[kCGWindowLayer as String] as? Int) == Int(CGWindowLevelForKey(.statusWindow)) }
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

    static func items(excluding: Set<CGWindowID>, in snapshot: [[String: Any]]? = nil) -> [OrganizedMenuItem] {
        let windowList = snapshot ?? windows()
        let own = Dictionary(uniqueKeysWithValues: ownItems.compactMap { item -> (CGWindowID, (String, String, String))? in
            guard let id = statusWindowID(item.0, in: windowList) else { return nil }
            return (id, (item.1, item.2, item.3))
        })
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
        // Thaw 的几何查询包含屏外窗口；optionIncludingWindow 会漏掉隐藏项。
        if let bounds = ThawWindowCapture.getWindowBounds(for: id) { return bounds }
        let snapshot = windows()
        return currentFrame(id, in: snapshot)
    }

    static func currentFrame(_ id: CGWindowID, in snapshot: [[String: Any]]) -> CGRect? {
        snapshot.first { ($0[kCGWindowNumber as String] as? CGWindowID) == id }.flatMap(frame)
    }

}

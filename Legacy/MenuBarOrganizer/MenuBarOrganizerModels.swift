import AppKit

/// 仅保存可稳定识别的图标；匿名或重名项目不按窗口序号跨启动匹配。
struct OrganizedMenuItem: Identifiable {
    let id: CGWindowID
    let pid: pid_t
    let bundleID: String
    let title: String
    let applicationName: String
    let frame: CGRect
    var image: NSImage?
    var applicationPID: pid_t?
    var displayLabel: String?
    var displayWidth: CGFloat {
        max(30, min(title == "OneBoard.MacStatus" ? 48 : frame.width, 160))
    }
    var stableKey: String? {
        guard !bundleID.isEmpty, !title.isEmpty else { return nil }
        if bundleID == "com.apple.controlcenter" && title.hasPrefix("Item-") { return nil }
        return bundleID + "\u{1f}" + title
    }
    var name: String {
        let label = displayLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !label.isEmpty { return label }
        let app = applicationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let caption = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !app.isEmpty {
            return caption.isEmpty || caption == app || caption.hasPrefix("Item-") ? app : "\(app) · \(caption)"
        }
        if !caption.isEmpty && !caption.hasPrefix("Item-") { return caption }
        return L10n.tr("未识别的菜单栏图标")
    }
    var isProtected: Bool {
        bundleID == "com.apple.screencaptureui" ||
        (bundleID == Bundle.main.bundleIdentifier && title != "OneBoard.Calendar" && title != "OneBoard.MacStatus") ||
        (bundleID == "com.apple.controlcenter" && ["BentoBox", "BentoBox-0", "Clock", "AudioVideo", "AudioVideoModule", "com.apple.menuextra.audiovideo", "com.apple.menuextra.clock", "com.apple.menuextra.controlcenter"].contains(title))
    }
}

enum OrganizerIcon: String, CaseIterable {
    case chevron, arrow, dots, circle, squares
    var title: String {
        switch self {
        case .chevron: return "折线"
        case .arrow: return "箭头"
        case .dots: return "省略号"
        case .circle: return "圆点"
        case .squares: return "叠方块"
        }
    }
    func symbol(expanded: Bool) -> String {
        switch self {
        case .chevron: return expanded ? "chevron.up" : "chevron.down"
        case .arrow: return expanded ? "arrow.up" : "arrow.down"
        case .dots: return expanded ? "ellipsis.circle" : "ellipsis"
        case .circle: return expanded ? "circle" : "circle.fill"
        case .squares: return expanded ? "square.on.square" : "square.fill.on.square.fill"
        }
    }
}

enum OrganizerStyle: String, CaseIterable {
    case compact, rounded, capsule
    var title: String {
        switch self {
        case .compact: return "紧凑"
        case .rounded: return "圆角"
        case .capsule: return "胶囊"
        }
    }
    var radius: CGFloat { self == .compact ? 8 : self == .rounded ? 12 : 25 }
    var padding: CGFloat { self == .compact ? 4 : 5 }
}

enum OrganizerPosition: String, CaseIterable {
    case icon, center, mouse
    var title: String {
        switch self {
        case .icon: return "图标下方"
        case .center: return "屏幕居中"
        case .mouse: return "鼠标下方"
        }
    }
}

struct OrganizerPreferences: Codable, Equatable {
    var enabled = false
    var icon = OrganizerIcon.chevron.rawValue
    var style = OrganizerStyle.rounded.rawValue
    var position = OrganizerPosition.icon.rawValue
    var hiddenKeys: Set<String> = []
    var knownKeys: Set<String>? = nil
    var orderedKeys: [String]? = nil
    mutating func collectNewItems(_ items: [OrganizedMenuItem]) {
        let unique = OrganizerLayout.uniqueKeys(in: items)
        let eligible = Set(items.filter { !$0.isProtected }.compactMap(\.stableKey)).intersection(unique)
        hiddenKeys.formUnion(eligible.subtracting(knownKeys ?? []))
        knownKeys = (knownKeys ?? []).union(eligible)
    }
    static func canonicalTitle(_ title: String) -> String {
        ["WiFi": "com.apple.menuextra.wifi", "Bluetooth": "com.apple.menuextra.bluetooth",
         "Battery": "com.apple.menuextra.battery", "Clock": "com.apple.menuextra.clock",
         "BentoBox-0": "com.apple.menuextra.controlcenter", "AudioVideo": "com.apple.menuextra.audiovideo"][title] ?? title
    }
    mutating func migrateSystemIdentifiers() {
        for title in ["WiFi", "Bluetooth", "Battery", "Clock", "BentoBox-0"] {
            let old = "com.apple.controlcenter\u{1f}" + title
            let current = "com.apple.controlcenter\u{1f}" + Self.canonicalTitle(title)
            if knownKeys?.contains(current) != true && hiddenKeys.contains(old) { hiddenKeys.insert(current) }
            hiddenKeys.remove(old)
            if knownKeys?.remove(old) != nil { knownKeys?.insert(current) }
            orderedKeys = orderedKeys?.map { $0 == old ? current : $0 }
        }
    }
    static let defaultsKey = "menuBarOrganizer.preferences"

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: defaultsKey),
              var value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        value.migrateSystemIdentifiers()
        return value
    }
    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}

enum OrganizerLayout {
    static func temporaryFrameIsVisible(_ frame: CGRect, boundary: CGRect, anchor: CGRect, screen: CGRect) -> Bool {
        screen.contains(frame) && frame.minX >= boundary.maxX - 1 && frame.maxX <= anchor.minX + 1 &&
            abs(frame.midY - anchor.midY) < 2
    }

    static func temporaryShowDestination(item: OrganizedMenuItem, boundary: OrganizedMenuItem,
                                         candidates: [OrganizedMenuItem], screen: CGRect) -> (id: CGWindowID, left: Bool)? {
        // 隐藏分隔项可能横跨屏外数千点，临时展示只锚定本屏真实可见图标。
        guard let first = candidates.filter({
            $0.id != item.id && $0.id != boundary.id &&
            (!$0.isProtected || $0.title == "OneBoard.Main") &&
            abs($0.frame.midY - boundary.frame.midY) < 2 &&
            $0.frame.minX >= screen.minX && $0.frame.maxX <= screen.maxX &&
            $0.frame.minY >= screen.minY && $0.frame.maxY <= screen.maxY
        }).min(by: { $0.frame.minX < $1.frame.minX }),
        first.frame.minX - item.frame.width >= screen.minX else { return nil }
        return (first.id, true)
    }

    static func panelFrame(screen: CGRect, top: CGFloat, anchorX: CGFloat, size: CGSize) -> CGRect {
        let width = min(size.width, max(1, screen.width - 16))
        let height = min(size.height, max(1, screen.height - 16))
        return CGRect(x: min(max(anchorX - width / 2, screen.minX + 8), screen.maxX - width - 8),
                      y: max(screen.minY + 8, min(top - height - 6, screen.maxY - height - 8)),
                      width: width, height: height)
    }
    static func uniqueKeys(in items: [OrganizedMenuItem]) -> Set<String> {
        let counts = Dictionary(grouping: items.compactMap(\.stableKey), by: { $0 })
        return Set(counts.filter { $0.value.count == 1 }.keys)
    }
}

/// 仅管理 OneBoard 自己的状态项位置，不改其他应用的偏好。
enum OrganizerStatusPersistence {
    static let toggleName = "OneBoard.MenuOrganizer.Toggle"
    static let dividerName = "OneBoard.MenuOrganizer.Divider"
    static func positionKey(_ name: String) -> String { "NSStatusItem Preferred Position " + name }
    static func seedTogglePosition(in defaults: UserDefaults) {
        let key = positionKey(toggleName)
        if defaults.object(forKey: key) == nil { defaults.set(0, forKey: key) }
    }
}

/// 收纳只命中入口中央，左右边缘保留给原生排序，不合并拖动前后的窗口范围。
enum OrganizerDragHitRegion {
    static func collectionTarget(anchor: CGRect) -> CGRect {
        guard anchor.width > 0, anchor.height > 0 else { return .zero }
        return anchor.insetBy(dx: min(6, anchor.width / 4), dy: 3)
    }
}

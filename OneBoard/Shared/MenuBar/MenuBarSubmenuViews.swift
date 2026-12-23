import AppKit
import SwiftUI

private final class MenuBarSubmenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

enum MenuBarSubmenuKind: Equatable {
    case desktopNewFile, more
    case aiModels
    case accounts
    case maintenance
}

enum MenuBarLevel3Kind: Equatable {
    case aiClient(String)
    case codexAccounts
    case geminiAccounts
}

@MainActor
final class MenuBarSubmenuCoordinator: ObservableObject {
    static let shared = MenuBarSubmenuCoordinator()

    @Published private(set) var activeLevel2: MenuBarSubmenuKind?
    @Published private(set) var activeLevel3: MenuBarLevel3Kind?

    private var level2Panel: NSPanel?
    private var level3Panel: NSPanel?
    private var closeTask: Task<Void, Never>?

    private init() {}

    func cancelScheduledClose() {
        closeTask?.cancel()
        closeTask = nil
    }

    func scheduleClose(afterNanoseconds delay: UInt64 = 150_000_000) {
        closeTask?.cancel()
        closeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, let self else { return }
            let mouse = NSEvent.mouseLocation
            if self.isMouseInsideAnyPanel(point: mouse) {
                return
            }
            self.closeAll()
        }
    }

    func isMouseInsideAnyPanel(point: NSPoint) -> Bool {
        if let f2 = level2Panel?.frame, level2Panel?.isVisible == true, NSPointInRect(point, f2.insetBy(dx: -8, dy: -8)) {
            return true
        }
        if let f3 = level3Panel?.frame, level3Panel?.isVisible == true, NSPointInRect(point, f3.insetBy(dx: -8, dy: -8)) {
            return true
        }
        return false
    }

    func closeAll() {
        cancelScheduledClose()
        level3Panel?.close()
        level3Panel = nil
        level2Panel?.close()
        level2Panel = nil
        activeLevel3 = nil
        activeLevel2 = nil
    }

    func closeLevel3() {
        level3Panel?.close()
        level3Panel = nil
        activeLevel3 = nil
    }

    func openLevel2(_ kind: MenuBarSubmenuKind, anchor: NSView) {
        cancelScheduledClose()
        if activeLevel2 == kind, level2Panel?.isVisible == true {
            return
        }
        closeLevel3()
        activeLevel2 = kind

        let rootView = MenuBarLevel2SubmenuView(kind: kind)
        let panel = makeSubmenuPanel(rootView: rootView, width: 220)
        if kind == .maintenance {
            positionBelowAnchor(panel: panel, anchor: anchor)
        } else {
            position(panel: panel, nextTo: anchor, preferRight: true)
        }
        panel.orderFrontRegardless()
        level2Panel?.close()
        level2Panel = panel
    }

    func openLevel3(_ kind: MenuBarLevel3Kind, anchor: NSView) {
        cancelScheduledClose()
        if activeLevel3 == kind, level3Panel?.isVisible == true {
            return
        }
        activeLevel3 = kind

        let width: CGFloat = kind == .geminiAccounts ? 296 : 244
        let rootView = MenuBarLevel3SubmenuView(kind: kind)
        let panel = makeSubmenuPanel(rootView: rootView, width: width)
        position(panel: panel, nextTo: anchor, preferRight: true)
        panel.orderFrontRegardless()
        level3Panel?.close()
        level3Panel = panel
    }

    private func makeSubmenuPanel<V: View>(rootView: V, width: CGFloat) -> NSPanel {
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.wantsLayer = true
        hostingView.layer?.cornerRadius = InterfaceMetrics.panelRadius
        hostingView.layer?.masksToBounds = true
        let fitting = hostingView.fittingSize
        let size = CGSize(width: width, height: max(48, fitting.height))

        let panel = MenuBarSubmenuPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = hostingView
        return panel
    }

    private func position(panel: NSPanel, nextTo anchor: NSView, preferRight: Bool) {
        guard let anchorWindow = anchor.window else { return }
        let anchorRect = anchor.convert(anchor.bounds, to: nil)
        let screenRect = anchorWindow.convertToScreen(anchorRect)
        let parentFrame = anchorWindow.frame
        let screenFrame = anchorWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let size = panel.frame.size
        let gap: CGFloat = 6

        var x = preferRight ? (parentFrame.maxX + gap) : (parentFrame.minX - size.width - gap)
        if x + size.width > screenFrame.maxX - 8 {
            x = parentFrame.minX - size.width - gap
        }
        if x < screenFrame.minX + 8 {
            x = screenFrame.maxX - size.width - 8
        }

        var y = screenRect.maxY - size.height + 6
        if y < screenFrame.minY + 8 {
            y = screenFrame.minY + 8
        }
        if y + size.height > screenFrame.maxY - 8 {
            y = screenFrame.maxY - size.height - 8
        }

        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func positionBelowAnchor(panel: NSPanel, anchor: NSView) {
        guard let anchorWindow = anchor.window else { return }
        let anchorRect = anchor.convert(anchor.bounds, to: nil)
        let screenRect = anchorWindow.convertToScreen(anchorRect)
        let parentFrame = anchorWindow.frame
        let screenFrame = anchorWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let size = panel.frame.size
        let gap: CGFloat = 6

        var x = screenRect.maxX - size.width
        x = min(max(screenFrame.minX + 8, x), screenFrame.maxX - size.width - 8)

        var y = parentFrame.minY - size.height - gap
        if y < screenFrame.minY + 8 {
            y = min(screenFrame.maxY - size.height - 8, screenRect.maxY + gap)
        }
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

private struct MenuBarLevel2SubmenuView: View {
    let kind: MenuBarSubmenuKind
    @AppStorage(MenuPanelLayout.key) private var layoutData = Data()
    @ObservedObject private var coordinator = MenuBarSubmenuCoordinator.shared

    var body: some View {
        VStack(spacing: 2) {
            switch kind {
            case .more:
                let tools = MenuPanelLayout.current(layoutData).tools(.more).filter { $0.available(.shared) }
                let rows = VStack(spacing: 2) {
                    ForEach(tools) { tool in
                        if tool == .newFile {
                            SubmenuActionRow(title: tool.info.title, icon: tool.info.icon, targetID: tool.resolvedThemeIconTargetID()) {
                                if let anchor = MenuBarManager.shared.mainMenuPanel?.contentView {
                                    coordinator.openLevel2(.desktopNewFile, anchor: anchor)
                                }
                            }
                        } else {
                            SubmenuActionRow(title: tool.info.title, icon: tool.info.icon, targetID: tool.resolvedThemeIconTargetID()) { tool.run() }
                                .help(QuickLaunchBindings.featureOwner(tool.id) ?? tool.info.title)
                        }
                    }
                }
                if tools.count > 12 {
                    ScrollView { rows }.frame(height: 382)
                } else {
                    rows
                }
                Divider()
                SubmenuActionRow(title: L10n.tr("自定义菜单栏"), icon: "slider.horizontal.3") {
                    MenuBarManager.shared.closeMainMenuPanel()
                    SettingsWindowManager.shared.show(selectedTab: .menuLayout)
                }
            case .desktopNewFile:
                let enabledTypes = UserDefaults(suiteName: Constants.appGroupIdentifier)?
                    .stringArray(forKey: Constants.UserDefaultsKeys.enabledFileTypes) ?? ["txt", "docx", "xlsx"]
                ForEach(enabledTypes.compactMap(FinderFileKind.init(rawValue:)), id: \.self) { fileKind in
                    DesktopNewFileMenuRow(ext: fileKind.rawValue) {
                        MenuBarManager.shared.createDesktopFileFromPopover(kind: fileKind)
                    }
                }

            case .aiModels:
                let clients: [(id: String, title: String, brand: AIVendorBrand)] = [
                    ("codex", "Codex", .codex),
                    ("claude", "Claude Code", .claude),
                    ("antigravity", "Antigravity", .antigravity),
                    ("workbuddy", "WorkBuddy", .workbuddy),
                ]
                ForEach(clients, id: \.id) { client in
                    SubmenuVendorBranchRow(
                        title: client.title,
                        brand: client.brand,
                        isActive: coordinator.activeLevel3 == .aiClient(client.id)
                    ) { anchor in
                        coordinator.openLevel3(.aiClient(client.id), anchor: anchor)
                    }
                }
                Divider().opacity(0.45).padding(.vertical, 3)
                SubmenuActionRow(title: L10n.tr("管理 AI 模型…"), icon: "gearshape") {
                    MenuBarManager.shared.openAIModelSettingsFromPopover()
                }

            case .accounts:
                SubmenuVendorBranchRow(
                    title: L10n.tr("Codex 账号"),
                    brand: .codex,
                    isActive: coordinator.activeLevel3 == .codexAccounts
                ) { anchor in
                    coordinator.openLevel3(.codexAccounts, anchor: anchor)
                }
                SubmenuVendorActionRow(title: L10n.tr("Claude Code 账号…"), brand: .claude) {
                    coordinator.closeAll()
                    MenuBarManager.shared.openClaudeSettingsFromPopover()
                }
                SubmenuVendorBranchRow(
                    title: L10n.tr("Gemini 账号"),
                    brand: .gemini,
                    isActive: coordinator.activeLevel3 == .geminiAccounts
                ) { anchor in
                    coordinator.openLevel3(.geminiAccounts, anchor: anchor)
                }

            case .maintenance:
                SubmenuActionRow(title: L10n.tr("导出诊断日志…"), icon: "doc.text.magnifyingglass") {
                    MenuBarManager.shared.exportDiagnosticLogsFromPopover()
                }
                SubmenuActionRow(title: L10n.tr("清除 OneBoard 授权…"), icon: "lock.slash") {
                    MenuBarManager.shared.clearPrivacyAuthorizationsFromPopover()
                }
                SubmenuActionRow(title: L10n.tr("彻底卸载并清理残留…"), icon: "trash", destructive: true) {
                    MenuBarManager.shared.runUninstallerFromPopover()
                }
            }
        }
        .padding(6)
        .frame(width: 220)
        .featurePanelStyle()
        .onHover { hovering in
            if hovering {
                coordinator.cancelScheduledClose()
            } else {
                coordinator.scheduleClose()
            }
        }
    }
}

private struct MenuBarLevel3SubmenuView: View {
    let kind: MenuBarLevel3Kind
    @ObservedObject private var coordinator = MenuBarSubmenuCoordinator.shared

    private struct SubmenuAIProfile: Identifiable {
        let id: UUID
        let title: String
        let model: String
        let isActive: Bool
        let brand: AIVendorBrand
    }

    private struct SubmenuAccount: Identifiable {
        let id: UUID
        let title: String
        let isActive: Bool
        let isPending: Bool
    }

    private func fetchSubmenuDict() -> [String: Any] {
        guard let json = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.aiHub, action: "listSubmenuData"),
              let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return dict
    }

    private func aiProfiles(for clientID: String) -> [SubmenuAIProfile] {
        let brand: AIVendorBrand = switch clientID {
        case "codex": .codex
        case "claude": .claude
        case "antigravity": .antigravity
        case "workbuddy": .workbuddy
        default: .generic
        }
        let clients = (fetchSubmenuDict()["clients"] as? [[String: Any]]) ?? []
        guard let match = clients.first(where: { ($0["client"] as? String) == clientID }),
              let rawProfiles = match["profiles"] as? [[String: Any]] else {
            return []
        }
        return rawProfiles.compactMap { dict in
            guard let idStr = dict["id"] as? String, let id = UUID(uuidString: idStr) else { return nil }
            return SubmenuAIProfile(
                id: id,
                title: dict["title"] as? String ?? "",
                model: dict["model"] as? String ?? "",
                isActive: dict["isActive"] as? Bool ?? false,
                brand: brand
            )
        }
    }

    private func codexAccounts() -> [SubmenuAccount] {
        let raw = (fetchSubmenuDict()["codexAccounts"] as? [[String: Any]]) ?? []
        return raw.compactMap { dict in
            guard let idStr = dict["id"] as? String, let id = UUID(uuidString: idStr) else { return nil }
            return SubmenuAccount(
                id: id,
                title: dict["title"] as? String ?? "",
                isActive: dict["isActive"] as? Bool ?? false,
                isPending: dict["isPending"] as? Bool ?? false
            )
        }
    }

    private func geminiAccounts() -> [SubmenuAccount] {
        let raw = (fetchSubmenuDict()["geminiAccounts"] as? [[String: Any]]) ?? []
        return raw.compactMap { dict in
            guard let idStr = dict["id"] as? String, let id = UUID(uuidString: idStr) else { return nil }
            return SubmenuAccount(
                id: id,
                title: dict["title"] as? String ?? "",
                isActive: dict["isActive"] as? Bool ?? false,
                isPending: false
            )
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            switch kind {
            case .aiClient(let clientID):
                let profiles = aiProfiles(for: clientID)
                if profiles.isEmpty {
                    emptyRow(L10n.tr("暂无配置"))
                } else {
                    ForEach(profiles) { profile in
                        SubmenuVendorActionRow(
                            title: "\(profile.title) · \(profile.model)",
                            brand: profile.brand,
                            isSelected: profile.isActive
                        ) {
                            MenuBarManager.shared.switchAIModelFromPopover(profileID: profile.id)
                        }
                        .disabled(profile.isActive)
                    }
                }

            case .codexAccounts:
                let accounts = codexAccounts()
                let hasPending = accounts.contains(where: \.isPending)
                if accounts.isEmpty {
                    emptyRow(L10n.tr("暂无已保存账号"))
                } else {
                    ForEach(accounts) { account in
                        SubmenuActionRow(
                            title: account.title,
                            icon: account.isPending ? "hourglass" : (account.isActive ? "checkmark" : nil),
                            isSelected: account.isActive
                        ) {
                            MenuBarManager.shared.switchCodexAccountFromPopover(id: account.id)
                        }
                        .disabled(hasPending || account.isActive)
                    }
                }
                Divider().opacity(0.45).padding(.vertical, 2)
                SubmenuActionRow(title: L10n.tr("管理 Codex 账号…"), icon: "gearshape") {
                    MenuBarManager.shared.openCodexSettingsFromPopover()
                }

            case .geminiAccounts:
                let accounts = geminiAccounts()
                if accounts.isEmpty {
                    emptyRow(L10n.tr("暂无已保存账号"))
                } else {
                    ForEach(accounts) { account in
                        SubmenuVendorActionRow(
                            title: account.title,
                            brand: .gemini,
                            isSelected: account.isActive
                        ) {
                            MenuBarManager.shared.switchGeminiAccountFromPopover(id: account.id)
                        }
                    }
                }
                Divider().opacity(0.45).padding(.vertical, 2)
                SubmenuActionRow(title: L10n.tr("管理 Gemini 账号…"), icon: "gearshape") {
                    MenuBarManager.shared.openGeminiSettingsFromPopover()
                }
            }
        }
        .padding(7)
        .frame(width: kind == .geminiAccounts ? 296 : 244)
        .featurePanelStyle()
        .task(id: kind) {
            if case .geminiAccounts = kind {
                _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.aiHub, action: "syncAntigravity")
            }
        }
        .onHover { hovering in
            if hovering {
                coordinator.cancelScheduledClose()
            } else {
                coordinator.scheduleClose()
            }
        }
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
    }
}

private struct DesktopNewFileMenuRow: View {
    let ext: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                FileExtensionBadgeIcon(ext: ext)
                Text(L10n.format("新建 .%@ 文件", ext))
                    .font(.system(size: 13))
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovered ? SettingsPalette.accent.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

struct FileExtensionBadgeIcon: View {
    let ext: String

    private var tint: Color {
        Self.color(for: ext)
    }

    var body: some View {
        Text(".\(ext.prefix(4))")
            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
            .foregroundStyle(tint)
            .frame(width: 28, height: 18)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(tint.opacity(0.28), lineWidth: 0.7))
    }

    static func color(for ext: String) -> Color {
        let custom = UserDefaults(suiteName: Constants.appGroupIdentifier)?
            .dictionary(forKey: "finder_custom_file_colors") as? [String: String]
        if let name = custom?[ext.lowercased()] {
            switch name {
            case "blue": return .blue
            case "green": return .green
            case "cyan": return .cyan
            case "indigo": return .indigo
            case "orange": return .orange
            case "teal": return .teal
            case "pink": return .pink
            case "purple": return .purple
            default: return .secondary
            }
        }
        switch ext.lowercased() {
        case "docx", "ts": return .blue
        case "xlsx", "py": return .green
        case "md", "sql": return .cyan
        case "rtf": return .indigo
        case "json", "yaml", "js", "xml", "swift": return .orange
        case "csv": return .teal
        case "html": return .pink
        default: return .secondary
        }
    }
}

private struct SubmenuActionRow: View {
    let title: String
    let icon: String?
    var targetID: String? = nil
    var tint: Color = FeaturePalette.accent
    var isSelected: Bool = false
    var destructive: Bool = false
    let action: () -> Void

    @State private var hovered = false
    @ObservedObject private var themeManager = OneBoardThemeManager.shared

    var body: some View {
        let _ = themeManager.revision
        let hasCustomIcon = targetID.flatMap { themeManager.customIcon(for: $0) } != nil
        Button(action: action) {
            HStack(spacing: 8) {
                if hasCustomIcon, let targetID {
                    OneBoardCustomIconView(
                        targetID: targetID,
                        defaultSymbol: icon ?? "circle",
                        defaultColor: tint,
                        size: 16
                    )
                    .frame(width: 16)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(destructive ? .red : (isSelected ? FeaturePalette.accent : .secondary))
                        .frame(width: 16)
                }
                Text(title)
                    .font(OneBoardFontResolver.font(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(destructive ? .red : (isSelected ? FeaturePalette.accent : FeaturePalette.text))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(hovered ? FeaturePalette.hover : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hovered = hovering
            if hovering {
                MenuBarSubmenuCoordinator.shared.closeLevel3()
            }
        }
    }
}

private struct SubmenuBranchRow: View {
    let title: String
    let icon: String
    let isActive: Bool
    let onHoverOpen: (NSView) -> Void

    @State private var hovered = false
    @State private var anchorView: NSView?
    @ObservedObject private var themeManager = OneBoardThemeManager.shared

    var body: some View {
        let _ = themeManager.revision
        Button {
            if let anchorView { onHoverOpen(anchorView) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isActive ? FeaturePalette.accent : .secondary)
                    .frame(width: 16)
                Text(title)
                    .font(OneBoardFontResolver.font(size: 12, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? FeaturePalette.accent : FeaturePalette.text)
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background((hovered || isActive) ? FeaturePalette.accent.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(SubmenuAnchorResolver { view in
            if anchorView !== view {
                DispatchQueue.main.async { anchorView = view }
            }
        })
        .onHover { hovering in
            hovered = hovering
            if hovering, let anchorView {
                onHoverOpen(anchorView)
            }
        }
    }
}

private struct SubmenuVendorActionRow: View {
    let title: String
    let brand: AIVendorBrand
    var isSelected: Bool = false
    let action: () -> Void

    @State private var hovered = false
    @ObservedObject private var themeManager = OneBoardThemeManager.shared

    var body: some View {
        let _ = themeManager.revision
        Button(action: action) {
            HStack(spacing: 8) {
                AIVendorBrandIcon(brand: brand, size: 15)
                    .frame(width: 16)
                Text(title)
                    .font(OneBoardFontResolver.font(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? FeaturePalette.accent : FeaturePalette.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(FeaturePalette.accent)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(hovered ? FeaturePalette.hover : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hovered = hovering
            if hovering {
                MenuBarSubmenuCoordinator.shared.closeLevel3()
            }
        }
    }
}

private struct SubmenuVendorBranchRow: View {
    let title: String
    let brand: AIVendorBrand
    let isActive: Bool
    let onHoverOpen: (NSView) -> Void

    @State private var hovered = false
    @State private var anchorView: NSView?
    @ObservedObject private var themeManager = OneBoardThemeManager.shared

    var body: some View {
        let _ = themeManager.revision
        Button {
            if let anchorView { onHoverOpen(anchorView) }
        } label: {
            HStack(spacing: 8) {
                AIVendorBrandIcon(brand: brand, size: 15)
                    .frame(width: 16)
                Text(title)
                    .font(OneBoardFontResolver.font(size: 12, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? FeaturePalette.accent : FeaturePalette.text)
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background((hovered || isActive) ? FeaturePalette.accent.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(SubmenuAnchorResolver { view in
            if anchorView !== view {
                DispatchQueue.main.async { anchorView = view }
            }
        })
        .onHover { hovering in
            hovered = hovering
            if hovering, let anchorView {
                onHoverOpen(anchorView)
            }
        }
    }
}

private struct SubmenuAnchorResolver: NSViewRepresentable {
    let onResolve: (NSView) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        onResolve(view)
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        onResolve(nsView)
    }
}

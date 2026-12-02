import AppKit
import SwiftUI

private final class MenuBarSubmenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

enum MenuBarSubmenuKind: Equatable {
    case desktopNewFile
    case aiModels
    case accounts
    case maintenance
}

enum MenuBarLevel3Kind: Equatable {
    case aiClient(AIClient)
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
    @ObservedObject private var coordinator = MenuBarSubmenuCoordinator.shared

    var body: some View {
        VStack(spacing: 2) {
            switch kind {
            case .desktopNewFile:
                let enabledTypes = UserDefaults(suiteName: Constants.appGroupIdentifier)?
                    .stringArray(forKey: Constants.UserDefaultsKeys.enabledFileTypes) ?? ["txt", "docx", "xlsx"]
                ForEach(enabledTypes.compactMap(FinderFileKind.init(rawValue:)), id: \.self) { fileKind in
                    DesktopNewFileMenuRow(ext: fileKind.rawValue) {
                        MenuBarManager.shared.createDesktopFileFromPopover(kind: fileKind)
                    }
                }

            case .aiModels:
                ForEach(AIClient.allCases, id: \.self) { client in
                    SubmenuVendorBranchRow(
                        title: client.title,
                        brand: AIVendorBrand.from(client: client),
                        isActive: coordinator.activeLevel3 == .aiClient(client)
                    ) { anchor in
                        coordinator.openLevel3(.aiClient(client), anchor: anchor)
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
    private let aiStore = AIProviderStore.shared
    private let codexStore = CodexAccountStore.shared
    @ObservedObject private var geminiViewModel = GeminiAccountViewModel.shared

    var body: some View {
        VStack(spacing: 4) {
            switch kind {
            case .aiClient(let client):
                let profiles = aiStore.profiles.filter { $0.client == client }
                let activeID = aiStore.activeID(for: client)
                if profiles.isEmpty {
                    emptyRow(L10n.tr("暂无配置"))
                } else {
                    ForEach(profiles) { profile in
                        let isActive = activeID == profile.id
                        SubmenuVendorActionRow(
                            title: "\(profile.title) · \(profile.model)",
                            brand: AIVendorBrand.from(profile: profile),
                            isSelected: isActive
                        ) {
                            MenuBarManager.shared.switchAIModelFromPopover(profileID: profile.id)
                        }
                        .disabled(isActive)
                    }
                }

            case .codexAccounts:
                if codexStore.profiles.isEmpty {
                    emptyRow(L10n.tr("暂无已保存账号"))
                } else {
                    ForEach(codexStore.profiles) { profile in
                        let isActive = codexStore.activeAccountID == profile.id
                        let isPending = codexStore.pendingAccountID == profile.id
                        SubmenuActionRow(
                            title: profile.displayTitle,
                            icon: isPending ? "hourglass" : (isActive ? "checkmark" : nil),
                            isSelected: isActive
                        ) {
                            MenuBarManager.shared.switchCodexAccountFromPopover(id: profile.id)
                        }
                        .disabled(codexStore.pendingAccountID != nil || isActive)
                    }
                }
                Divider().opacity(0.45).padding(.vertical, 2)
                SubmenuActionRow(title: L10n.tr("管理 Codex 账号…"), icon: "gearshape") {
                    MenuBarManager.shared.openCodexSettingsFromPopover()
                }

            case .geminiAccounts:
                if geminiViewModel.profiles.isEmpty {
                    emptyRow(L10n.tr("暂无已保存账号"))
                } else {
                    ForEach(geminiViewModel.profiles) { profile in
                        GeminiDualQuotaAccountCard(
                            profile: profile,
                            isActive: geminiViewModel.activeAccountID == profile.id
                        ) {
                            MenuBarManager.shared.switchGeminiAccountFromPopover(id: profile.id)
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
                await geminiViewModel.syncExternalAntigravityAccount()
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

private struct GeminiDualQuotaAccountCard: View {
    let profile: GeminiAccountProfile
    let isActive: Bool
    let onSelect: () -> Void

    @State private var hovered = false

    var body: some View {
        Button {
            if !isActive { onSelect() }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    AIVendorBrandIcon(brand: .gemini, size: 14)
                    Text(profile.displayTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(FeaturePalette.text)
                        .lineLimit(1)
                    Spacer()
                    if isActive {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(FeaturePalette.accent)
                        Text(L10n.tr("当前使用"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(FeaturePalette.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(FeaturePalette.accent.opacity(0.14), in: Capsule())
                    }
                }

                let groups = profile.quotaGroupsSummary
                if groups.isEmpty {
                    if let lowest = profile.status?.lowestRemainingPercent {
                        Text(L10n.format("剩余 %@%", String(lowest)))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(L10n.tr("暂未获取额度"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(groups, id: \.groupTitle) { group in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(group.groupTitle)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(FeaturePalette.text)
                                    Spacer()
                                }
                                HStack(spacing: 8) {
                                    quotaBar(label: L10n.tr("5 小时"), percent: group.fiveHour)
                                    quotaBar(label: L10n.tr("每周"), percent: group.weekly)
                                }
                            }
                        }
                    }
                }
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isActive ? FeaturePalette.accent.opacity(0.08) : (hovered ? FeaturePalette.hover : FeaturePalette.surface))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isActive ? FeaturePalette.accent.opacity(0.45) : FeaturePalette.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }

    private func quotaBar(label: String, percent: Int?) -> some View {
        let value = max(0, min(100, percent ?? 0))
        let barColor: Color = {
            guard let percent else { return .secondary.opacity(0.3) }
            if percent <= 10 { return .red }
            if percent <= 30 { return .orange }
            return .green
        }()
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(percent.map { "\($0)%" } ?? "-")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(percent == 0 ? .red : .secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.1))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(percent == nil ? 0 : 3, geo.size.width * CGFloat(value) / 100))
                }
            }
            .frame(height: 5)
        }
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
    var isSelected: Bool = false
    var destructive: Bool = false
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(destructive ? .red : (isSelected ? FeaturePalette.accent : .secondary))
                        .frame(width: 16)
                }
                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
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

    var body: some View {
        Button {
            if let anchorView { onHoverOpen(anchorView) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isActive ? FeaturePalette.accent : .secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12, weight: isActive ? .semibold : .medium))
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

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                AIVendorBrandIcon(brand: brand, size: 15)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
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

    var body: some View {
        Button {
            if let anchorView { onHoverOpen(anchorView) }
        } label: {
            HStack(spacing: 8) {
                AIVendorBrandIcon(brand: brand, size: 15)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12, weight: isActive ? .semibold : .medium))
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

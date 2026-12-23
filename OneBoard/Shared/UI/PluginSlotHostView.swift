import AppKit
import Foundation
import OneBoardCore
import OneBoardDesignSystem
import SwiftUI

/// 动态承载外部原生 `.bundle` 插件注入的 SwiftUI/AppKit 设置卡片或视图控制器。
public struct PluginSlotHostView: View {
    public let pluginID: String
    public let slot: String
    public let fillsViewport: Bool

    @ObservedObject private var store = InstalledPluginStore.shared
    @ObservedObject private var registry = FeaturePluginRegistry.shared
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.liveCanvasPageID) private var envPageID
    @Environment(\.isLiveThemeCanvasSelecting) private var isSelecting
    @State private var measuredHeight: CGFloat?
    @State private var reloadError: String?

    public init(pluginID: String, slot: String, fillsViewport: Bool = false) {
        self.pluginID = pluginID
        self.slot = slot
        self.fillsViewport = fillsViewport
    }

    public var body: some View {
        let _ = themeManager.revision
        if registry.isActive(pluginID) {
            let record = store.installedPlugins.first(where: { $0.id == pluginID })
            if record?.manifest.kind == .nativeBundle && !store.hasActiveNativeRuntime(pluginID) {
                unavailableFallbackView(record: record)
            } else {
                let elementID = "pluginSlot:\(pluginID):\(slot)"
                let ov = themeManager.resolvedOverride(
                    elementID: elementID,
                    role: LiveCanvasElementKind.pluginSlot.rawValue,
                    pageID: envPageID
                )
                let runtimeToken = store.featureRuntimeID(pluginID)?.uuidString ?? "none"
                let baseContainer = PluginViewControllerContainer(
                    pluginID: pluginID,
                    slot: slot,
                    fillsViewport: fillsViewport,
                    measuredHeight: $measuredHeight
                )
                .frame(maxWidth: .infinity, maxHeight: fillsViewport ? .infinity : nil, alignment: .topLeading)
                .id("\(pluginID):\(slot):\(store.installedPlugins.count):\(runtimeToken)")

                styledContainer(baseContainer, override: ov)
                    .liveCanvasTarget(id: elementID, kind: .pluginSlot, label: L10n.tr("插件容器"))
            }
        }
    }

    @ViewBuilder
    private func unavailableFallbackView(record: InstalledPluginRecord?) -> some View {
        let pluginName = record?.manifest.name ?? pluginID
        let detail = reloadError ?? record?.lastError
        let card = SettingsCard(
            elementID: "pluginSlotFallback:\(pluginID):\(slot)",
            canvasLabel: L10n.tr("插件容器")
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text(L10n.tr("插件未能加载"))
                        .font(.headline)
                        .foregroundStyle(SettingsPalette.ink)
                    Text(pluginName)
                        .font(.subheadline)
                        .foregroundStyle(SettingsPalette.muted)
                        .lineLimit(1)
                }

                Text(
                    store.isSafeMode
                        ? L10n.tr("当前处于安全模式，已暂停加载外部插件。")
                        : L10n.tr("插件加载失败，常见原因为签名与主程序不一致或组件异常。请重新签名、更新或在插件市场重装后重试。")
                )
                .font(.callout)
                .foregroundStyle(SettingsPalette.muted)
                .fixedSize(horizontal: false, vertical: true)

                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(SettingsPalette.muted)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(
                            SettingsPalette.hover,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(SettingsPalette.border, lineWidth: 1)
                        )
                }

                if !store.isSafeMode {
                    HStack {
                        Button(L10n.tr("重新加载")) {
                            reloadError = nil
                            do {
                                _ = try store.reloadPlugin(id: pluginID)
                            } catch {
                                reloadError = error.localizedDescription
                            }
                        }
                        .buttonStyle(OneBoardSecondaryButtonStyle())
                    }
                }
            }
            .padding(16)
        }

        if fillsViewport {
            VStack(alignment: .leading, spacing: 0) {
                card
                Spacer(minLength: 0)
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            card
        }
    }

    @ViewBuilder
    private func styledContainer<Content: View>(
        _ content: Content,
        override ov: OneBoardElementStyleOverride?
    ) -> some View {
        if let ov, !ov.isEmpty {
            let cornerRadius = CGFloat(max(0, ov.cornerRadius ?? 0))
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            let blurValue = max(0, ov.blur ?? 0)
            let bgColor = ov.backgroundHex.flatMap {
                $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear))
            }
            let bgEndColor = ov.backgroundEndHex.flatMap {
                $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear))
            }
            let borderColor = ov.borderColorHex.flatMap {
                $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor))
            }
            let borderWidth = CGFloat(max(0, ov.borderWidth ?? (borderColor != nil ? 1.0 : 0.0)))
            let topAccent = ov.topAccentHex.flatMap {
                $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue))
            }
            let badge = ov.cornerBadge?.trimmingCharacters(in: .whitespacesAndNewlines)
            let shadowOpacity = min(0.45, max(0.0, ov.shadowOpacity ?? 0.0))
            let shadowRadius = CGFloat(min(28.0, max(0.0, ov.shadowRadius ?? 10.0)))
            let shadowColor = ov.shadowColorHex.flatMap {
                $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .black))
            } ?? Color.black
            let effectiveOpacity = ov.isHidden == true ? (isSelecting ? 0.25 : 0.0) : min(1.0, max(0.1, ov.opacity ?? 1.0))

            let padded = Group {
                if let ps = ov.paddingScale {
                    content.padding(CGFloat(ps) * 8)
                } else {
                    content
                }
            }
            .background {
                ZStack {
                    if blurValue > 0 {
                        let material: Material = blurValue >= 16 ? .regularMaterial : (blurValue >= 8 ? .thinMaterial : .ultraThinMaterial)
                        shape.fill(material)
                    }
                    if let bgColor, let bgEndColor {
                        shape.fill(
                            LinearGradient(colors: [bgColor, bgEndColor], startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                    } else if let bgColor {
                        shape.fill(bgColor)
                    }
                }
            }
            .overlay(alignment: .top) {
                if let topAccent {
                    topAccent
                        .frame(height: 3)
                        .frame(maxWidth: .infinity)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(topAccent ?? SettingsPalette.accent, in: Capsule())
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }

            Group {
                if cornerRadius > 0 || topAccent != nil {
                    padded.clipShape(shape)
                } else {
                    padded
                }
            }
            .overlay {
                if borderWidth > 0 {
                    shape
                        .strokeBorder(borderColor ?? SettingsPalette.border, lineWidth: borderWidth)
                        .allowsHitTesting(false)
                }
            }
            .shadow(color: shadowOpacity > 0 ? shadowColor.opacity(shadowOpacity) : .clear, radius: shadowRadius, y: 2)
            .opacity(effectiveOpacity)
        } else {
            content
        }
    }
}

private struct PluginViewControllerContainer: NSViewControllerRepresentable {
    let pluginID: String
    let slot: String
    let fillsViewport: Bool
    @Binding var measuredHeight: CGFloat?

    func makeNSViewController(context: Context) -> PluginSlotContainerController {
        PluginSlotContainerController(
            slotIdentifier: "OneBoardPluginSlot:\(pluginID):\(slot)",
            fillsViewport: fillsViewport,
            makeChild: { [pluginID, slot] in
                InstalledPluginStore.shared.makeSettingsViewController(forPluginID: pluginID, slot: slot)
            },
            onHeightMeasured: { height in
                if measuredHeight == nil || abs((measuredHeight ?? 0) - height) > 1 {
                    measuredHeight = height
                }
            }
        )
    }

    func updateNSViewController(_ nsViewController: PluginSlotContainerController, context: Context) {}

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsViewController: PluginSlotContainerController,
        context: Context
    ) -> CGSize? {
        if fillsViewport {
            return CGSize(
                width: proposal.width ?? 600,
                height: (proposal.height.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }) ?? 600
            )
        }
        if let proposedHeight = proposal.height, proposedHeight.isFinite, proposedHeight > 0 {
            nsViewController.setUnconstrainedHeight(false)
            return CGSize(
                width: proposal.width ?? 600,
                height: proposedHeight
            )
        }
        nsViewController.setUnconstrainedHeight(true)
        return CGSize(
            width: proposal.width ?? 600,
            height: max(44, measuredHeight ?? 240)
        )
    }
}

/// 隔离宿主 `NSViewController` 生命周期与异步高度测量，避免在 SwiftUI `sizeThatFits` 中触发重入布局。
internal final class PluginSlotContainerController: NSViewController {
    private let slotIdentifier: String
    private let fillsViewport: Bool
    private let makeChild: () -> NSViewController?
    private let onHeightMeasured: (CGFloat) -> Void
    private var childViewController: NSViewController?
    private var bottomConstraint: NSLayoutConstraint?
    private var isUnconstrainedHeight: Bool
    private var pendingMeasure = false
    private var lastReportedHeight: CGFloat = 0
    private var lastMeasuredWidth: CGFloat = 0
    private var frameObserver: NSObjectProtocol?

    init(
        slotIdentifier: String = "OneBoardPluginSlot",
        fillsViewport: Bool = false,
        makeChild: @escaping () -> NSViewController?,
        onHeightMeasured: @escaping (CGFloat) -> Void
    ) {
        self.slotIdentifier = slotIdentifier
        self.fillsViewport = fillsViewport
        self.isUnconstrainedHeight = !fillsViewport
        self.makeChild = makeChild
        self.onHeightMeasured = onHeightMeasured
        super.init(nibName: nil, bundle: nil)
    }

    deinit {
        if let frameObserver {
            NotificationCenter.default.removeObserver(frameObserver)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let container = NSView()
        container.identifier = NSUserInterfaceItemIdentifier(slotIdentifier)
        view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.clipsToBounds = true
        guard let child = makeChild() else { return }
        childViewController = child
        addChild(child)
        child.view.translatesAutoresizingMaskIntoConstraints = false
        child.view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        child.view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        child.view.setContentHuggingPriority(.defaultLow, for: .vertical)
        child.view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.addSubview(child.view)

        let bottom = child.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        bottom.isActive = fillsViewport || !isUnconstrainedHeight
        bottomConstraint = bottom

        NSLayoutConstraint.activate([
            child.view.topAnchor.constraint(equalTo: view.topAnchor),
            child.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            child.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        if !fillsViewport {
            child.view.postsFrameChangedNotifications = true
            frameObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: child.view,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.scheduleHeightMeasurement()
                }
            }
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        scheduleHeightMeasurement()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if abs(view.bounds.width - lastMeasuredWidth) > 1 {
            lastMeasuredWidth = view.bounds.width
            lastReportedHeight = 0
        }
        scheduleHeightMeasurement()
    }

    func setUnconstrainedHeight(_ unconstrained: Bool) {
        guard !fillsViewport, isUnconstrainedHeight != unconstrained else { return }
        isUnconstrainedHeight = unconstrained
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.bottomConstraint?.isActive = !self.isUnconstrainedHeight
            if self.isUnconstrainedHeight {
                self.scheduleHeightMeasurement()
            }
        }
    }

    private func scheduleHeightMeasurement() {
        guard !fillsViewport, isUnconstrainedHeight, !pendingMeasure else { return }
        pendingMeasure = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingMeasure = false
            guard !self.fillsViewport, self.isUnconstrainedHeight, let child = self.childViewController else { return }
            guard self.view.bounds.width > 1 else { return }
            let fit = child.view.fittingSize
            let height = max(44, fit.height)
            guard height.isFinite, abs(height - self.lastReportedHeight) > 1 else { return }
            self.lastReportedHeight = height
            self.onHeightMeasured(height)
        }
    }
}

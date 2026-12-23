import AppKit
import Foundation
import OneBoardCore
import SwiftUI

/// 动态承载外部原生 `.bundle` 插件注入的 SwiftUI/AppKit 设置卡片或视图控制器。
public struct PluginSlotHostView: View {
    public let pluginID: String
    public let slot: String
    public let fillsViewport: Bool

    @ObservedObject private var store = InstalledPluginStore.shared
    @ObservedObject private var registry = FeaturePluginRegistry.shared
    @State private var measuredHeight: CGFloat?

    public init(pluginID: String, slot: String, fillsViewport: Bool = false) {
        self.pluginID = pluginID
        self.slot = slot
        self.fillsViewport = fillsViewport
    }

    public var body: some View {
        if registry.isActive(pluginID) {
            PluginViewControllerContainer(
                pluginID: pluginID,
                slot: slot,
                fillsViewport: fillsViewport,
                measuredHeight: $measuredHeight
            )
            .frame(maxWidth: .infinity, maxHeight: fillsViewport ? .infinity : nil, alignment: .topLeading)
            .id("\(pluginID):\(slot):\(store.installedPlugins.count)")
            .liveCanvasTarget(id: "pluginSlot:\(pluginID):\(slot)", kind: .settingsCard, label: L10n.tr("插件卡片容器"))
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

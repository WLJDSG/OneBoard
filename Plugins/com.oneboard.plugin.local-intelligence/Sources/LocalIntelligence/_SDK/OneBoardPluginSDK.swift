import AppKit
import Foundation
import LocalAuthentication
import SwiftUI

/// 宿主向外部原生 `.bundle` 插件暴露的零 Swift ABI 耦合桥接协议（纯 `@objc` 运行时派发）。
/// 与宿主 `OneBoardCore/HostManagedHelperRuntime.swift` 保持严格一致的 `@objc` 方法签名。
@objc(OneBoardPluginHostContext)
public protocol OneBoardPluginHostContext: NSObjectProtocol {
    func localize(_ key: String) -> String
    func hasFullDiskAccess() -> Bool
    @MainActor func openFullDiskAccessSettings()
    func hasAccessibilityPermission() -> Bool
    @MainActor func promptAccessibilityPermission()
    func hasScreenRecordingPermission() -> Bool
    @MainActor func openScreenRecordingSettings()
    @MainActor func readClipboardString() -> String
    @MainActor func writeClipboardString(_ text: String)
    @MainActor @objc optional func openSettings(tab: String)
    @objc optional func completeAI(
        selection: String,
        prompt: String,
        bypassProxy: Bool,
        completion: @escaping @Sendable (String?, String?) -> Void
    )
    func log(level: String, message: String)
    func pluginDataDirectory(for pluginID: String) -> String
    @MainActor @objc optional func isPluginEnabled(_ pluginID: String) -> Bool
    @MainActor @objc optional func performPluginAction(pluginID: String, action: String, payloadJSON: String?) -> String?
    @MainActor @objc optional func publishEvent(topic: String, payloadJSON: String?)
    @MainActor @objc optional func reloadWidgets()
    @objc optional func readSelectedText(completion: @escaping @Sendable (String?) -> Void)
    @objc optional func completeAIWithAttachments(
        selection: String,
        prompt: String,
        attachmentsJSON: String?,
        bypassProxy: Bool,
        completion: @escaping @Sendable (String?, String?) -> Void
    )
    @objc optional func hasCalendarPermission() -> Bool
    @objc optional func hasRemindersPermission() -> Bool
    @objc optional func requestCalendarAccess(completion: @escaping @Sendable (Bool) -> Void)
    @objc optional func requestRemindersAccess(completion: @escaping @Sendable (Bool) -> Void)
    @objc optional func hasNotificationPermission(completion: @escaping @Sendable (Bool) -> Void)
    @objc optional func hasAutomationPermission() -> Bool
    @MainActor @objc optional func openPermissionSettings(_ kind: String)
}

/// 官方原生 `.bundle` 动态插件入口契约（通过 `Bundle.principalClass` 加载）。
@objc(OneBoardNativePluginEntryPoint)
public protocol OneBoardNativePluginEntryPoint: NSObjectProtocol {
    @MainActor @objc optional func configure(host: OneBoardPluginHostContext)
    @MainActor func activate()
    @MainActor func deactivate()
    @MainActor @objc optional func makeSettingsViewController(forSlot slot: String) -> NSViewController?
    @MainActor @objc optional func performAction(_ action: String, payloadJSON: String?) -> String?
    @MainActor @objc optional func receiveEvent(topic: String, payloadJSON: String?)
    @MainActor @objc optional func completeAIAsync(
        selection: String,
        prompt: String,
        attachmentsJSON: String?,
        bypassProxy: Bool,
        completion: @escaping @Sendable (String?, String?) -> Void
    )
}

/// 插件进程内线程安全持有宿主上下文的弱引用，并提供本地化、权限与日志桥接。
public enum PluginHostBridge {
    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        weak var context: OneBoardPluginHostContext?
    }
    private static let box = Box()

    public static var context: OneBoardPluginHostContext? {
        get { box.lock.withLock { box.context } }
        set { box.lock.withLock { box.context = newValue } }
    }

    public static func localize(_ key: String) -> String {
        context?.localize(key) ?? key
    }

    public static func format(_ key: String, _ args: String...) -> String {
        var result = localize(key)
        for arg in args {
            if let range = result.range(of: "%@") {
                result.replaceSubrange(range, with: arg)
            }
        }
        return result
    }

    public static func hasFullDiskAccess() -> Bool {
        context?.hasFullDiskAccess() ?? false
    }

    @MainActor
    public static func openFullDiskAccessSettings() {
        context?.openFullDiskAccessSettings()
    }

    public static func hasAccessibilityPermission() -> Bool {
        context?.hasAccessibilityPermission() ?? false
    }

    @MainActor
    public static func promptAccessibilityPermission() {
        context?.promptAccessibilityPermission()
    }

    public static func hasScreenRecordingPermission() -> Bool {
        context?.hasScreenRecordingPermission() ?? false
    }

    @MainActor
    public static func openScreenRecordingSettings() {
        context?.openScreenRecordingSettings()
    }

    @MainActor
    public static func openSettings(tab: String) {
        context?.openSettings?(tab: tab)
    }

    public static func completeAI(
        selection: String,
        prompt: String,
        bypassProxy: Bool = false
    ) async throws -> String {
        guard let ctx = context, ctx.responds(to: #selector(OneBoardPluginHostContext.completeAI(selection:prompt:bypassProxy:completion:))) else {
            throw NSError(domain: "com.oneboard.plugin.ai", code: -1, userInfo: [NSLocalizedDescriptionKey: localize("当前宿主未配置可用 AI 通道")])
        }
        return try await withCheckedThrowingContinuation { continuation in
            ctx.completeAI?(selection: selection, prompt: prompt, bypassProxy: bypassProxy) { text, errorMessage in
                if let text {
                    continuation.resume(returning: text)
                } else {
                    continuation.resume(throwing: NSError(
                        domain: "com.oneboard.plugin.ai",
                        code: -2,
                        userInfo: [NSLocalizedDescriptionKey: errorMessage ?? "AI 请求失败"]
                    ))
                }
            }
        }
    }

    public static func log(level: String = "info", _ message: String) {
        context?.log(level: level, message: message)
    }

    public static func pluginDataDirectory(for pluginID: String) -> String? {
        context?.pluginDataDirectory(for: pluginID)
    }

    @MainActor
    public static func isPluginEnabled(_ pluginID: String) -> Bool {
        context?.isPluginEnabled?(pluginID) ?? false
    }

    @MainActor
    @discardableResult
    public static func performPluginAction(pluginID: String, action: String, payloadJSON: String? = nil) -> String? {
        context?.performPluginAction?(pluginID: pluginID, action: action, payloadJSON: payloadJSON)
    }

    @MainActor
    public static func publishEvent(topic: String, payloadJSON: String? = nil) {
        context?.publishEvent?(topic: topic, payloadJSON: payloadJSON)
    }

    @MainActor
    public static func reloadWidgets() {
        context?.reloadWidgets?()
    }

    public static func readSelectedText() async -> String? {
        guard let ctx = context, ctx.responds(to: #selector(OneBoardPluginHostContext.readSelectedText(completion:))) else {
            return nil
        }
        return await withCheckedContinuation { continuation in
            ctx.readSelectedText? { text in
                continuation.resume(returning: text)
            }
        }
    }

    public static func completeAIWithAttachments(
        selection: String,
        prompt: String,
        attachmentsJSON: String? = nil,
        bypassProxy: Bool = false
    ) async throws -> String {
        guard let ctx = context else {
            throw NSError(domain: "com.oneboard.plugin.ai", code: -1, userInfo: [NSLocalizedDescriptionKey: localize("当前宿主未配置可用 AI 通道")])
        }
        if ctx.responds(to: #selector(OneBoardPluginHostContext.completeAIWithAttachments(selection:prompt:attachmentsJSON:bypassProxy:completion:))) {
            return try await withCheckedThrowingContinuation { continuation in
                ctx.completeAIWithAttachments?(selection: selection, prompt: prompt, attachmentsJSON: attachmentsJSON, bypassProxy: bypassProxy) { text, errorMessage in
                    if let text {
                        continuation.resume(returning: text)
                    } else {
                        continuation.resume(throwing: NSError(
                            domain: "com.oneboard.plugin.ai",
                            code: -2,
                            userInfo: [NSLocalizedDescriptionKey: errorMessage ?? "AI 请求失败"]
                        ))
                    }
                }
            }
        }
        return try await completeAI(selection: selection, prompt: prompt, bypassProxy: bypassProxy)
    }

    public static func hasCalendarPermission() -> Bool {
        context?.hasCalendarPermission?() ?? false
    }

    public static func hasRemindersPermission() -> Bool {
        context?.hasRemindersPermission?() ?? false
    }

    public static func requestCalendarAccess() async -> Bool {
        guard let ctx = context,
              ctx.responds(to: #selector(OneBoardPluginHostContext.requestCalendarAccess(completion:))) else {
            return hasCalendarPermission()
        }
        return await withCheckedContinuation { continuation in
            ctx.requestCalendarAccess? { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    public static func requestRemindersAccess() async -> Bool {
        guard let ctx = context,
              ctx.responds(to: #selector(OneBoardPluginHostContext.requestRemindersAccess(completion:))) else {
            return hasRemindersPermission()
        }
        return await withCheckedContinuation { continuation in
            ctx.requestRemindersAccess? { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    public static func hasAutomationPermission() -> Bool {
        context?.hasAutomationPermission?() ?? false
    }

    @MainActor
    public static func openPermissionSettings(_ kind: String) {
        context?.openPermissionSettings?(kind)
    }
}

/// 插件侧独立本机生物识别/登录密码确认器（零宿主符号依赖）。
public enum PluginBiometricAuthError: LocalizedError, Sendable {
    case cancelled
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .cancelled:
            return PluginHostBridge.localize("已取消身份验证")
        case .failed(let message):
            return message
        }
    }
}

public protocol PluginSensitiveAuthorizing: Sendable {
    func authorize(reason: String) async throws
}

public struct PluginBiometricAuthorizer: PluginSensitiveAuthorizing, Sendable {
    public init() {}

    public func authorize(reason: String) async throws {
        try await withCheckedThrowingContinuation { continuation in
            let context = LAContext()
            var authError: NSError?
            let policy: LAPolicy = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError)
                ? .deviceOwnerAuthentication
                : .deviceOwnerAuthenticationWithBiometrics
            context.evaluatePolicy(policy, localizedReason: reason) { success, error in
                if success {
                    continuation.resume()
                } else if let laError = error as? LAError,
                          laError.code == .userCancel || laError.code == .appCancel || laError.code == .systemCancel {
                    continuation.resume(throwing: PluginBiometricAuthError.cancelled)
                } else {
                    continuation.resume(throwing: PluginBiometricAuthError.failed(error?.localizedDescription ?? "身份验证失败"))
                }
            }
        }
    }
}

/// 轻量进程执行器（无第三方依赖，供原生插件独立运行系统命令）。
public struct PluginProcessResult: Sendable {
    public let exitCode: Int32
    public let stdoutData: Data
    public let stderrData: Data
}

public enum PluginProcessRunner {
    public static func run(
        executablePath: String,
        arguments: [String] = [],
        timeout: TimeInterval = 10
    ) -> PluginProcessResult {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            return PluginProcessResult(exitCode: -1, stdoutData: Data(), stderrData: Data())
        }

        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            proc.terminate()
            _ = sem.wait(timeout: .now() + 1)
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        return PluginProcessResult(exitCode: proc.terminationStatus, stdoutData: outData, stderrData: errData)
    }
}

/// 插件独立非激活浮窗面板（对齐宿主菜单栏浮窗定位与视觉风格）。
public final class PluginFloatingPanel: NSPanel {
    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public static func makeFloating(size: CGSize, rootView: some View) -> PluginFloatingPanel {
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.wantsLayer = true
        hostingView.layer?.cornerRadius = 16
        hostingView.layer?.masksToBounds = true

        let panel = PluginFloatingPanel(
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

    public func positionAtTopRight(margin: CGFloat = 14) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else { return }
        let x = visibleFrame.maxX - frame.width - margin
        let y = visibleFrame.maxY - frame.height - margin
        setFrameOrigin(NSPoint(x: x, y: y))
    }
}

// MARK: - OneBoard 视觉样式对齐组件（零宿主符号依赖）

public enum PluginPalette {
    public static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.43, green: 0.76, blue: 0.69, alpha: 1)
            : NSColor(red: 0.22, green: 0.36, blue: 0.88, alpha: 1)
    })
    public static let canvas = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.14, alpha: 1) : NSColor(white: 0.96, alpha: 1)
    })
    public static let surface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.18, alpha: 1) : .white
    })
    public static let elevated = Color(nsColor: .windowBackgroundColor)
    public static let hover = Color.primary.opacity(0.055)
    public static let border = Color.primary.opacity(0.09)
    public static let ink = Color.primary
    public static let text = Color.primary
    public static let muted = Color.secondary
    public static let secondary = Color.secondary
    public static let onAccent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .black : .white
    })
    public static let teal = Color(nsColor: .systemTeal)
    public static let warning = Color.orange
}

public enum PluginMetrics {
    public static let pageInset: CGFloat = 28
    public static let panelInset: CGFloat = 16
    public static let cardRadius: CGFloat = 12
    public static let controlRadius: CGFloat = 8
    public static let controlHeight: CGFloat = 30
}

public enum PluginMotion {
    public static let feedback = Animation.easeOut(duration: 0.14)
    public static let revealDuration: Double = 0.22
    public static let dismissDuration: Double = 0.16

    public static func panelDuration(presenting: Bool, reduceMotion: Bool) -> Double {
        if reduceMotion { return 0.0 }
        return presenting ? revealDuration : dismissDuration
    }
}
public typealias InterfaceMotion = PluginMotion

public struct PluginFieldStyle: LabeledContentStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 24) {
            configuration.label.font(.system(size: 13, weight: .medium))
            Spacer(minLength: 20)
            configuration.content.foregroundStyle(.secondary)
        }
    }
}
public typealias SettingsFieldStyle = PluginFieldStyle

public struct PluginSettingsCard<Content: View>: View {
    private let content: () -> Content

    public init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    public var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PluginPalette.surface, in: RoundedRectangle(cornerRadius: PluginMetrics.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PluginMetrics.cardRadius, style: .continuous)
                    .strokeBorder(PluginPalette.border, lineWidth: 1)
            )
            .labeledContentStyle(PluginFieldStyle())
            .toggleStyle(SettingsToggleStyle())
            .controlSize(.regular)
            .tint(PluginPalette.accent)
    }
}

public struct PluginBadgeIcon: View {
    public let symbol: String
    public let color: Color
    public let size: CGFloat

    public init(symbol: String, color: Color, size: CGFloat = 28) {
        self.symbol = symbol
        self.color = color
        self.size = size
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(color)
            Image(systemName: symbol)
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

public struct PluginActionStyle: ButtonStyle {
    public let prominent: Bool
    @Environment(\.isEnabled) private var enabled

    public init(prominent: Bool = false) {
        self.prominent = prominent
    }

    public func makeBody(configuration: Configuration) -> some View {
        ActionBody(configuration: configuration, prominent: prominent, enabled: enabled)
    }

    private struct ActionBody: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        let enabled: Bool
        @State private var hovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12)
                .frame(minHeight: PluginMetrics.controlHeight)
                .foregroundStyle(prominent ? PluginPalette.onAccent : PluginPalette.ink)
                .background(
                    prominent ? PluginPalette.accent : PluginPalette.hover,
                    in: RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous)
                        .strokeBorder(hovered && enabled ? PluginPalette.accent.opacity(0.45) : .clear, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous))
                .scaleEffect(enabled && configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.4)
                .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.78), value: configuration.isPressed)
                .animation(reduceMotion ? nil : PluginMotion.feedback, value: hovered)
                .onHover { hovered = $0 }
        }
    }
}

public struct PluginEmptyState: View {
    public let title: String
    public let subtitle: String
    public let icon: String

    public init(title: String, subtitle: String, icon: String) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
    }

    public var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.primary)
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, 16)
    }
}

public struct PluginPanelHeader<Actions: View>: View {
    public let title: String
    public let subtitle: String
    public let icon: String
    private let actions: () -> Actions

    public init(title: String, subtitle: String, icon: String, @ViewBuilder actions: @escaping () -> Actions) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.actions = actions
    }

    public var body: some View {
        HStack(spacing: 10) {
            PluginBadgeIcon(symbol: icon, color: PluginPalette.accent, size: 28)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(PluginPalette.text)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                actions()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

public struct PluginPanelIconButton: View {
    public let icon: String
    public let title: String
    public let selected: Bool
    public let action: () -> Void

    public init(icon: String, title: String, selected: Bool = false, action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.selected = selected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(selected ? PluginPalette.accent : .secondary)
                .frame(width: 26, height: 26)
                .background(
                    selected ? PluginPalette.accent.opacity(0.14) : PluginPalette.hover,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .help(title)
    }
}

public struct PluginPickerOption<Value: Hashable>: Identifiable {
    public let value: Value
    public let title: String
    public var label: String { title }
    public var id: Value { value }

    public init(_ value: Value, _ title: String) {
        self.value = value
        self.title = title
    }
}

public struct PluginSegmentedPicker<Value: Hashable>: View {
    public var title: String? = nil
    @Binding public var selection: Value
    public let options: [PluginPickerOption<Value>]
    public var compact: Bool = false

    public init(title: String? = nil, selection: Binding<Value>, options: [PluginPickerOption<Value>], compact: Bool = false) {
        self.title = title
        self._selection = selection
        self.options = options
        self.compact = compact
    }

    public var body: some View {
        if let title {
            LabeledContent(title) { pickerBody }
        } else {
            pickerBody
        }
    }

    private var pickerBody: some View {
        HStack(spacing: 3) {
            ForEach(options) { option in
                Button {
                    selection = option.value
                } label: {
                    Text(option.label)
                        .font(.system(size: compact ? 11.5 : 12, weight: selection == option.value ? .semibold : .medium))
                        .lineLimit(1)
                }
                .buttonStyle(FeatureSelectionStyle(selected: selection == option.value, horizontalPadding: compact ? 8 : 11))
            }
        }
        .padding(3)
        .background(
            PluginPalette.hover.opacity(0.65),
            in: RoundedRectangle(cornerRadius: PluginMetrics.controlRadius + 3, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: PluginMetrics.controlRadius + 3, style: .continuous)
                .strokeBorder(PluginPalette.border, lineWidth: 1)
        )
        .fixedSize(horizontal: true, vertical: true)
    }
}

/// 统一下拉选择框：纯 SwiftUI 触发框（30pt 高、8pt 圆角、中性底色细边框、悬停高亮）+ 原生 NSMenu 精确弹出。
public struct PluginDropdownPicker<Value: Hashable>: View {
    public var title: String? = nil
    @Binding public var selection: Value
    public let options: [PluginPickerOption<Value>]
    public var width: CGFloat? = 180
    public var compact: Bool = false

    @State private var hovered = false
    @State private var anchorView: NSView?
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        title: String? = nil,
        selection: Binding<Value>,
        options: [PluginPickerOption<Value>],
        width: CGFloat? = 180,
        compact: Bool = false
    ) {
        self.title = title
        self._selection = selection
        self.options = options
        self.width = width
        self.compact = compact
    }

    private var selectedLabel: String {
        options.first(where: { $0.value == selection })?.label ?? options.first?.label ?? ""
    }

    public var body: some View {
        if let title {
            LabeledContent(title) { trigger }
        } else {
            trigger
        }
    }

    private var trigger: some View {
        Button(action: showMenu) {
            HStack(spacing: 6) {
                Text(selectedLabel)
                    .font(.system(size: compact ? 11.5 : 12, weight: .medium))
                    .foregroundStyle(enabled ? PluginPalette.ink : PluginPalette.muted)
                    .lineLimit(1)
                if width != nil {
                    Spacer(minLength: 4)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, compact ? 9 : 10)
            .frame(minWidth: width, minHeight: compact ? 26 : PluginMetrics.controlHeight, alignment: .leading)
            .fixedSize(horizontal: true, vertical: true)
            .background(
                hovered && enabled ? PluginPalette.hover : PluginPalette.surface,
                in: RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous)
                    .strokeBorder(hovered && enabled ? PluginPalette.accent.opacity(0.45) : PluginPalette.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(PluginDropdownMenuAnchor { view in
            if anchorView !== view {
                DispatchQueue.main.async { anchorView = view }
            }
        })
        .opacity(enabled ? 1 : 0.45)
        .animation(reduceMotion ? nil : PluginMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }

    private func showMenu() {
        guard enabled, let anchor = anchorView, !options.isEmpty else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.minimumWidth = max(anchor.bounds.width, 110)

        let target = PluginDropdownMenuTarget { index in
            guard options.indices.contains(index) else { return }
            selection = options[index].value
        }

        for (index, option) in options.enumerated() {
            let item = NSMenuItem(title: option.label, action: #selector(PluginDropdownMenuTarget.pick(_:)), keyEquivalent: "")
            item.target = target
            item.tag = index
            item.state = option.value == selection ? .on : .off
            item.isEnabled = true
            menu.addItem(item)
        }

        _ = withExtendedLifetime(target) {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: anchor)
        }
    }
}

private struct PluginDropdownMenuAnchor: NSViewRepresentable {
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

@MainActor
private final class PluginDropdownMenuTarget: NSObject {
    let onSelect: (Int) -> Void

    init(onSelect: @escaping (Int) -> Void) {
        self.onSelect = onSelect
    }

    @objc func pick(_ sender: NSMenuItem) {
        onSelect(sender.tag)
    }
}


public struct FeatureSelectionStyle: ButtonStyle {
    public let selected: Bool
    public let horizontalPadding: CGFloat

    public init(selected: Bool, horizontalPadding: CGFloat = 10) {
        self.selected = selected
        self.horizontalPadding = horizontalPadding
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? PluginPalette.accent : PluginPalette.ink)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 5)
            .background(
                selected ? PluginPalette.accent.opacity(0.13) : PluginPalette.surface,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(selected ? PluginPalette.accent.opacity(0.35) : PluginPalette.border, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.78 : 1.0)
    }
}

public struct PluginBackdrop: View {
    public init() {}
    public var body: some View {
        PluginPalette.canvas.ignoresSafeArea()
    }
}

public struct PluginSettingsForm<Content: View>: View {
    public var inset: CGFloat
    public var scrollable: Bool
    private let content: () -> Content

    public init(
        inset: CGFloat = PluginMetrics.pageInset,
        scrollable: Bool = true,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.inset = inset
        self.scrollable = scrollable
        self.content = content
    }

    public var body: some View {
        Group {
            if scrollable {
                ScrollView {
                    formStack
                        .padding(.horizontal, inset)
                        .padding(.top, 8)
                        .padding(.bottom, 28)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scrollIndicators(.hidden)
                .hideAppKitScrollIndicators()
            } else {
                formStack
                    .padding(.horizontal, inset)
            }
        }
        .labeledContentStyle(PluginFieldStyle())
        .toggleStyle(SettingsToggleStyle())
        .controlSize(.regular)
        .tint(PluginPalette.accent)
        .buttonStyle(PluginActionStyle())
    }

    private var formStack: some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(sections: content()) { section in
                VStack(alignment: .leading, spacing: 10) {
                    if !section.header.isEmpty {
                        VStack(alignment: .leading, spacing: 6) { ForEach(section.header) { $0 } }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }
                    PluginSettingsCard {
                        VStack(spacing: 0) {
                            ForEach(section.content) { row in
                                if row.id != section.content.first?.id {
                                    Divider().opacity(0.45).padding(.horizontal, 20)
                                }
                                row
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 14)
                            }
                        }
                    }
                    if !section.footer.isEmpty {
                        VStack(alignment: .leading, spacing: 4) { ForEach(section.footer) { $0 } }
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineSpacing(3)
                            .padding(.horizontal, 4)
                    }
                }
            }
        }
    }
}

public struct PluginSectionCard<Content: View, Header: View>: View {
    private let header: () -> Header
    private let content: () -> Content

    public init(@ViewBuilder content: @escaping () -> Content, @ViewBuilder header: @escaping () -> Header) {
        self.content = content
        self.header = header
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header()
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            PluginSettingsCard {
                VStack(spacing: 0) {
                    Group(subviews: content()) { subviews in
                        ForEach(subviews) { row in
                            if row.id != subviews.first?.id {
                                Divider().opacity(0.45).padding(.horizontal, 20)
                            }
                            row
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 14)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .labeledContentStyle(PluginFieldStyle())
        .toggleStyle(SettingsToggleStyle())
        .controlSize(.regular)
        .tint(PluginPalette.accent)
        .buttonStyle(PluginActionStyle())
    }
}

@MainActor
public final class PluginHoverCardController: ObservableObject {
    private let title: String
    private let size: CGSize
    private let contentBuilder: () -> AnyView
    private var panel: PluginFloatingPanel?
    private var deactivateObserver: NSObjectProtocol?
    private var globalMouseMonitor: Any?
    @Published public var isPresented = false
    @Published public var pinned = false
    private var isEditing = false

    public init(title: String, size: CGSize, content: @escaping () -> AnyView) {
        self.title = title
        self.size = size
        self.contentBuilder = content
    }

    public func attach(to view: NSView) {}
    public func detach() { close() }
    public func setEditing(_ editing: Bool) { isEditing = editing }
    public func setPinned(_ value: Bool) { pinned = value }

    public var isVisible: Bool { panel?.isVisible == true }

    public func toggle() {
        if let panel, panel.isVisible {
            close()
        } else {
            show()
        }
    }

    public func show() {
        if let panel, panel.isVisible {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let floatingPanel = PluginFloatingPanel.makeFloating(size: size, rootView: contentBuilder())
        floatingPanel.positionAtTopRight()
        NSApp.activate(ignoringOtherApps: true)
        floatingPanel.makeKeyAndOrderFront(nil)
        panel = floatingPanel
        isPresented = true

        deactivateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard self?.isEditing == false, self?.pinned == false else { return }
                self?.close()
            }
        }
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            guard let self, let panel = self.panel, panel.isVisible else { return }
            guard !self.isEditing, !self.pinned else { return }
            if !NSPointInRect(NSEvent.mouseLocation, panel.frame) {
                self.close()
            }
        }
    }

    public func close() {
        panel?.close()
        panel = nil
        isPresented = false
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMonitor = nil
        }
        if let observer = deactivateObserver {
            NotificationCenter.default.removeObserver(observer)
            deactivateObserver = nil
        }
    }
}

public enum PluginAppGroupStore {
    public static let suiteName = "2P7R7KYFWG.com.oneboard.mac.widgets"

    public static func containerURL() -> URL? {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: suiteName) {
            return url
        }
        let fallback = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/\(suiteName)", isDirectory: true)
        try? FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback
    }

    public static func writeJSON<T: Encodable>(_ value: T, fileName: String, reloadWidgets: Bool = true) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let url = containerURL()?.appendingPathComponent(fileName),
              let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
        if reloadWidgets {
            Task { @MainActor in
                PluginHostBridge.reloadWidgets()
            }
        }
    }

    public static func readJSON<T: Decodable>(_ type: T.Type, fileName: String) -> T? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let url = containerURL()?.appendingPathComponent(fileName),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(type, from: data)
    }
}

public typealias FeaturePanelHeader = PluginPanelHeader
public typealias FeaturePanelIconButton = PluginPanelIconButton
public typealias FeatureEmptyState = PluginEmptyState
public typealias SettingsDropdownPicker = PluginDropdownPicker
public typealias SettingsCard = PluginSettingsCard
public typealias HoverCardController = PluginHoverCardController
public typealias SettingsBadgeIcon = PluginBadgeIcon

public struct WorkspaceSidebarBrand: View {
    public init() {}

    private static var appIconImage: NSImage? {
        if let appIcon = NSApp?.applicationIconImage,
           Bundle.main.bundleURL.pathExtension == "app" {
            return appIcon
        }
        if let icnsURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let img = NSImage(contentsOf: icnsURL) {
            return img
        }
        return nil
    }

    public var body: some View {
        HStack(spacing: 8) {
            if let icon = Self.appIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                PluginBadgeIcon(symbol: "square.stack.3d.up.fill", color: PluginPalette.accent, size: 22)
            }
            Text("OneBoard")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(PluginPalette.ink)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

public struct WorkspaceNavigationItem: View {
    public let title: String
    public let icon: String
    public let iconColor: Color
    public let selected: Bool
    public let action: () -> Void

    public init(title: String, icon: String, iconColor: Color, selected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.iconColor = iconColor
        self.selected = selected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                PluginBadgeIcon(symbol: icon, color: iconColor, size: 20)
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? PluginPalette.accent : PluginPalette.ink)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                selected ? PluginPalette.accent.opacity(0.11) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
    }
}

public struct SettingsToggleStyle: ToggleStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label.accessibilityHidden(true)
            Spacer()
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }
}

public enum OneBoardColors {
    public static let success = Color.green
    public static let warning = Color.orange
    public static let error = Color.red
    public static let info = Color.blue
}

public enum OneBoardRadius {
    public static let sm: CGFloat = 4
    public static let md: CGFloat = 8
    public static let lg: CGFloat = 12
    public static let xl: CGFloat = 16
}

public enum OneBoardFontStyle {
    case captionSmall
    case caption
    case callout
    case body
    case subheadline
    case headline
    case title
    case titleLarge

    var font: Font {
        switch self {
        case .captionSmall: return .system(size: 10)
        case .caption: return .system(size: 11, weight: .medium)
        case .callout: return .system(size: 12)
        case .body: return .system(size: 13)
        case .subheadline: return .system(size: 12, weight: .medium)
        case .headline: return .system(size: 14, weight: .semibold)
        case .title: return .system(size: 16, weight: .semibold)
        case .titleLarge: return .system(size: 20, weight: .bold)
        }
    }
}

public enum SelectedTextReader {
    public static func readSelectedText() async -> String {
        await PluginHostBridge.readSelectedText() ?? ""
    }
}

public extension View {
    func oneBoardFont(_ style: OneBoardFontStyle) -> some View {
        self.font(style.font)
    }
}

public extension View {
    func featureCardStyle(cornerRadius: CGFloat = PluginMetrics.cardRadius) -> some View {
        self
            .background(PluginPalette.surface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(PluginPalette.border, lineWidth: 1)
            )
    }

    func featurePanelStyle() -> some View {
        self
            .background(PluginPalette.canvas, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(PluginPalette.border, lineWidth: 1)
            )
    }

    func hideAppKitScrollIndicators() -> some View {
        self.scrollIndicators(.hidden)
    }
}

/// 构造插件设置视图控制器，全页滚动槽位关闭自动按内容撑高以避免外层宿主压扁滚动区。
@MainActor
public func makePluginSettingsHostingController<V: View>(_ rootView: V, fullHeight: Bool = false) -> NSViewController {
    if fullHeight {
        let controller = NSHostingController(rootView: rootView.frame(maxWidth: .infinity, maxHeight: .infinity))
        controller.sizingOptions = []
        return controller
    }
    return NSHostingController(rootView: rootView)
}

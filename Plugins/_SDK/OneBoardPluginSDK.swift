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
    @objc optional func allowsBackgroundImageAnalysis() -> Bool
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
    @MainActor @objc optional func currentThemeJSON() -> String?
    @MainActor @objc optional func listThemesJSON() -> String?
    @MainActor @objc optional func selectTheme(id: String) -> Bool
    @MainActor @objc optional func importThemeAtPath(_ path: String) -> String?
    @MainActor @objc optional func exportTheme(id: String?, toPath: String) -> String?
    @MainActor @objc optional func deleteCustomTheme(id: String) -> Bool
    @MainActor @objc optional func openThemesDirectory()
    @MainActor @objc optional func reloadCustomThemes()
    @MainActor @objc optional func setLiveThemeCanvasEnabled(_ enabled: Bool)
    @MainActor @objc optional func isLiveThemeCanvasSelecting() -> Bool
    @MainActor @objc optional func resolveThemeIconImage(targetID: String, size: Double) -> NSImage?
    @MainActor @objc optional func loadThemeAssetImage(relativePath: String) -> NSImage?
    @MainActor @objc optional func registerManagedWindow(_ window: NSWindow, role: String, windowID: String, dismissHandler: (() -> Void)?)
    @MainActor @objc optional func unregisterManagedWindow(_ window: NSWindow)
    @MainActor @objc optional func updateManagedWindowRole(_ window: NSWindow, role: String)
    @MainActor @objc optional func beginWindowPresentation(_ window: NSWindow, role: String, activateApp: Bool)
    @MainActor @objc optional func endWindowPresentation(_ window: NSWindow, restoreFocus: Bool)
    @MainActor @objc optional func syncDockActivationPolicy()
    @MainActor @objc optional func beginPermissionFlow(_ originWindow: NSWindow?)
    @MainActor @objc optional func completePermissionFlow(_ restoreOrigin: Bool)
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
    /// Optional v1 provider. The host creates the opaque request ID and owns the commit decision.
    @MainActor @objc(performAutomation:requestJSON:beginCommit:completion:)
    optional func performAutomation(
        _ requestID: String, requestJSON: String,
        beginCommit: @escaping @Sendable () -> Bool,
        completion: @escaping @Sendable (String) -> Void
    )
    @MainActor @objc(cancelAutomation:) optional func cancelAutomation(_ requestID: String)
    @MainActor @objc optional func completeAIAsync(
        selection: String,
        prompt: String,
        attachmentsJSON: String?,
        bypassProxy: Bool,
        completion: @escaping @Sendable (String?, String?) -> Void
    )
}

/// 宿主单独传递主体与数据域。arguments 永远不参与身份或权限判断。
struct PluginAutomationRequest<Input: Decodable & Sendable>: Decodable, Sendable {
    let actionID: String
    let contractVersion: Int
    let subject: UUID
    let domain: UUID
    let digest: String
    let arguments: Input

    static func decode(_ json: String) throws -> Self {
        guard json.utf8.count <= 256 * 1024,
              let request = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)),
              request.contractVersion == 1, request.digest.utf8.count == 64 else {
            throw PluginAutomationError.invalidInput
        }
        return request
    }
}

enum PluginAutomationError: String, Error {
    case invalidInput = "INVALID_INPUT", denied = "DENIED", permissionRequired = "PERMISSION_REQUIRED"
    case conflict = "CONFLICT", busy = "BUSY", cancelled = "CANCELLED", unknown = "OUTCOME_UNKNOWN"

    var response: String { #"{"error":"\#(rawValue)"}"# }
}

/// 宿主先按资源预算调度，插件再限制尚未结束的任务。SQLite 排队时也保留任务槽。
@MainActor
final class PluginAutomationTasks {
    private var jobs: [String: Task<Void, Never>] = [:]

    func start(_ id: String, completion: @escaping @Sendable (String) -> Void,
               operation: @escaping @Sendable () async throws -> String) {
        guard jobs[id] == nil, jobs.count < 2 else {
            completion(PluginAutomationError.busy.response)
            return
        }
        jobs[id] = Task { @MainActor [weak self] in
            let response: String
            do {
                try Task.checkCancellation()
                response = try await operation()
            } catch let error as PluginAutomationError {
                response = error.response
            } catch is CancellationError {
                response = PluginAutomationError.cancelled.response
            } catch {
                response = PluginAutomationError.unknown.response
            }
            self?.jobs[id] = nil
            completion(response)
        }
    }

    func cancel(_ id: String) { jobs[id]?.cancel() }
    func cancelAll() { for job in jobs.values { job.cancel() } }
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
        set {
            box.lock.withLock { box.context = newValue }
            Task { @MainActor in
                PluginThemeBridge.shared.refreshFromHost()
            }
        }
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

    @MainActor
    public static func resolveThemeIconImage(targetID: String, size: CGFloat = 18) -> NSImage? {
        let rev = PluginThemeObserver.shared.revision
        let key = "icon:\(rev):\(targetID):\(Int(size.rounded()))" as NSString
        if let cached = PluginThemeBridge.shared.cachedImage(for: key) {
            return cached
        }
        guard let ctx = context,
              ctx.responds(to: NSSelectorFromString("resolveThemeIconImageWithTargetID:size:")),
              let image = ctx.resolveThemeIconImage?(targetID: targetID, size: Double(size)) else {
            return nil
        }
        PluginThemeBridge.shared.storeCachedImage(image, for: key)
        return image
    }

    @MainActor
    public static func loadThemeAssetImage(relativePath: String) -> NSImage? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let rev = PluginThemeObserver.shared.revision
        let key = "asset:\(rev):\(trimmed)" as NSString
        if let cached = PluginThemeBridge.shared.cachedImage(for: key) {
            return cached
        }
        guard let ctx = context,
              ctx.responds(to: NSSelectorFromString("loadThemeAssetImageWithRelativePath:")),
              let image = ctx.loadThemeAssetImage?(relativePath: trimmed) else {
            return nil
        }
        PluginThemeBridge.shared.storeCachedImage(image, for: key)
        return image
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

// MARK: - OneBoard 视觉样式对齐组件（零宿主符号依赖，支持宿主主题动态桥接）

public struct PluginThemeSnapshot: Sendable {
    struct Palette: Codable, Sendable {
        let accent: String
        let onAccent: String
        let canvas: String
        let surface: String
        let border: String
        let hover: String
        let textPrimary: String?
        let textSecondary: String?
    }

    public struct ElementOverride: Codable, Sendable {
        public let backgroundHex: String?
        public let backgroundEndHex: String?
        public let opacity: Double?
        public let blur: Double?
        public let cornerRadius: Double?
        public let borderColorHex: String?
        public let borderWidth: Double?
        public let textColorHex: String?
        public let fontScale: Double?
        public let shadowOpacity: Double?
        public let shadowRadius: Double?
        public let shadowColorHex: String?
        public let paddingScale: Double?
        public let topAccentHex: String?
        public let cornerBadge: String?
        public let accentHex: String?
        public let darkBackgroundHex: String?
        public let darkBackgroundEndHex: String?
        public let darkBorderColorHex: String?
        public let darkTextColorHex: String?
        public let darkAccentHex: String?
        public let isHidden: Bool?

        public var resolvedIsHidden: Bool { isHidden ?? false }

        public var isEmpty: Bool {
            backgroundHex == nil && backgroundEndHex == nil && opacity == nil && blur == nil
                && cornerRadius == nil && borderColorHex == nil && borderWidth == nil
                && textColorHex == nil && fontScale == nil && shadowOpacity == nil
                && shadowRadius == nil && shadowColorHex == nil && paddingScale == nil
                && topAccentHex == nil && cornerBadge == nil && accentHex == nil
                && darkBackgroundHex == nil && darkBackgroundEndHex == nil
                && darkBorderColorHex == nil && darkTextColorHex == nil && darkAccentHex == nil
                && !(isHidden ?? false)
        }

        public func merged(over base: ElementOverride?) -> ElementOverride {
            guard let base else { return self }
            return ElementOverride(
                backgroundHex: backgroundHex ?? base.backgroundHex,
                backgroundEndHex: backgroundEndHex ?? base.backgroundEndHex,
                opacity: opacity ?? base.opacity,
                blur: blur ?? base.blur,
                cornerRadius: cornerRadius ?? base.cornerRadius,
                borderColorHex: borderColorHex ?? base.borderColorHex,
                borderWidth: borderWidth ?? base.borderWidth,
                textColorHex: textColorHex ?? base.textColorHex,
                fontScale: fontScale ?? base.fontScale,
                shadowOpacity: shadowOpacity ?? base.shadowOpacity,
                shadowRadius: shadowRadius ?? base.shadowRadius,
                shadowColorHex: shadowColorHex ?? base.shadowColorHex,
                paddingScale: paddingScale ?? base.paddingScale,
                topAccentHex: topAccentHex ?? base.topAccentHex,
                cornerBadge: cornerBadge ?? base.cornerBadge,
                accentHex: accentHex ?? base.accentHex,
                darkBackgroundHex: darkBackgroundHex ?? base.darkBackgroundHex,
                darkBackgroundEndHex: darkBackgroundEndHex ?? base.darkBackgroundEndHex,
                darkBorderColorHex: darkBorderColorHex ?? base.darkBorderColorHex,
                darkTextColorHex: darkTextColorHex ?? base.darkTextColorHex,
                darkAccentHex: darkAccentHex ?? base.darkAccentHex,
                isHidden: (isHidden ?? false) || (base.isHidden ?? false)
            )
        }

        public func resolved(forDark isDark: Bool) -> ElementOverride {
            guard isDark else { return self }
            let hasDark = darkBackgroundHex != nil || darkBackgroundEndHex != nil
                || darkBorderColorHex != nil || darkTextColorHex != nil || darkAccentHex != nil
            guard hasDark else { return self }
            return ElementOverride(
                backgroundHex: darkBackgroundHex ?? backgroundHex,
                backgroundEndHex: darkBackgroundEndHex ?? backgroundEndHex,
                opacity: opacity,
                blur: blur,
                cornerRadius: cornerRadius,
                borderColorHex: darkBorderColorHex ?? borderColorHex,
                borderWidth: borderWidth,
                textColorHex: darkTextColorHex ?? textColorHex,
                fontScale: fontScale,
                shadowOpacity: shadowOpacity,
                shadowRadius: shadowRadius,
                shadowColorHex: shadowColorHex,
                paddingScale: paddingScale,
                topAccentHex: topAccentHex,
                cornerBadge: cornerBadge,
                accentHex: darkAccentHex ?? accentHex,
                darkBackgroundHex: darkBackgroundHex,
                darkBackgroundEndHex: darkBackgroundEndHex,
                darkBorderColorHex: darkBorderColorHex,
                darkTextColorHex: darkTextColorHex,
                darkAccentHex: darkAccentHex,
                isHidden: isHidden
            )
        }
    }

    public struct StyleClass: Codable, Sendable {
        public let id: String
        public let name: String
        public let override: ElementOverride
    }

    struct Style: Codable, Sendable {
        let density: String?
        let cornerStyle: String?
        let cardStyle: String?
        let buttonStyle: String?
        let iconShape: String?
        let iconCornerRatio: Double?
        let iconShadowOpacity: Double?
        let cardBorderWidth: Double?
        let cardBorderColorHex: String?
        let cardGradientEndHex: String?
        let cardTopAccentHex: String?
        let cardTopAccentHeight: Double?
        let cardCornerBadge: String?
        let cardInnerHighlightOpacity: Double?
        let cardDividerOpacity: Double?
        let cardSpacingScale: Double?
        let cardRowHorizontalPadding: Double?
        let cardRowVerticalPaddingScale: Double?
        let cardOpacity: Double?
        let cardBlur: Double?
        let buttonShape: String?
        let buttonSize: String?
        let buttonCornerRadius: Double?
        let buttonBorderWidth: Double?
        let buttonShadowOpacity: Double?
        let buttonFontWeightBold: Bool?
        let buttonFontSizeOffset: Double?
        let secondaryButtonBgHex: String?
        let secondaryButtonBorderHex: String?
        let dropdownBgHex: String?
        let dropdownBorderHex: String?
        let dropdownCornerRadius: Double?
        let segmentedTrackBgHex: String?
        let segmentedAccentHex: String?
        let segmentedCornerRadius: Double?
        let segmentedSelectedTextHex: String?
        let cardCornerRadius: Double?
        let cardShadowOpacity: Double?
        let cardShadowRadius: Double?
        let cardShadowHex: String?
        let cardPaddingScale: Double?
        let fontDesign: String?
        let customFontFamily: String?
        let fontScale: Double?
        let sectionHeaderScale: Double?
        let captionScale: Double?
        let headingWeightBold: Bool?
        let toggleAccentHex: String?
        let toggleScale: Double?
    }

    struct Layout: Codable, Sendable {
        let contentLayout: String?
    }

    struct Background: Codable, Sendable {
        let kind: String?
        let gradientMode: String?
        let lightGradientStartHex: String?
        let lightGradientMidHex: String?
        let lightGradientExtraHex: String?
        let lightGradientEndHex: String?
        let darkGradientStartHex: String?
        let darkGradientMidHex: String?
        let darkGradientExtraHex: String?
        let darkGradientEndHex: String?
        let gradientAngle: Double?
        let wallpaperRelativePath: String?
        let darkWallpaperRelativePath: String?
        let wallpaperContentMode: String?
        let wallpaperScale: Double?
        let wallpaperOffsetX: Double?
        let wallpaperOffsetY: Double?
        let wallpaperBrightness: Double?
        let wallpaperSaturation: Double?
        let wallpaperBlur: Double?
        let wallpaperDimOpacity: Double?
        let patternKind: String?
        let patternOpacity: Double?
        let patternSpacing: Double?
        let patternColorHex: String?
        let mascotRelativePath: String?
        let mascotPlacement: String?
        let mascotSize: Double?
        let mascotOpacity: Double?
        let mascotOffsetX: Double?
        let mascotOffsetY: Double?
    }

    struct Sidebar: Codable, Sendable {
        let brandTitle: String?
        let showBrandHeader: Bool?
        let brandIconSize: Double?
    }

    struct Payload: Codable, Sendable {
        let light: Palette
        let dark: Palette
        let style: Style?
        let layout: Layout?
        let background: Background?
        let sidebar: Sidebar?
        let elementOverrides: [String: ElementOverride]?
        let roleOverrides: [String: ElementOverride]?
        let pageOverrides: [String: [String: ElementOverride]]?
        let styleClasses: [String: StyleClass]?
        let elementClassBindings: [String: String]?
    }

    let lightAccent: NSColor
    let darkAccent: NSColor
    let lightOnAccent: NSColor
    let darkOnAccent: NSColor
    let lightCanvas: NSColor
    let darkCanvas: NSColor
    let lightSurface: NSColor
    let darkSurface: NSColor
    let lightBorder: NSColor
    let darkBorder: NSColor
    let lightHover: NSColor
    let darkHover: NSColor
    let lightTextPrimary: NSColor?
    let darkTextPrimary: NSColor?
    let lightTextSecondary: NSColor?
    let darkTextSecondary: NSColor?
    let pageInset: CGFloat
    let panelInset: CGFloat
    let panelRadius: CGFloat
    let cardRadius: CGFloat
    let controlRadius: CGFloat
    let controlHeight: CGFloat
    let sectionSpacing: CGFloat
    let rowVerticalPadding: CGFloat
    let contentLayout: String
    let cardStyle: String
    let buttonStyle: String
    let cardBorderWidth: CGFloat
    let cardOpacity: Double
    let cardBlur: Double
    let buttonShape: String
    let buttonSize: String
    let buttonCornerRadius: CGFloat?
    let buttonBorderWidth: CGFloat
    let buttonShadowOpacity: Double
    let buttonFontWeightBold: Bool
    let buttonFontSizeOffset: CGFloat
    let secondaryButtonBgColor: NSColor?
    let secondaryButtonBorderColor: NSColor?
    let dropdownBgColor: NSColor?
    let dropdownBorderColor: NSColor?
    let dropdownCornerRadius: CGFloat?
    let segmentedTrackBgColor: NSColor?
    let segmentedAccentColor: NSColor?
    let segmentedCornerRadius: CGFloat?
    let segmentedSelectedTextColor: NSColor?
    let iconShape: String
    let iconCornerRatio: CGFloat
    let iconShadowOpacity: Double
    let cardRowHorizontalPadding: CGFloat
    let cardRowVerticalPaddingScale: CGFloat
    let cardShadowOpacity: Double
    let cardShadowRadius: CGFloat
    let cardShadowColor: NSColor?
    let fontDesign: Font.Design
    let fontScale: Double
    let sectionHeaderScale: Double
    let captionScale: Double
    let headingWeightBold: Bool
    let toggleAccentColor: NSColor?
    let toggleScale: CGFloat
    let cardBorderColor: NSColor?
    let cardGradientEndColor: NSColor?
    let cardTopAccentColor: NSColor?
    let cardTopAccentHeight: CGFloat
    let cardCornerBadge: String?
    let cardInnerHighlightOpacity: Double
    let cardDividerOpacity: Double
    let cardSpacingScale: Double
    let customFontFamily: String?
    let backgroundKind: String
    let gradientMode: String
    let lightGradientHexes: [String]
    let darkGradientHexes: [String]
    let gradientAngle: Double
    let wallpaperRelativePath: String?
    let darkWallpaperRelativePath: String?
    let wallpaperContentMode: String
    let wallpaperScale: Double
    let wallpaperOffsetX: Double
    let wallpaperOffsetY: Double
    let wallpaperBrightness: Double
    let wallpaperSaturation: Double
    let wallpaperBlur: Double
    let wallpaperDimOpacity: Double
    let patternKind: String
    let patternOpacity: Double
    let patternSpacing: Double
    let patternColorHex: String?
    let mascotRelativePath: String?
    let mascotPlacement: String
    let mascotSize: Double
    let sidebarBrandTitle: String?
    let elementOverrides: [String: ElementOverride]
    let roleOverrides: [String: ElementOverride]
    let pageOverrides: [String: [String: ElementOverride]]
    let styleClasses: [String: StyleClass]
    let elementClassBindings: [String: String]

    func resolvedOverride(elementID: String? = nil, role: String? = nil, pageID: String? = nil) -> ElementOverride? {
        var merged = ElementOverride(
            backgroundHex: nil, backgroundEndHex: nil, opacity: nil, blur: nil,
            cornerRadius: nil, borderColorHex: nil, borderWidth: nil, textColorHex: nil,
            fontScale: nil, shadowOpacity: nil, shadowRadius: nil, shadowColorHex: nil,
            paddingScale: nil, topAccentHex: nil, cornerBadge: nil, accentHex: nil,
            darkBackgroundHex: nil, darkBackgroundEndHex: nil, darkBorderColorHex: nil,
            darkTextColorHex: nil, darkAccentHex: nil, isHidden: false
        )
        var hasAny = false

        if let role, !role.isEmpty {
            if role == "primaryButton" || role == "secondaryButton",
               let baseBtn = roleOverrides["button"], !baseBtn.isEmpty {
                merged = baseBtn.merged(over: merged)
                hasAny = true
            }
            if let r = roleOverrides[role], !r.isEmpty {
                merged = r.merged(over: merged)
                hasAny = true
            }
        }
        if let pageID, !pageID.isEmpty, let role, !role.isEmpty,
           let pageMap = pageOverrides[pageID] {
            if let all = pageMap["*"], !all.isEmpty {
                merged = all.merged(over: merged)
                hasAny = true
            }
            if let pr = pageMap[role], !pr.isEmpty {
                merged = pr.merged(over: merged)
                hasAny = true
            }
        }
        if let elementID, !elementID.isEmpty,
           let cid = elementClassBindings[elementID],
           let sc = styleClasses[cid],
           !sc.override.isEmpty {
            merged = sc.override.merged(over: merged)
            hasAny = true
        }
        if let elementID, !elementID.isEmpty,
           let ov = elementOverrides[elementID], !ov.isEmpty {
            merged = ov.merged(over: merged)
            hasAny = true
        }
        guard hasAny && !merged.isEmpty else { return nil }
        let isDark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return merged.resolved(forDark: isDark)
    }

    static let `default` = PluginThemeSnapshot(
        lightAccent: NSColor(red: 0.22, green: 0.36, blue: 0.88, alpha: 1),
        darkAccent: NSColor(red: 0.43, green: 0.76, blue: 0.69, alpha: 1),
        lightOnAccent: .white,
        darkOnAccent: .black,
        lightCanvas: NSColor(white: 0.96, alpha: 1),
        darkCanvas: NSColor(white: 0.14, alpha: 1),
        lightSurface: .white,
        darkSurface: NSColor(white: 0.18, alpha: 1),
        lightBorder: NSColor.black.withAlphaComponent(0.09),
        darkBorder: NSColor.white.withAlphaComponent(0.09),
        lightHover: NSColor.black.withAlphaComponent(0.055),
        darkHover: NSColor.white.withAlphaComponent(0.055),
        lightTextPrimary: nil,
        darkTextPrimary: nil,
        lightTextSecondary: nil,
        darkTextSecondary: nil,
        pageInset: 28,
        panelInset: 16,
        panelRadius: 16,
        cardRadius: 12,
        controlRadius: 8,
        controlHeight: 30,
        sectionSpacing: 20,
        rowVerticalPadding: 14,
        contentLayout: "singleColumn",
        cardStyle: "bordered",
        buttonStyle: "filled",
        cardBorderWidth: 1,
        cardOpacity: 1.0,
        cardBlur: 0.0,
        buttonShape: "rounded",
        buttonSize: "medium",
        buttonCornerRadius: nil,
        buttonBorderWidth: 1.0,
        buttonShadowOpacity: 0.0,
        buttonFontWeightBold: false,
        buttonFontSizeOffset: 0.0,
        secondaryButtonBgColor: nil,
        secondaryButtonBorderColor: nil,
        dropdownBgColor: nil,
        dropdownBorderColor: nil,
        dropdownCornerRadius: nil,
        segmentedTrackBgColor: nil,
        segmentedAccentColor: nil,
        segmentedCornerRadius: nil,
        segmentedSelectedTextColor: nil,
        iconShape: "roundedSquare",
        iconCornerRatio: 0.27,
        iconShadowOpacity: 0.0,
        cardRowHorizontalPadding: 20.0,
        cardRowVerticalPaddingScale: 1.0,
        cardShadowOpacity: 0.08,
        cardShadowRadius: 12,
        cardShadowColor: nil,
        fontDesign: .default,
        fontScale: 1.0,
        sectionHeaderScale: 1.0,
        captionScale: 1.0,
        headingWeightBold: false,
        toggleAccentColor: nil,
        toggleScale: 1.0,
        cardBorderColor: nil,
        cardGradientEndColor: nil,
        cardTopAccentColor: nil,
        cardTopAccentHeight: 3,
        cardCornerBadge: nil,
        cardInnerHighlightOpacity: 0,
        cardDividerOpacity: 0.45,
        cardSpacingScale: 1.0,
        customFontFamily: nil,
        backgroundKind: "solid",
        gradientMode: "linear",
        lightGradientHexes: [],
        darkGradientHexes: [],
        gradientAngle: 135,
        wallpaperRelativePath: nil,
        darkWallpaperRelativePath: nil,
        wallpaperContentMode: "fill",
        wallpaperScale: 1.0,
        wallpaperOffsetX: 0.0,
        wallpaperOffsetY: 0.0,
        wallpaperBrightness: 0.0,
        wallpaperSaturation: 1.0,
        wallpaperBlur: 0.0,
        wallpaperDimOpacity: 0.22,
        patternKind: "none",
        patternOpacity: 0.08,
        patternSpacing: 20.0,
        patternColorHex: nil,
        mascotRelativePath: nil,
        mascotPlacement: "bottomRight",
        mascotSize: 140,
        sidebarBrandTitle: nil,
        elementOverrides: [:],
        roleOverrides: [:],
        pageOverrides: [:],
        styleClasses: [:],
        elementClassBindings: [:]
    )

    static func parse(json: String) -> PluginThemeSnapshot? {
        guard let data = json.data(using: .utf8),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            return nil
        }
        let d = PluginThemeSnapshot.default
        let density = payload.style?.density ?? "standard"
        let corner = payload.style?.cornerStyle ?? "standard"
        let paddingScale = min(1.35, max(0.75, payload.style?.cardPaddingScale ?? 1.0))

        let pageInset: CGFloat = (density == "compact" ? 22 : (density == "comfortable" ? 32 : 28)) * CGFloat(paddingScale)
        let panelInset: CGFloat = (density == "compact" ? 12 : (density == "comfortable" ? 20 : 16)) * CGFloat(paddingScale)
        let controlHeight: CGFloat = density == "compact" ? 27 : (density == "comfortable" ? 34 : 30)
        let sectionSpacing: CGFloat = density == "compact" ? 14 : (density == "comfortable" ? 26 : 20)
        let rowVerticalPadding: CGFloat = (density == "compact" ? 10 : (density == "comfortable" ? 18 : 14)) * CGFloat(paddingScale)
        let defaultCardRadius: CGFloat = corner == "sharp" ? 8 : (corner == "rounded" ? 16 : 12)
        let panelRadius: CGFloat = corner == "sharp" ? 10 : (corner == "rounded" ? 20 : 16)
        let cardRadius: CGFloat = payload.style?.cardCornerRadius.map { CGFloat(min(28.0, max(0.0, $0))) } ?? defaultCardRadius
        let controlRadius: CGFloat = corner == "sharp" ? 5 : (corner == "rounded" ? 11 : 8)
        let bg = payload.background
        let lightGradHexes = [bg?.lightGradientStartHex, bg?.lightGradientMidHex, bg?.lightGradientExtraHex, bg?.lightGradientEndHex]
            .compactMap { raw -> String? in
                guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
                return trimmed
            }
        let darkGradHexes = [bg?.darkGradientStartHex, bg?.darkGradientMidHex, bg?.darkGradientExtraHex, bg?.darkGradientEndHex]
            .compactMap { raw -> String? in
                guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
                return trimmed
            }

        let rawBtnStyle = payload.style?.buttonStyle ?? "filled"
        let resolvedBtnShape = payload.style?.buttonShape ?? (rawBtnStyle == "pill" ? "pill" : "rounded")
        let shadowColor = payload.style?.cardShadowHex.flatMap {
            let c = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return c.isEmpty ? nil : parseHex(c, fallback: .black)
        }
        let toggleColor = payload.style?.toggleAccentHex.flatMap {
            let c = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return c.isEmpty ? nil : parseHex(c, fallback: .systemBlue)
        }
        let fontDesign: Font.Design = {
            switch payload.style?.fontDesign {
            case "rounded": return .rounded
            case "monospaced": return .monospaced
            case "serif": return .serif
            default: return .default
            }
        }()

        return PluginThemeSnapshot(
            lightAccent: parseHex(payload.light.accent, fallback: d.lightAccent),
            darkAccent: parseHex(payload.dark.accent, fallback: d.darkAccent),
            lightOnAccent: parseHex(payload.light.onAccent, fallback: d.lightOnAccent),
            darkOnAccent: parseHex(payload.dark.onAccent, fallback: d.darkOnAccent),
            lightCanvas: parseHex(payload.light.canvas, fallback: d.lightCanvas),
            darkCanvas: parseHex(payload.dark.canvas, fallback: d.darkCanvas),
            lightSurface: parseHex(payload.light.surface, fallback: d.lightSurface),
            darkSurface: parseHex(payload.dark.surface, fallback: d.darkSurface),
            lightBorder: parseHex(payload.light.border, fallback: d.lightBorder),
            darkBorder: parseHex(payload.dark.border, fallback: d.darkBorder),
            lightHover: parseHex(payload.light.hover, fallback: d.lightHover),
            darkHover: parseHex(payload.dark.hover, fallback: d.darkHover),
            lightTextPrimary: payload.light.textPrimary.flatMap { $0.isEmpty ? nil : parseHex($0, fallback: .labelColor) },
            darkTextPrimary: payload.dark.textPrimary.flatMap { $0.isEmpty ? nil : parseHex($0, fallback: .labelColor) },
            lightTextSecondary: payload.light.textSecondary.flatMap { $0.isEmpty ? nil : parseHex($0, fallback: .secondaryLabelColor) },
            darkTextSecondary: payload.dark.textSecondary.flatMap { $0.isEmpty ? nil : parseHex($0, fallback: .secondaryLabelColor) },
            pageInset: pageInset,
            panelInset: panelInset,
            panelRadius: panelRadius,
            cardRadius: cardRadius,
            controlRadius: controlRadius,
            controlHeight: controlHeight,
            sectionSpacing: sectionSpacing,
            rowVerticalPadding: rowVerticalPadding,
            contentLayout: payload.layout?.contentLayout ?? "singleColumn",
            cardStyle: payload.style?.cardStyle ?? "bordered",
            buttonStyle: rawBtnStyle,
            cardBorderWidth: CGFloat(min(2.5, max(0.0, payload.style?.cardBorderWidth ?? 1.0))),
            cardOpacity: min(1.0, max(0.2, payload.style?.cardOpacity ?? 1.0)),
            cardBlur: min(24.0, max(0.0, payload.style?.cardBlur ?? 0.0)),
            buttonShape: resolvedBtnShape,
            buttonSize: payload.style?.buttonSize ?? "medium",
            buttonCornerRadius: payload.style?.buttonCornerRadius.map { CGFloat(min(24.0, max(0.0, $0))) },
            buttonBorderWidth: CGFloat(min(2.5, max(0.0, payload.style?.buttonBorderWidth ?? 1.0))),
            buttonShadowOpacity: min(0.35, max(0.0, payload.style?.buttonShadowOpacity ?? 0.0)),
            buttonFontWeightBold: payload.style?.buttonFontWeightBold ?? false,
            buttonFontSizeOffset: CGFloat(min(4.0, max(-2.0, payload.style?.buttonFontSizeOffset ?? 0.0))),
            secondaryButtonBgColor: payload.style?.secondaryButtonBgHex.flatMap { $0.isEmpty ? nil : parseHex($0, fallback: .controlBackgroundColor) },
            secondaryButtonBorderColor: payload.style?.secondaryButtonBorderHex.flatMap { $0.isEmpty ? nil : parseHex($0, fallback: .separatorColor) },
            dropdownBgColor: payload.style?.dropdownBgHex.flatMap { $0.isEmpty ? nil : parseHex($0, fallback: .controlBackgroundColor) },
            dropdownBorderColor: payload.style?.dropdownBorderHex.flatMap { $0.isEmpty ? nil : parseHex($0, fallback: .separatorColor) },
            dropdownCornerRadius: payload.style?.dropdownCornerRadius.map { CGFloat(min(20.0, max(0.0, $0))) },
            segmentedTrackBgColor: payload.style?.segmentedTrackBgHex.flatMap { $0.isEmpty ? nil : parseHex($0, fallback: .clear) },
            segmentedAccentColor: payload.style?.segmentedAccentHex.flatMap { $0.isEmpty ? nil : parseHex($0, fallback: .systemBlue) },
            segmentedCornerRadius: payload.style?.segmentedCornerRadius.map { CGFloat(min(20.0, max(0.0, $0))) },
            segmentedSelectedTextColor: payload.style?.segmentedSelectedTextHex.flatMap { $0.isEmpty ? nil : parseHex($0, fallback: .labelColor) },
            iconShape: payload.style?.iconShape ?? "roundedSquare",
            iconCornerRatio: CGFloat(min(0.5, max(0.0, payload.style?.iconCornerRatio ?? 0.27))),
            iconShadowOpacity: min(0.4, max(0.0, payload.style?.iconShadowOpacity ?? 0.0)),
            cardRowHorizontalPadding: CGFloat(min(32.0, max(10.0, payload.style?.cardRowHorizontalPadding ?? 20.0))),
            cardRowVerticalPaddingScale: CGFloat(min(1.6, max(0.6, payload.style?.cardRowVerticalPaddingScale ?? 1.0))),
            cardShadowOpacity: min(0.45, max(0.0, payload.style?.cardShadowOpacity ?? 0.08)),
            cardShadowRadius: CGFloat(min(28.0, max(0.0, payload.style?.cardShadowRadius ?? 12.0))),
            cardShadowColor: shadowColor,
            fontDesign: fontDesign,
            fontScale: min(1.15, max(0.90, payload.style?.fontScale ?? 1.0)),
            sectionHeaderScale: min(1.30, max(0.85, payload.style?.sectionHeaderScale ?? 1.0)),
            captionScale: min(1.25, max(0.85, payload.style?.captionScale ?? 1.0)),
            headingWeightBold: payload.style?.headingWeightBold ?? false,
            toggleAccentColor: toggleColor,
            toggleScale: CGFloat(min(1.2, max(0.8, payload.style?.toggleScale ?? 1.0))),
            cardBorderColor: payload.style?.cardBorderColorHex.flatMap { $0.isEmpty ? nil : parseHex($0, fallback: .separatorColor) },
            cardGradientEndColor: payload.style?.cardGradientEndHex.flatMap { $0.isEmpty ? nil : parseHex($0, fallback: .windowBackgroundColor) },
            cardTopAccentColor: payload.style?.cardTopAccentHex.flatMap { $0.isEmpty ? nil : parseHex($0, fallback: .systemBlue) },
            cardTopAccentHeight: CGFloat(min(8.0, max(2.0, payload.style?.cardTopAccentHeight ?? 3.0))),
            cardCornerBadge: payload.style?.cardCornerBadge.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
            cardInnerHighlightOpacity: min(0.6, max(0.0, payload.style?.cardInnerHighlightOpacity ?? 0.0)),
            cardDividerOpacity: min(1.0, max(0.0, payload.style?.cardDividerOpacity ?? 0.45)),
            cardSpacingScale: min(1.5, max(0.6, payload.style?.cardSpacingScale ?? 1.0)),
            customFontFamily: payload.style?.customFontFamily.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
            backgroundKind: bg?.kind ?? "solid",
            gradientMode: bg?.gradientMode ?? "linear",
            lightGradientHexes: lightGradHexes,
            darkGradientHexes: darkGradHexes,
            gradientAngle: bg?.gradientAngle ?? 135,
            wallpaperRelativePath: bg?.wallpaperRelativePath.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
            darkWallpaperRelativePath: bg?.darkWallpaperRelativePath.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
            wallpaperContentMode: bg?.wallpaperContentMode ?? "fill",
            wallpaperScale: min(2.5, max(0.5, bg?.wallpaperScale ?? 1.0)),
            wallpaperOffsetX: min(0.5, max(-0.5, bg?.wallpaperOffsetX ?? 0.0)),
            wallpaperOffsetY: min(0.5, max(-0.5, bg?.wallpaperOffsetY ?? 0.0)),
            wallpaperBrightness: min(0.4, max(-0.4, bg?.wallpaperBrightness ?? 0.0)),
            wallpaperSaturation: min(2.0, max(0.0, bg?.wallpaperSaturation ?? 1.0)),
            wallpaperBlur: min(40.0, max(0.0, bg?.wallpaperBlur ?? 0.0)),
            wallpaperDimOpacity: min(0.85, max(0.0, bg?.wallpaperDimOpacity ?? 0.22)),
            patternKind: bg?.patternKind ?? "none",
            patternOpacity: min(0.45, max(0.0, bg?.patternOpacity ?? 0.08)),
            patternSpacing: min(48.0, max(8.0, bg?.patternSpacing ?? 20.0)),
            patternColorHex: bg?.patternColorHex.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
            mascotRelativePath: bg?.mascotRelativePath.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
            mascotPlacement: bg?.mascotPlacement ?? "bottomRight",
            mascotSize: min(280.0, max(60.0, bg?.mascotSize ?? 140.0)),
            sidebarBrandTitle: payload.sidebar?.brandTitle.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
            elementOverrides: payload.elementOverrides ?? [:],
            roleOverrides: payload.roleOverrides ?? [:],
            pageOverrides: payload.pageOverrides ?? [:],
            styleClasses: payload.styleClasses ?? [:],
            elementClassBindings: payload.elementClassBindings ?? [:]
        )
    }

    private static func parseHex(_ hex: String, fallback: NSColor) -> NSColor {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        var raw: UInt64 = 0
        guard !cleaned.isEmpty, Scanner(string: cleaned).scanHexInt64(&raw) else { return fallback }
        switch cleaned.count {
        case 6:
            return NSColor(
                srgbRed: CGFloat((raw & 0xFF0000) >> 16) / 255.0,
                green: CGFloat((raw & 0x00FF00) >> 8) / 255.0,
                blue: CGFloat(raw & 0x0000FF) / 255.0,
                alpha: 1
            )
        case 8:
            return NSColor(
                srgbRed: CGFloat((raw & 0xFF000000) >> 24) / 255.0,
                green: CGFloat((raw & 0x00FF0000) >> 16) / 255.0,
                blue: CGFloat((raw & 0x0000FF00) >> 8) / 255.0,
                alpha: CGFloat(raw & 0x000000FF) / 255.0
            )
        default:
            return fallback
        }
    }
}

private final class PluginThemeBridge: @unchecked Sendable {
    static let shared = PluginThemeBridge()
    private let lock = NSLock()
    private var snapshot = PluginThemeSnapshot.default
    private var observer: NSObjectProtocol?
    private let imageCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        return cache
    }()

    private init() {
        observer = NotificationCenter.default.addObserver(
            forName: Notification.Name("OneBoardThemeDidChange"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshFromHost()
            }
        }
    }

    func current() -> PluginThemeSnapshot {
        lock.withLock { snapshot }
    }

    func cachedImage(for key: NSString) -> NSImage? {
        imageCache.object(forKey: key)
    }

    func storeCachedImage(_ image: NSImage, for key: NSString) {
        imageCache.setObject(image, forKey: key)
    }

    @MainActor
    func refreshFromHost() {
        guard let ctx = PluginHostBridge.context,
              ctx.responds(to: NSSelectorFromString("currentThemeJSON")),
              let json = ctx.currentThemeJSON?(),
              let parsed = PluginThemeSnapshot.parse(json: json) else {
            return
        }
        lock.withLock { snapshot = parsed }
        imageCache.removeAllObjects()
        PluginThemeObserver.shared.bumpRevision()
    }
}

public func pluginThemeFont(
    size: CGFloat,
    weight: Font.Weight = .regular,
    snap: PluginThemeSnapshot? = nil
) -> Font {
    let resolved = snap ?? PluginThemeBridge.shared.current()
    if let family = resolved.customFontFamily, !family.isEmpty {
        return Font.custom(family, size: size).weight(weight)
    }
    return .system(size: size, weight: weight, design: resolved.fontDesign)
}

@MainActor
public final class PluginThemeObserver: ObservableObject {
    public static let shared = PluginThemeObserver()
    @Published public private(set) var revision: Int = 0
    private init() {}
    func bumpRevision() {
        revision &+= 1
    }
}

/// 跨插件 Bundle 边界同步宿主实时主题画布「选择模式」并上报元素矩形。
@MainActor
public final class PluginLiveCanvasState: ObservableObject {
    public static let shared = PluginLiveCanvasState()
    @Published public private(set) var isSelecting = false
    private var observer: NSObjectProtocol?

    private init() {
        if let ctx = PluginHostBridge.context,
           ctx.responds(to: NSSelectorFromString("isLiveThemeCanvasSelecting")),
           let selecting = ctx.isLiveThemeCanvasSelecting?() {
            isSelecting = selecting
        }
        observer = NotificationCenter.default.addObserver(
            forName: Notification.Name("OneBoardLiveCanvasSelectionState"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let next = (notification.userInfo?["selecting"] as? Bool) ?? false
            MainActor.assumeIsolated {
                self?.isSelecting = next
            }
        }
    }
}

private struct PluginCanvasPageIDKey: EnvironmentKey {
    static let defaultValue: String = "plugin"
}

public extension EnvironmentValues {
    var pluginCanvasPageID: String {
        get { self[PluginCanvasPageIDKey.self] }
        set { self[PluginCanvasPageIDKey.self] = newValue }
    }
}

private struct PluginCanvasTargetReporterView: NSViewRepresentable {
    let targetID: String
    let kind: String
    let label: String
    let pageID: String

    func makeNSView(context: Context) -> ReporterNSView {
        let v = ReporterNSView()
        v.clipsToBounds = true
        v.targetID = targetID
        v.kind = kind
        v.label = label
        v.pageID = pageID
        return v
    }

    func updateNSView(_ nsView: ReporterNSView, context: Context) {
        nsView.targetID = targetID
        nsView.kind = kind
        nsView.label = label
        nsView.pageID = pageID
        nsView.scheduleReport()
    }

    static func dismantleNSView(_ nsView: ReporterNSView, coordinator: ()) {
        nsView.removeObservers()
        nsView.clearReport()
    }

    final class ReporterNSView: NSView {
        var targetID = ""
        var kind = ""
        var label = ""
        var pageID = "plugin"
        private let instanceID = UUID().uuidString
        private var reportSourceKey: String { "\(targetID)#\(instanceID)" }
        private var lastReported: CGRect = .zero
        private var pendingReport = false
        private var didScheduleEmptyRetry = false
        private var observers: [NSObjectProtocol] = []

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            clipsToBounds = true
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
            clipsToBounds = true
        }

        deinit {
            removeObservers()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            installObservers()
            scheduleReport()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            if window != nil {
                installObservers()
            }
            scheduleReport()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            scheduleReport()
        }

        override func setFrameOrigin(_ newOrigin: NSPoint) {
            super.setFrameOrigin(newOrigin)
            scheduleReport()
        }

        override func layout() {
            super.layout()
            scheduleReport()
        }

        private func installObservers() {
            removeObservers()
            guard let window else { return }
            let nc = NotificationCenter.default

            postsFrameChangedNotifications = true
            let selfFrameObs = nc.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: self,
                queue: .main
            ) { [weak self] _ in
                self?.scheduleReport()
            }
            observers.append(selfFrameObs)

            var cursor = superview
            while let view = cursor {
                let ident = view.identifier?.rawValue ?? ""
                let isPluginSlot = ident.hasPrefix("OneBoardPluginSlot:")
                let isClipView = view is NSClipView
                let isScrollView = view is NSScrollView
                let isHosting = String(describing: type(of: view)).contains("Hosting")

                if isClipView {
                    view.postsBoundsChangedNotifications = true
                    let obs = nc.addObserver(
                        forName: NSView.boundsDidChangeNotification,
                        object: view,
                        queue: .main
                    ) { [weak self] _ in
                        self?.reportNow()
                    }
                    observers.append(obs)
                }
                if isClipView || isScrollView || isPluginSlot || isHosting {
                    view.postsFrameChangedNotifications = true
                    let frameObs = nc.addObserver(
                        forName: NSView.frameDidChangeNotification,
                        object: view,
                        queue: .main
                    ) { [weak self] _ in
                        self?.scheduleReport()
                    }
                    observers.append(frameObs)
                }
                if isPluginSlot {
                    break
                }
                cursor = view.superview
            }
            let resizeObs = nc.addObserver(
                forName: NSWindow.didResizeNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                self?.scheduleReport()
            }
            observers.append(resizeObs)

            let refreshObs = nc.addObserver(
                forName: Notification.Name("OneBoardLiveCanvasRequestRefresh"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.didScheduleEmptyRetry = false
                self?.lastReported = .zero
                self?.scheduleReport()
            }
            observers.append(refreshObs)
        }

        func removeObservers() {
            let nc = NotificationCenter.default
            for obs in observers {
                nc.removeObserver(obs)
            }
            observers.removeAll()
        }

        func scheduleReport() {
            guard !pendingReport else { return }
            pendingReport = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.pendingReport = false
                self.reportNow()
            }
        }

        private func scheduleEmptyRetryIfNeeded() {
            guard !didScheduleEmptyRetry else { return }
            didScheduleEmptyRetry = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                self?.reportNow()
            }
        }

        private func reportNow() {
            guard let window, let contentView = window.contentView else { return }
            let visible = bounds.intersection(visibleRect)
            guard !visible.isNull, !visible.isEmpty, visible.width > 1, visible.height > 1 else {
                if lastReported != .zero {
                    lastReported = .zero
                    clearReport()
                }
                scheduleEmptyRetryIfNeeded()
                return
            }
            let winRect = convert(visible, to: nil)
            guard winRect.width > 1, winRect.height > 1 else {
                if lastReported != .zero {
                    lastReported = .zero
                    clearReport()
                }
                scheduleEmptyRetryIfNeeded()
                return
            }
            didScheduleEmptyRetry = false
            let flippedY = contentView.bounds.height - winRect.maxY
            let rect = CGRect(x: winRect.minX, y: flippedY, width: winRect.width, height: winRect.height)
            guard abs(rect.minX - lastReported.minX) > 0.5 ||
                    abs(rect.minY - lastReported.minY) > 0.5 ||
                    abs(rect.width - lastReported.width) > 0.5 ||
                    abs(rect.height - lastReported.height) > 0.5 else { return }
            lastReported = rect
            NotificationCenter.default.post(
                name: Notification.Name("OneBoardLiveCanvasPluginTargetReport"),
                object: nil,
                userInfo: [
                    "source": reportSourceKey,
                    "targets": [[
                        "id": targetID,
                        "kind": kind,
                        "label": label,
                        "pageID": pageID,
                        "x": Double(rect.minX),
                        "y": Double(rect.minY),
                        "w": Double(rect.width),
                        "h": Double(rect.height),
                    ]],
                ]
            )
        }

        func clearReport() {
            NotificationCenter.default.post(
                name: Notification.Name("OneBoardLiveCanvasPluginTargetReport"),
                object: nil,
                userInfo: [
                    "source": reportSourceKey,
                    "targets": [[String: Any]](),
                ]
            )
        }
    }
}

public struct PluginCanvasTargetModifier: ViewModifier {
    let id: String
    let kind: String
    let label: String
    @ObservedObject private var state = PluginLiveCanvasState.shared
    @Environment(\.pluginCanvasPageID) private var pageID

    public func body(content: Content) -> some View {
        content.background {
            if state.isSelecting {
                PluginCanvasTargetReporterView(targetID: id, kind: kind, label: label, pageID: pageID)
            }
        }
    }
}

public extension View {
    func pluginCanvasTarget(id: String, kind: String, label: String) -> some View {
        modifier(PluginCanvasTargetModifier(id: id, kind: kind, label: label))
    }
}

public func pluginResolvedOverride(
    elementID: String? = nil,
    role: String? = nil,
    pageID: String? = nil
) -> PluginThemeSnapshot.ElementOverride? {
    PluginThemeBridge.shared.current().resolvedOverride(elementID: elementID, role: role, pageID: pageID)
}

public func pluginElementOverrideBackgroundHex(for elementID: String) -> String? {
    PluginThemeBridge.shared.current().resolvedOverride(elementID: elementID)?.backgroundHex
}

public func pluginElementOverrideCornerRadius(for elementID: String) -> CGFloat? {
    PluginThemeBridge.shared.current().resolvedOverride(elementID: elementID)?.cornerRadius.map { CGFloat($0) }
}

public func pluginElementOverrideBorderHex(for elementID: String) -> String? {
    PluginThemeBridge.shared.current().resolvedOverride(elementID: elementID)?.borderColorHex
}

func pluginParseHexColor(_ hex: String, fallback: NSColor) -> NSColor {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
    var raw: UInt64 = 0
    guard !cleaned.isEmpty, Scanner(string: cleaned).scanHexInt64(&raw) else { return fallback }
    switch cleaned.count {
    case 6:
        return NSColor(
            srgbRed: CGFloat((raw & 0xFF0000) >> 16) / 255.0,
            green: CGFloat((raw & 0x00FF00) >> 8) / 255.0,
            blue: CGFloat(raw & 0x0000FF) / 255.0,
            alpha: 1
        )
    case 8:
        return NSColor(
            srgbRed: CGFloat((raw & 0xFF000000) >> 24) / 255.0,
            green: CGFloat((raw & 0x00FF0000) >> 16) / 255.0,
            blue: CGFloat((raw & 0x0000FF00) >> 8) / 255.0,
            alpha: CGFloat(raw & 0x000000FF) / 255.0
        )
    default:
        return fallback
    }
}

public enum PluginPalette {
    private static func dynamic(_ light: @escaping @Sendable (PluginThemeSnapshot) -> NSColor, _ dark: @escaping @Sendable (PluginThemeSnapshot) -> NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let snap = PluginThemeBridge.shared.current()
            return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark(snap) : light(snap)
        })
    }

    fileprivate static func resolved(_ keyPath: KeyPath<PluginThemeSnapshot, NSColor>, colorScheme: ColorScheme) -> Color {
        let snap = PluginThemeBridge.shared.current()
        return Color(nsColor: snap[keyPath: keyPath])
    }

    public static var accent: Color { dynamic(\.lightAccent, \.darkAccent) }
    public static var canvas: Color { dynamic(\.lightCanvas, \.darkCanvas) }
    public static var surface: Color { dynamic(\.lightSurface, \.darkSurface) }
    public static let elevated = Color(nsColor: .windowBackgroundColor)
    public static var hover: Color { dynamic(\.lightHover, \.darkHover) }
    public static var border: Color { dynamic(\.lightBorder, \.darkBorder) }
    public static let ink = Color.primary
    public static let text = Color.primary
    public static let muted = Color.secondary
    public static let secondary = Color.secondary
    public static var onAccent: Color { dynamic(\.lightOnAccent, \.darkOnAccent) }
    public static let teal = Color(nsColor: .systemTeal)
    public static let warning = Color.orange
}

public enum PluginMetrics {
    public static var pageInset: CGFloat { PluginThemeBridge.shared.current().pageInset }
    public static var panelInset: CGFloat { PluginThemeBridge.shared.current().panelInset }
    public static var cardRadius: CGFloat { PluginThemeBridge.shared.current().cardRadius }
    public static var controlRadius: CGFloat { PluginThemeBridge.shared.current().controlRadius }
    public static var controlHeight: CGFloat { PluginThemeBridge.shared.current().controlHeight }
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
        FieldBody(configuration: configuration)
    }

    private struct FieldBody: View {
        let configuration: LabeledContentStyleConfiguration
        @ObservedObject private var themeObserver = PluginThemeObserver.shared
        @Environment(\.pluginCanvasPageID) private var pageID
        @State private var autoID = String(UUID().uuidString.prefix(6)).lowercased()

        var body: some View {
            let _ = themeObserver.revision
            let snap = PluginThemeBridge.shared.current()
            let labelID = "pluginLabel:\(pageID):\(autoID)"
            let ov = snap.resolvedOverride(elementID: labelID, role: "bodyText", pageID: pageID)
            HStack(alignment: .center, spacing: 24) {
                configuration.label
                    .font(pluginThemeFont(size: 13 * snap.fontScale * (ov?.fontScale ?? 1.0), weight: .medium, snap: snap))
                    .foregroundStyle(ov?.textColorHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .labelColor)) } ?? Color.primary)
                    .opacity(ov?.resolvedIsHidden == true ? 0.25 : (ov?.opacity ?? 1.0))
                    .pluginCanvasTarget(id: labelID, kind: "bodyText", label: PluginHostBridge.localize("设置项标签"))
                Spacer(minLength: 20)
                configuration.content.foregroundStyle(.secondary)
            }
        }
    }
}
public typealias SettingsFieldStyle = PluginFieldStyle

public struct PluginSettingsCard<Content: View>: View {
    public var elementID: String?
    public var canvasLabel: String?
    public var canvasKind: String
    private let content: () -> Content
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
    @ObservedObject private var canvasState = PluginLiveCanvasState.shared
    @State private var autoID = String(UUID().uuidString.prefix(8)).lowercased()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pluginCanvasPageID) private var pageID

    public init(
        elementID: String? = nil,
        canvasLabel: String? = nil,
        canvasKind: String = "settingsCard",
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.elementID = elementID
        self.canvasLabel = canvasLabel
        self.canvasKind = canvasKind
        self.content = content
    }

    public var body: some View {
        let _ = themeObserver.revision
        let snap = PluginThemeBridge.shared.current()
        let resolvedID = elementID ?? "pluginCard:\(pageID):\(autoID)"
        let ov = snap.resolvedOverride(elementID: resolvedID, role: canvasKind, pageID: pageID)
        let isHidden = ov?.resolvedIsHidden ?? false
        let cardStyle = snap.cardStyle
        let radius = ov?.cornerRadius.map { CGFloat($0) } ?? snap.cardRadius
        let borderWidth = CGFloat(min(3.0, max(0.0, ov?.borderWidth ?? Double(snap.cardBorderWidth))))
        let cardOpacity = min(1.0, max(0.1, ov?.opacity ?? snap.cardOpacity))
        let cardBlur = min(24.0, max(0.0, ov?.blur ?? snap.cardBlur))
        let defaultSurface = PluginPalette.resolved(colorScheme == .dark ? \.darkSurface : \.lightSurface, colorScheme: colorScheme)
        let surfaceColor = ov?.backgroundHex.flatMap { $0.isEmpty ? nil : Color(nsColor: Self.parseColor($0, fallback: .windowBackgroundColor)) } ?? defaultSurface
        let gradientEnd = ov?.backgroundEndHex.flatMap { $0.isEmpty ? nil : Color(nsColor: Self.parseColor($0, fallback: .windowBackgroundColor)) }
            ?? snap.cardGradientEndColor.map { Color(nsColor: $0) }
        let borderColor = ov?.borderColorHex.flatMap { $0.isEmpty ? nil : Color(nsColor: Self.parseColor($0, fallback: .separatorColor)) }
            ?? snap.cardBorderColor.map { Color(nsColor: $0) }
            ?? PluginPalette.resolved(colorScheme == .dark ? \.darkBorder : \.lightBorder, colorScheme: colorScheme)
        let accentColor = PluginPalette.resolved(colorScheme == .dark ? \.darkAccent : \.lightAccent, colorScheme: colorScheme)
        let topAccentColor = ov?.topAccentHex.flatMap { $0.isEmpty ? nil : Color(nsColor: Self.parseColor($0, fallback: .systemBlue)) }
            ?? snap.cardTopAccentColor.map { Color(nsColor: $0) }
        let cornerBadge = (ov?.cornerBadge ?? snap.cardCornerBadge)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let shadowOpacity = ov?.shadowOpacity ?? snap.cardShadowOpacity
        let shadowRadius = ov?.shadowRadius.map { CGFloat($0) } ?? snap.cardShadowRadius
        let shadowColor: Color = {
            if let hex = ov?.shadowColorHex, !hex.isEmpty { return Color(nsColor: Self.parseColor(hex, fallback: .black)) }
            if let ns = snap.cardShadowColor { return Color(nsColor: ns) }
            return colorScheme == .dark ? Color.black : Color(red: 0.05, green: 0.16, blue: 0.28)
        }()
        let effectiveMaterial: Material = {
            if cardBlur >= 16 { return .regularMaterial }
            if cardBlur >= 8 { return .thinMaterial }
            return .ultraThinMaterial
        }()

        let base = content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .fontDesign(snap.fontDesign)
            .foregroundStyle(ov?.textColorHex.flatMap { $0.isEmpty ? nil : Color(nsColor: Self.parseColor($0, fallback: .labelColor)) } ?? Color.primary)
            .labeledContentStyle(PluginFieldStyle())
            .toggleStyle(SettingsToggleStyle())
            .controlSize(.regular)
            .tint(accentColor)

        let styled = base
            .background {
                if cardStyle == "glass" {
                    shape.fill(cardBlur >= 14 ? .thinMaterial : .ultraThinMaterial)
                        .overlay(Self.fill(shape: shape, start: surfaceColor, end: gradientEnd, opacity: min(0.85, cardOpacity * (colorScheme == .dark ? 0.24 : 0.36))))
                } else {
                    let op = cardStyle == "flat" ? cardOpacity * (colorScheme == .dark ? 0.90 : 0.96) : cardOpacity
                    if cardBlur > 0.5 {
                        shape.fill(effectiveMaterial)
                            .overlay(Self.fill(shape: shape, start: surfaceColor, end: gradientEnd, opacity: op))
                    } else {
                        Self.fill(shape: shape, start: surfaceColor, end: gradientEnd, opacity: op)
                    }
                }
            }
            .overlay(alignment: .top) {
                if let topAccentColor {
                    topAccentColor.frame(height: snap.cardTopAccentHeight).frame(maxWidth: .infinity).allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                if snap.cardInnerHighlightOpacity > 0.01 {
                    LinearGradient(colors: [Color.white.opacity(snap.cardInnerHighlightOpacity), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 18).allowsHitTesting(false)
                }
            }
            .clipShape(shape)
            .overlay {
                if cardStyle == "flat" {
                    EmptyView()
                } else if cardStyle == "glass" {
                    shape.strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(colorScheme == .dark ? 0.26 : 0.68), Color.white.opacity(colorScheme == .dark ? 0.08 : 0.18)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: max(0.5, borderWidth)
                    )
                } else {
                    shape.strokeBorder(borderWidth > 0 ? borderColor.opacity(cardStyle == "elevated" ? 0.75 : 1.0) : .clear, lineWidth: borderWidth)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let badge = cornerBadge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 2.5)
                        .background(topAccentColor ?? accentColor, in: Capsule())
                        .padding(.top, 7).padding(.trailing, 8)
                        .allowsHitTesting(false)
                }
            }
            .shadow(
                color: cardStyle == "elevated" || cardStyle == "glass" || shadowOpacity > 0.005
                    ? shadowColor.opacity(colorScheme == .dark ? min(0.55, shadowOpacity * 2.0) : shadowOpacity)
                    : .clear,
                radius: cardStyle == "elevated" ? shadowRadius : max(0, shadowRadius * 0.65),
                y: cardStyle == "elevated" ? max(1, shadowRadius * 0.35) : 2
            )
            .pluginCanvasTarget(id: resolvedID, kind: canvasKind, label: canvasLabel ?? PluginHostBridge.localize("设置卡片"))

        if isHidden {
            if canvasState.isSelecting {
                styled.opacity(0.28)
            } else {
                styled.hidden().frame(height: 0).clipped()
            }
        } else {
            styled
        }
    }

    @ViewBuilder
    private static func fill(shape: RoundedRectangle, start: Color, end: Color?, opacity: Double) -> some View {
        if let end {
            shape.fill(LinearGradient(colors: [start.opacity(opacity), end.opacity(opacity)], startPoint: .topLeading, endPoint: .bottomTrailing))
        } else {
            shape.fill(start.opacity(opacity))
        }
    }

    private static func parseColor(_ hex: String, fallback: NSColor) -> NSColor {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        var raw: UInt64 = 0
        guard !cleaned.isEmpty, Scanner(string: cleaned).scanHexInt64(&raw) else { return fallback }
        switch cleaned.count {
        case 6:
            return NSColor(srgbRed: CGFloat((raw & 0xFF0000) >> 16) / 255.0, green: CGFloat((raw & 0x00FF00) >> 8) / 255.0, blue: CGFloat(raw & 0x0000FF) / 255.0, alpha: 1)
        case 8:
            return NSColor(srgbRed: CGFloat((raw & 0xFF000000) >> 24) / 255.0, green: CGFloat((raw & 0x00FF0000) >> 16) / 255.0, blue: CGFloat((raw & 0x0000FF00) >> 8) / 255.0, alpha: CGFloat(raw & 0x000000FF) / 255.0)
        default:
            return fallback
        }
    }
}

public struct PluginBadgeIcon: View {
    public let symbol: String
    public let color: Color
    public let size: CGFloat
    public var targetID: String? = nil
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
    @Environment(\.pluginCanvasPageID) private var pageID

    public init(symbol: String, color: Color, size: CGFloat = 28, targetID: String? = nil) {
        self.symbol = symbol
        self.color = color
        self.size = size
        self.targetID = targetID
    }

    public var body: some View {
        let _ = themeObserver.revision
        let snap = PluginThemeBridge.shared.current()
        let elementID = "pluginIcon:\(targetID ?? symbol)"
        let ov = snap.resolvedOverride(elementID: elementID, role: "icon", pageID: pageID)
        let resolvedColor = (ov?.accentHex ?? ov?.backgroundHex).flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .systemBlue)) } ?? color
        let corner = ov?.cornerRadius.map { CGFloat($0) } ?? (snap.iconShape == "circle" ? size * 0.5 : size * snap.iconCornerRatio)
        let shadowOpacity = ov?.shadowOpacity ?? snap.iconShadowOpacity
        let shadowRadius = CGFloat(ov?.shadowRadius ?? (shadowOpacity > 0.005 ? 4 : 0))
        let customImage = targetID.flatMap { PluginHostBridge.resolveThemeIconImage(targetID: $0, size: max(size * 2, 32)) }
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack {
            if let customImage {
                Image(nsImage: customImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(shape)
            } else {
                if snap.iconShape != "plainGlyph" {
                    shape.fill(resolvedColor)
                }
                Image(systemName: symbol)
                    .font(.system(size: size * (snap.iconShape == "plainGlyph" ? 0.64 : 0.5), weight: .semibold))
                    .foregroundStyle(snap.iconShape == "plainGlyph" ? resolvedColor : .white)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: Color.black.opacity(shadowOpacity), radius: shadowOpacity > 0.005 ? shadowRadius : 0, y: shadowOpacity > 0.005 ? 1.5 : 0)
        .opacity(ov?.resolvedIsHidden == true ? 0.25 : (ov?.opacity ?? 1.0))
        .accessibilityHidden(true)
        .pluginCanvasTarget(id: elementID, kind: "icon", label: PluginHostBridge.localize("图标"))
    }
}

public struct PluginActionStyle: ButtonStyle {
    public let prominent: Bool
    public let elementID: String?
    @Environment(\.isEnabled) private var enabled

    public init(prominent: Bool = false, elementID: String? = nil) {
        self.prominent = prominent
        self.elementID = elementID
    }

    public func makeBody(configuration: Configuration) -> some View {
        ActionBody(configuration: configuration, prominent: prominent, elementID: elementID, enabled: enabled)
    }

    private struct ActionBody: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        let elementID: String?
        let enabled: Bool
        @State private var hovered = false
        @State private var autoID = String(UUID().uuidString.prefix(6)).lowercased()
        @ObservedObject private var themeObserver = PluginThemeObserver.shared
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.pluginCanvasPageID) private var pageID

        var body: some View {
            let _ = themeObserver.revision
            let snap = PluginThemeBridge.shared.current()
            let role = prominent ? "primaryButton" : "secondaryButton"
            let resolvedID = elementID ?? (prominent ? "pluginBtn:primary:\(autoID)" : "pluginBtn:secondary:\(autoID)")
            let ov = snap.resolvedOverride(elementID: resolvedID, role: role, pageID: pageID)
            let buttonStyle = snap.buttonStyle
            let radius: CGFloat = {
                if let r = ov?.cornerRadius { return CGFloat(r) }
                if buttonStyle == "pill" { return 999 }
                if let br = snap.buttonCornerRadius { return br }
                switch snap.buttonShape {
                case "sharp": return 4
                case "soft": return 12
                case "pill": return 999
                default: return 8
                }
            }()
            let baseSize: CGFloat = snap.buttonSize == "small" ? 11 : (snap.buttonSize == "large" ? 13 : 12)
            let btnFontSize: CGFloat = (baseSize + snap.buttonFontSizeOffset) * CGFloat(ov?.fontScale ?? 1.0)
            let btnMinHeight: CGFloat = snap.buttonSize == "small" ? 26 : (snap.buttonSize == "large" ? 34 : 30)
            let btnHPad: CGFloat = (snap.buttonSize == "small" ? 10 : (snap.buttonSize == "large" ? 15 : 12)) * CGFloat(ov?.paddingScale ?? 1.0)
            let baseAccent = PluginPalette.resolved(colorScheme == .dark ? \.darkAccent : \.lightAccent, colorScheme: colorScheme)
            let accentColor = ov?.accentHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .systemBlue)) } ?? baseAccent
            let onAccentColor = PluginPalette.resolved(colorScheme == .dark ? \.darkOnAccent : \.lightOnAccent, colorScheme: colorScheme)
            let hoverColor = PluginPalette.resolved(colorScheme == .dark ? \.darkHover : \.lightHover, colorScheme: colorScheme)

            let fg: Color = {
                if let textHex = ov?.textColorHex, !textHex.isEmpty {
                    return Color(nsColor: pluginParseHexColor(textHex, fallback: .labelColor))
                }
                guard prominent else { return PluginPalette.ink }
                if buttonStyle == "soft" || buttonStyle == "outlined" { return accentColor }
                return onAccentColor
            }()
            let bg: Color = {
                if let bgHex = ov?.backgroundHex, !bgHex.isEmpty {
                    return Color(nsColor: pluginParseHexColor(bgHex, fallback: .controlBackgroundColor))
                }
                guard prominent else {
                    if let secBg = snap.secondaryButtonBgColor { return Color(nsColor: secBg) }
                    return hoverColor
                }
                switch buttonStyle {
                case "soft": return accentColor.opacity(hovered ? 0.20 : 0.14)
                case "outlined": return hovered ? accentColor.opacity(0.08) : .clear
                default: return accentColor
                }
            }()
            let borderWidth = CGFloat(ov?.borderWidth ?? Double(prominent && buttonStyle == "outlined" ? max(1.2, snap.buttonBorderWidth) : snap.buttonBorderWidth))
            let borderColor: Color = {
                if let bHex = ov?.borderColorHex, !bHex.isEmpty {
                    return Color(nsColor: pluginParseHexColor(bHex, fallback: .separatorColor))
                }
                if prominent && buttonStyle == "outlined" {
                    return accentColor.opacity(hovered ? 0.85 : 0.65)
                }
                if !prominent, let secBorder = snap.secondaryButtonBorderColor {
                    return Color(nsColor: secBorder)
                }
                return hovered && enabled ? accentColor.opacity(0.45) : .clear
            }()
            let shadowOpacity = ov?.shadowOpacity ?? snap.buttonShadowOpacity
            let shadowRadius = CGFloat(ov?.shadowRadius ?? (shadowOpacity > 0.005 ? 6 : 0))

            configuration.label
                .font(pluginThemeFont(size: btnFontSize, weight: snap.buttonFontWeightBold ? .bold : .medium, snap: snap))
                .padding(.horizontal, btnHPad)
                .frame(minHeight: btnMinHeight)
                .foregroundStyle(fg)
                .background(
                    bg,
                    in: RoundedRectangle(cornerRadius: radius, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(borderWidth > 0 ? borderColor : .clear, lineWidth: borderWidth)
                )
                .shadow(
                    color: (prominent ? accentColor : Color.black).opacity(shadowOpacity),
                    radius: shadowOpacity > 0.005 ? shadowRadius : 0,
                    y: shadowOpacity > 0.005 ? 2 : 0
                )
                .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .scaleEffect(enabled && configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .opacity(ov?.resolvedIsHidden == true ? 0.25 : (enabled ? (configuration.isPressed ? 0.78 : (ov?.opacity ?? 1.0)) : 0.4))
                .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.78), value: configuration.isPressed)
                .animation(reduceMotion ? nil : PluginMotion.feedback, value: hovered)
                .onHover { hovered = $0 }
                .pluginCanvasTarget(
                    id: resolvedID,
                    kind: role,
                    label: prominent ? PluginHostBridge.localize("主要按钮") : PluginHostBridge.localize("次要按钮")
                )
        }
    }
}

public struct PluginEmptyState: View {
    public let title: String
    public let subtitle: String
    public let icon: String
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
    @Environment(\.pluginCanvasPageID) private var pageID

    public init(title: String, subtitle: String, icon: String) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
    }

    public var body: some View {
        let _ = themeObserver.revision
        let snap = PluginThemeBridge.shared.current()
        let iconID = "pluginEmpty:icon:\(pageID)"
        let titleID = "pluginEmpty:title:\(pageID)"
        let subID = "pluginEmpty:subtitle:\(pageID)"
        let iconOv = snap.resolvedOverride(elementID: iconID, role: "icon", pageID: pageID)
        let titleOv = snap.resolvedOverride(elementID: titleID, role: "cardTitle", pageID: pageID)
        let subOv = snap.resolvedOverride(elementID: subID, role: "cardSubtitle", pageID: pageID)
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 24 * CGFloat(iconOv?.fontScale ?? 1.0), weight: .medium))
                .foregroundStyle((iconOv?.accentHex ?? iconOv?.textColorHex).flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .secondaryLabelColor)) } ?? .secondary)
                .pluginCanvasTarget(id: iconID, kind: "icon", label: PluginHostBridge.localize("图标"))
            Text(title)
                .font(pluginThemeFont(size: 13.5 * snap.fontScale * (titleOv?.fontScale ?? 1.0), weight: .semibold, snap: snap))
                .foregroundStyle(titleOv?.textColorHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .labelColor)) } ?? .primary)
                .pluginCanvasTarget(id: titleID, kind: "cardTitle", label: PluginHostBridge.localize("卡片标题"))
            Text(subtitle)
                .font(pluginThemeFont(size: 11.5 * snap.fontScale * (subOv?.fontScale ?? 1.0), snap: snap))
                .foregroundStyle(subOv?.textColorHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .secondaryLabelColor)) } ?? .secondary)
                .multilineTextAlignment(.center)
                .pluginCanvasTarget(id: subID, kind: "cardSubtitle", label: PluginHostBridge.localize("说明文字"))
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
    public var targetID: String? = nil
    private let actions: () -> Actions
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
    @Environment(\.pluginCanvasPageID) private var pageID

    public init(title: String, subtitle: String, icon: String, targetID: String? = nil, @ViewBuilder actions: @escaping () -> Actions) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.targetID = targetID
        self.actions = actions
    }

    public var body: some View {
        let _ = themeObserver.revision
        let snap = PluginThemeBridge.shared.current()
        let barID = "pluginPanelHeader:\(pageID)"
        let titleID = "pluginPanelHeader:title:\(pageID)"
        let subID = "pluginPanelHeader:subtitle:\(pageID)"
        let barOv = snap.resolvedOverride(elementID: barID, role: "pageHeaderBar", pageID: pageID)
        let titleOv = snap.resolvedOverride(elementID: titleID, role: "cardTitle", pageID: pageID)
        let subOv = snap.resolvedOverride(elementID: subID, role: "cardSubtitle", pageID: pageID)
        HStack(spacing: 10) {
            PluginBadgeIcon(symbol: icon, color: PluginPalette.accent, size: 28, targetID: targetID)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(pluginThemeFont(size: 13.5 * snap.fontScale * (titleOv?.fontScale ?? 1.0), weight: .semibold, snap: snap))
                    .foregroundStyle(titleOv?.textColorHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .labelColor)) } ?? PluginPalette.text)
                    .pluginCanvasTarget(id: titleID, kind: "cardTitle", label: PluginHostBridge.localize("卡片标题"))
                Text(subtitle)
                    .font(.system(size: 11 * snap.fontScale * (subOv?.fontScale ?? 1.0)))
                    .foregroundStyle(subOv?.textColorHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .secondaryLabelColor)) } ?? .secondary)
                    .lineLimit(1)
                    .pluginCanvasTarget(id: subID, kind: "cardSubtitle", label: PluginHostBridge.localize("说明文字"))
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                actions()
            }
        }
        .padding(.horizontal, 14 * CGFloat(barOv?.paddingScale ?? 1.0))
        .padding(.vertical, 11 * CGFloat(barOv?.paddingScale ?? 1.0))
        .background(barOv?.backgroundHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .clear)) } ?? Color.clear)
        .pluginCanvasTarget(id: barID, kind: "pageHeaderBar", label: PluginHostBridge.localize("页眉栏"))
    }
}

public struct PluginPanelIconButton: View {
    public let icon: String
    public let title: String
    public let selected: Bool
    public let action: () -> Void
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
    @Environment(\.pluginCanvasPageID) private var pageID

    public init(icon: String, title: String, selected: Bool = false, action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.selected = selected
        self.action = action
    }

    public var body: some View {
        let _ = themeObserver.revision
        let snap = PluginThemeBridge.shared.current()
        let elementID = "pluginIconBtn:\(pageID):\(icon)"
        let ov = snap.resolvedOverride(elementID: elementID, role: "iconButton", pageID: pageID)
        let corner = CGFloat(ov?.cornerRadius ?? 6)
        let accent = ov?.accentHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .systemBlue)) } ?? PluginPalette.accent
        let bg = ov?.backgroundHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .clear)) }
            ?? (selected ? accent.opacity(0.14) : PluginPalette.hover)
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5 * CGFloat(ov?.fontScale ?? 1.0), weight: .medium))
                .foregroundStyle(ov?.textColorHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .secondaryLabelColor)) } ?? (selected ? accent : .secondary))
                .frame(width: 26, height: 26)
                .background(bg, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
        }
        .buttonStyle(.plain)
        .opacity(ov?.resolvedIsHidden == true ? 0.25 : (ov?.opacity ?? 1.0))
        .pluginCanvasTarget(id: elementID, kind: "iconButton", label: PluginHostBridge.localize("图标按钮"))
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
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
    @Environment(\.pluginCanvasPageID) private var pageID
    @State private var autoID = String(UUID().uuidString.prefix(6)).lowercased()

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
        let _ = themeObserver.revision
        let snap = PluginThemeBridge.shared.current()
        let elementID = "pluginSegmented:\(pageID):\(title ?? autoID)"
        let ov = snap.resolvedOverride(elementID: elementID, role: "segmented", pageID: pageID)
        let radius = CGFloat(ov?.cornerRadius ?? Double(snap.segmentedCornerRadius ?? PluginMetrics.controlRadius))
        let trackBg = ov?.backgroundHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .clear)) }
            ?? snap.segmentedTrackBgColor.map { Color(nsColor: $0) }
            ?? PluginPalette.hover.opacity(0.65)
        let border = ov?.borderColorHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .separatorColor)) } ?? PluginPalette.border
        let bw = CGFloat(ov?.borderWidth ?? 1.0)
        return HStack(spacing: 3) {
            ForEach(options) { option in
                Button {
                    selection = option.value
                } label: {
                    Text(option.label)
                        .font(pluginThemeFont(size: (compact ? 11.5 : 12) * CGFloat(ov?.fontScale ?? 1.0), weight: selection == option.value ? .semibold : .medium, snap: snap))
                        .lineLimit(1)
                }
                .buttonStyle(FeatureSelectionStyle(selected: selection == option.value, horizontalPadding: (compact ? 8 : 11) * CGFloat(ov?.paddingScale ?? 1.0)))
            }
        }
        .padding(3)
        .background(
            trackBg,
            in: RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                .strokeBorder(bw > 0 ? border : .clear, lineWidth: bw)
        )
        .opacity(ov?.resolvedIsHidden == true ? 0.25 : (ov?.opacity ?? 1.0))
        .fixedSize(horizontal: true, vertical: true)
        .pluginCanvasTarget(id: elementID, kind: "segmented", label: PluginHostBridge.localize("分段选择器"))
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
    @State private var autoID = String(UUID().uuidString.prefix(6)).lowercased()
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pluginCanvasPageID) private var pageID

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
        let _ = themeObserver.revision
        let snap = PluginThemeBridge.shared.current()
        let elementID = "pluginDropdown:\(pageID):\(title ?? autoID)"
        let ov = snap.resolvedOverride(elementID: elementID, role: "dropdown", pageID: pageID)
        let radius = CGFloat(ov?.cornerRadius ?? Double(snap.dropdownCornerRadius ?? PluginMetrics.controlRadius))
        let bg = ov?.backgroundHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .controlBackgroundColor)) }
            ?? snap.dropdownBgColor.map { Color(nsColor: $0) }
            ?? PluginPalette.surface
        let border = ov?.borderColorHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .separatorColor)) }
            ?? snap.dropdownBorderColor.map { Color(nsColor: $0) }
            ?? PluginPalette.border
        let bw = CGFloat(ov?.borderWidth ?? 1.0)
        let accent = ov?.accentHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .systemBlue)) } ?? PluginPalette.accent
        return Button(action: showMenu) {
            HStack(spacing: 6) {
                Text(selectedLabel)
                    .font(pluginThemeFont(size: (compact ? 11.5 : 12) * CGFloat(ov?.fontScale ?? 1.0), weight: .medium, snap: snap))
                    .foregroundStyle(ov?.textColorHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .labelColor)) } ?? (enabled ? PluginPalette.ink : PluginPalette.muted))
                    .lineLimit(1)
                if width != nil {
                    Spacer(minLength: 4)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, (compact ? 9 : 10) * CGFloat(ov?.paddingScale ?? 1.0))
            .frame(minWidth: width, minHeight: compact ? 26 : PluginMetrics.controlHeight, alignment: .leading)
            .fixedSize(horizontal: true, vertical: true)
            .background(
                hovered && enabled ? PluginPalette.hover : bg,
                in: RoundedRectangle(cornerRadius: radius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(bw > 0 ? (hovered && enabled ? accent.opacity(0.45) : border) : .clear, lineWidth: bw)
            )
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .pluginCanvasTarget(id: elementID, kind: "dropdown", label: PluginHostBridge.localize("下拉选择框"))
        .background(PluginDropdownMenuAnchor { view in
            if anchorView !== view {
                DispatchQueue.main.async { anchorView = view }
            }
        })
        .opacity(ov?.resolvedIsHidden == true ? 0.25 : (enabled ? (ov?.opacity ?? 1.0) : 0.45))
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
    @ObservedObject private var themeObserver = PluginThemeObserver.shared

    public init(selected: Bool, horizontalPadding: CGFloat = 10) {
        self.selected = selected
        self.horizontalPadding = horizontalPadding
    }

    public func makeBody(configuration: Configuration) -> some View {
        let _ = themeObserver.revision
        let snap = PluginThemeBridge.shared.current()
        configuration.label
            .font(pluginThemeFont(size: 12 * snap.fontScale, weight: selected ? .semibold : .medium, snap: snap))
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
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
    @Environment(\.colorScheme) private var colorScheme
    public init() {}
    public var body: some View {
        let _ = themeObserver.revision
        let snap = PluginThemeBridge.shared.current()
        let resolvedCanvas = Color(nsColor: colorScheme == .dark ? snap.darkCanvas : snap.lightCanvas)
        ZStack {
            backgroundLayer(snap: snap, resolvedCanvas: resolvedCanvas)
            if snap.patternKind != "none" && snap.patternOpacity > 0.005 {
                patternOverlay(snap: snap)
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func backgroundLayer(snap: PluginThemeSnapshot, resolvedCanvas: Color) -> some View {
        switch snap.backgroundKind {
        case "gradient":
            let hexes = colorScheme == .dark ? snap.darkGradientHexes : snap.lightGradientHexes
            let colors = hexes.map { Color(nsColor: pluginParseHexColor($0, fallback: .windowBackgroundColor)) }
            let resolvedColors = colors.isEmpty ? [resolvedCanvas] : colors
            if snap.gradientMode == "radial" {
                RadialGradient(colors: resolvedColors, center: .center, startRadius: 20, endRadius: 680)
            } else {
                let rad = snap.gradientAngle * .pi / 180.0
                let dx = cos(rad) * 0.5
                let dy = sin(rad) * 0.5
                LinearGradient(
                    colors: resolvedColors,
                    startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
                    endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy)
                )
            }
        case "translucent":
            resolvedCanvas.opacity(0.72)
                .background(.ultraThinMaterial)
        case "wallpaper":
            let chosenPath = colorScheme == .dark ? (snap.darkWallpaperRelativePath ?? snap.wallpaperRelativePath) : snap.wallpaperRelativePath
            if let path = chosenPath, let nsImage = PluginHostBridge.loadThemeAssetImage(relativePath: path) {
                GeometryReader { geo in
                    ZStack {
                        wallpaperImage(nsImage: nsImage, mode: snap.wallpaperContentMode, size: geo.size)
                            .scaleEffect(CGFloat(snap.wallpaperScale))
                            .offset(
                                x: CGFloat(snap.wallpaperOffsetX) * geo.size.width,
                                y: CGFloat(snap.wallpaperOffsetY) * geo.size.height
                            )
                            .brightness(snap.wallpaperBrightness)
                            .saturation(snap.wallpaperSaturation)
                            .blur(radius: snap.wallpaperBlur)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                        resolvedCanvas.opacity(snap.wallpaperDimOpacity)
                    }
                }
            } else {
                resolvedCanvas
            }
        default:
            resolvedCanvas
        }
    }

    @ViewBuilder
    private func wallpaperImage(nsImage: NSImage, mode: String, size: CGSize) -> some View {
        switch mode {
        case "fit":
            Image(nsImage: nsImage).resizable().scaledToFit().frame(width: size.width, height: size.height)
        case "tile":
            Image(nsImage: nsImage).resizable(resizingMode: .tile).frame(width: size.width, height: size.height)
        default:
            Image(nsImage: nsImage).resizable().scaledToFill().frame(width: size.width, height: size.height)
        }
    }

    @ViewBuilder
    private func patternOverlay(snap: PluginThemeSnapshot) -> some View {
        let tint: Color = snap.patternColorHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: pluginParseHexColor($0, fallback: .labelColor))
        } ?? (colorScheme == .dark ? .white : .black)
        let spacing = max(8.0, snap.patternSpacing)
        let opacity = snap.patternOpacity
        Canvas { context, size in
            switch snap.patternKind {
            case "dots":
                let dotSize: CGFloat = 1.6
                var y: CGFloat = spacing * 0.5
                while y < size.height {
                    var x: CGFloat = spacing * 0.5
                    while x < size.width {
                        context.fill(Path(ellipseIn: CGRect(x: x - dotSize * 0.5, y: y - dotSize * 0.5, width: dotSize, height: dotSize)), with: .color(tint.opacity(opacity)))
                        x += spacing
                    }
                    y += spacing
                }
            case "grid":
                var path = Path()
                var x: CGFloat = 0
                while x < size.width { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)); x += spacing }
                var y: CGFloat = 0
                while y < size.height { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)); y += spacing }
                context.stroke(path, with: .color(tint.opacity(opacity)), lineWidth: 0.6)
            case "noise":
                let step = max(6.0, spacing * 0.45)
                var seed: UInt64 = 0x5DEECE66D
                var y: CGFloat = 0
                while y < size.height {
                    var x: CGFloat = 0
                    while x < size.width {
                        seed = seed &* 6364136223846793005 &+ 1442695040888963407
                        let alphaFactor = Double((seed >> 40) & 0xFF) / 255.0
                        if alphaFactor > 0.42 {
                            context.fill(Path(CGRect(x: x, y: y, width: 1.5, height: 1.5)), with: .color(tint.opacity(opacity * alphaFactor)))
                        }
                        x += step
                    }
                    y += step
                }
            default:
                break
            }
        }
    }
}

public struct PluginSettingsForm<Content: View>: View {
    public var inset: CGFloat?
    public var scrollable: Bool
    public var formID: String?
    private let content: () -> Content
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
    @State private var autoFormID = String(UUID().uuidString.prefix(6)).lowercased()

    public init(
        inset: CGFloat? = nil,
        scrollable: Bool = true,
        formID: String? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.inset = inset
        self.scrollable = scrollable
        self.formID = formID
        self.content = content
    }

    public var body: some View {
        let _ = themeObserver.revision
        let snap = PluginThemeBridge.shared.current()
        let resolvedInset = inset ?? snap.pageInset
        Group {
            if scrollable {
                let hasBottomMascot = snap.mascotRelativePath != nil
                    && (snap.mascotPlacement == "bottomRight" || snap.mascotPlacement == "bottomLeft")
                let bottomPad: CGFloat = hasBottomMascot ? max(28, CGFloat(snap.mascotSize) * 0.65) : 28
                ScrollView {
                    formStack(snap: snap)
                        .padding(.horizontal, resolvedInset)
                        .padding(.top, 8)
                        .padding(.bottom, bottomPad)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scrollIndicators(.hidden)
                .hideAppKitScrollIndicators()
            } else {
                formStack(snap: snap)
                    .padding(.horizontal, resolvedInset)
            }
        }
        .labeledContentStyle(PluginFieldStyle())
        .toggleStyle(SettingsToggleStyle())
        .controlSize(.regular)
        .tint(PluginPalette.accent)
        .buttonStyle(PluginActionStyle())
        .environment(\.pluginCanvasPageID, formID ?? autoFormID)
    }

    @ViewBuilder
    private func formStack(snap: PluginThemeSnapshot) -> some View {
        let baseID = formID ?? autoFormID
        Group(sections: content()) { sections in
            let indexed = Array(sections.enumerated())
            if snap.contentLayout == "twoColumn" {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 18, alignment: .top),
                        GridItem(.flexible(), spacing: 18, alignment: .top),
                    ],
                    alignment: .leading,
                    spacing: snap.sectionSpacing * CGFloat(snap.cardSpacingScale)
                ) {
                    ForEach(indexed, id: \.element.id) { idx, section in
                        sectionBlock(section, formBaseID: baseID, index: idx, snap: snap)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: snap.sectionSpacing * CGFloat(snap.cardSpacingScale)) {
                    ForEach(indexed, id: \.element.id) { idx, section in
                        sectionBlock(section, formBaseID: baseID, index: idx, snap: snap)
                    }
                }
            }
        }
    }

    private func sectionBlock(_ section: SectionConfiguration, formBaseID: String, index: Int, snap: PluginThemeSnapshot) -> some View {
        let cardID = "pluginCard:\(formBaseID):\(index)"
        let headerID = "sectionHeader:\(formBaseID):\(index)"
        let footerID = "sectionFooter:\(formBaseID):\(index)"
        let headerOv = snap.resolvedOverride(elementID: headerID, role: "sectionHeader", pageID: formBaseID)
        let cardOv = snap.resolvedOverride(elementID: cardID, role: "settingsCard", pageID: formBaseID)
        let footerOv = snap.resolvedOverride(elementID: footerID, role: "sectionFooter", pageID: formBaseID)
        let rowPadX = snap.cardRowHorizontalPadding * CGFloat(cardOv?.paddingScale ?? 1.0)
        let rowPadY = snap.rowVerticalPadding * CGFloat(snap.cardRowVerticalPaddingScale) * CGFloat(cardOv?.paddingScale ?? 1.0)
        let indexedRows = Array(section.content.enumerated())
        return VStack(alignment: .leading, spacing: 10) {
            if !section.header.isEmpty {
                VStack(alignment: .leading, spacing: 6) { ForEach(section.header) { $0 } }
                    .font(.system(size: 12 * snap.fontScale * snap.sectionHeaderScale * (headerOv?.fontScale ?? 1.0), weight: snap.headingWeightBold ? .bold : .semibold))
                    .foregroundStyle(headerOv?.textColorHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .secondaryLabelColor)) } ?? .secondary)
                    .padding(.horizontal, 4)
                    .opacity(headerOv?.resolvedIsHidden == true ? 0.25 : (headerOv?.opacity ?? 1.0))
                    .pluginCanvasTarget(id: headerID, kind: "sectionHeader", label: PluginHostBridge.localize("分组标题"))
            }
            PluginSettingsCard(
                elementID: cardID,
                canvasLabel: PluginHostBridge.format("设置卡片 #%@", String(index + 1))
            ) {
                VStack(spacing: 0) {
                    ForEach(indexedRows, id: \.element.id) { rowIndex, row in
                        let rowID = "cardRow:\(formBaseID):\(index):\(rowIndex)"
                        let rowOv = snap.resolvedOverride(elementID: rowID, role: "cardRow", pageID: formBaseID)
                        let rowCorner = CGFloat(rowOv?.cornerRadius ?? 0)
                        if rowIndex > 0 {
                            let divID = "divider:\(formBaseID):\(index):\(rowIndex)"
                            let divOv = snap.resolvedOverride(elementID: divID, role: "divider", pageID: formBaseID)
                            Divider()
                                .opacity(divOv?.resolvedIsHidden == true ? 0.0 : (divOv?.opacity ?? snap.cardDividerOpacity))
                                .padding(.horizontal, rowPadX)
                                .overlay {
                                    Color.clear.frame(height: 8)
                                        .pluginCanvasTarget(id: divID, kind: "divider", label: PluginHostBridge.localize("卡片分割线"))
                                }
                        }
                        row
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, rowPadX * CGFloat(rowOv?.paddingScale ?? 1.0))
                            .padding(.vertical, rowPadY * CGFloat(rowOv?.paddingScale ?? 1.0))
                            .background {
                                if let bgHex = rowOv?.backgroundHex, !bgHex.isEmpty {
                                    RoundedRectangle(cornerRadius: rowCorner, style: .continuous)
                                        .fill(Color(nsColor: pluginParseHexColor(bgHex, fallback: .clear)))
                                }
                            }
                            .foregroundStyle(rowOv?.textColorHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .labelColor)) } ?? Color.primary)
                            .opacity(rowOv?.resolvedIsHidden == true ? 0.25 : (rowOv?.opacity ?? 1.0))
                            .pluginCanvasTarget(id: rowID, kind: "cardRow", label: PluginHostBridge.format("设置行 #%@", String(rowIndex + 1)))
                    }
                }
            }
            if !section.footer.isEmpty {
                VStack(alignment: .leading, spacing: 4) { ForEach(section.footer) { $0 } }
                    .font(.system(size: 11 * snap.fontScale * snap.captionScale * (footerOv?.fontScale ?? 1.0)))
                    .foregroundStyle(footerOv?.textColorHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .secondaryLabelColor)) } ?? .secondary)
                    .lineSpacing(3)
                    .padding(.horizontal, 4)
                    .opacity(footerOv?.resolvedIsHidden == true ? 0.25 : (footerOv?.opacity ?? 1.0))
                    .pluginCanvasTarget(id: footerID, kind: "sectionFooter", label: PluginHostBridge.localize("辅助说明"))
            }
        }
    }
}

public struct PluginSectionCard<Content: View, Header: View>: View {
    private let header: () -> Header
    private let content: () -> Content
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
    @Environment(\.pluginCanvasPageID) private var pageID
    @State private var autoID = String(UUID().uuidString.prefix(6)).lowercased()

    public init(@ViewBuilder content: @escaping () -> Content, @ViewBuilder header: @escaping () -> Header) {
        self.content = content
        self.header = header
    }

    public var body: some View {
        let _ = themeObserver.revision
        let snap = PluginThemeBridge.shared.current()
        let rowPadding = snap.rowVerticalPadding
        let headerID = "sectionHeader:\(pageID):\(autoID)"
        let cardID = "pluginCard:\(pageID):\(autoID)"
        let headerOv = snap.resolvedOverride(elementID: headerID, role: "sectionHeader", pageID: pageID)
        VStack(alignment: .leading, spacing: 10) {
            header()
                .font(.system(size: 12 * snap.fontScale * snap.sectionHeaderScale * (headerOv?.fontScale ?? 1.0), weight: snap.headingWeightBold ? .bold : .semibold))
                .foregroundStyle(headerOv?.textColorHex.flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .secondaryLabelColor)) } ?? .secondary)
                .padding(.horizontal, 4)
                .pluginCanvasTarget(id: headerID, kind: "sectionHeader", label: PluginHostBridge.localize("分组标题"))
            PluginSettingsCard(elementID: cardID) {
                VStack(spacing: 0) {
                    Group(subviews: content()) { subviews in
                        let indexed = Array(subviews.enumerated())
                        ForEach(indexed, id: \.element.id) { idx, row in
                            if idx > 0 {
                                Divider().opacity(snap.cardDividerOpacity).padding(.horizontal, 20)
                                    .overlay {
                                        Color.clear.frame(height: 8)
                                            .pluginCanvasTarget(id: "divider:\(pageID):\(autoID):\(idx)", kind: "divider", label: PluginHostBridge.localize("卡片分割线"))
                                    }
                            }
                            row
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 20)
                                .padding(.vertical, rowPadding)
                                .pluginCanvasTarget(id: "cardRow:\(pageID):\(autoID):\(idx)", kind: "cardRow", label: PluginHostBridge.format("设置行 #%@", String(idx + 1)))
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
public final class PluginHoverCardController: NSObject, ObservableObject {
    private let title: String
    private let size: CGSize
    private let contentBuilder: () -> AnyView
    private var panel: PluginFloatingPanel?
    private var deactivateObserver: NSObjectProtocol?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var keyMonitor: Any?
    private weak var anchor: NSView?
    private var trackingArea: NSTrackingArea?
    private var openTimer: Timer?
    private var leaveTimer: Timer?
    private var outsideSince: TimeInterval?
    private var suppressUntilExit = false
    private var entered = false
    public var willOpen: (() -> Void)?
    @Published public var isPresented = false
    @Published public var pinned = false {
        didSet {
            if let panel {
                panel.level = pinned ? .statusBar : .floating
                PluginAuxiliaryWindowFocus.updateWindowRole(panel, role: pinned ? .referenceFloating : .transientPopover)
            }
            updateTracking()
        }
    }
    private var isEditing = false
    private var previousExternalApplication: NSRunningApplication?

    public init(title: String, size: CGSize, content: @escaping () -> AnyView) {
        self.title = title
        self.size = size
        self.contentBuilder = content
        super.init()
    }

    public func attach(to view: NSView) {
        guard anchor !== view || trackingArea == nil else { return }
        detachIcon()
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        anchor = view
        trackingArea = area
        view.addTrackingArea(area)
    }

    private func detachIcon() {
        openTimer?.invalidate()
        openTimer = nil
        if let trackingArea { anchor?.removeTrackingArea(trackingArea) }
        trackingArea = nil
        anchor = nil
        suppressUntilExit = false
    }

    public func detach() {
        detachIcon()
        close()
    }

    private func overIcon(_ point: CGPoint) -> Bool {
        guard let view = anchor, let window = view.window, !view.isHiddenOrHasHiddenAncestor else { return false }
        return window.convertToScreen(view.convert(view.bounds, to: nil)).contains(point)
    }

    @objc(mouseEntered:) private func enterIcon(_ event: NSEvent) {
        guard event.trackingArea === trackingArea, !suppressUntilExit, !isVisible, openTimer == nil else { return }
        let timer = Timer(timeInterval: 0.7, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.openTimer = nil
                guard !self.suppressUntilExit, !self.isVisible, self.overIcon(NSEvent.mouseLocation),
                      NSEvent.pressedMouseButtons == 0 else { return }
                self.present(activate: false)
            }
        }
        timer.tolerance = 0.015
        openTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc(mouseExited:) private func exitIcon(_ event: NSEvent) {
        guard event.trackingArea === trackingArea else { return }
        suppressUntilExit = false
        openTimer?.invalidate()
        openTimer = nil
    }

    public func setEditing(_ editing: Bool) {
        guard isEditing != editing else { return }
        isEditing = editing
        updateTracking()
    }
    public func setPinned(_ value: Bool) { pinned = value }

    public var isVisible: Bool { panel?.isVisible == true }

    public func toggle() {
        if let panel, panel.isVisible {
            suppressUntilExit = overIcon(NSEvent.mouseLocation)
            close(restoreFocus: true)
        } else {
            show()
        }
    }

    public func show() {
        present(activate: true)
    }

    private func present(activate: Bool) {
        openTimer?.invalidate()
        openTimer = nil
        if let panel, panel.isVisible {
            if activate {
                PluginAuxiliaryWindowFocus.beginPresentation(
                    window: panel,
                    role: pinned ? .referenceFloating : .transientPopover,
                    activateApp: true
                )
            }
            return
        }
        if panel != nil { close(restoreFocus: false) }
        willOpen?()
        let floatingPanel = PluginFloatingPanel.makeFloating(size: size, rootView: contentBuilder())
        floatingPanel.title = title
        floatingPanel.isReleasedWhenClosed = false
        floatingPanel.level = pinned ? .statusBar : .floating
        floatingPanel.positionAtTopRight()
        panel = floatingPanel
        let role: PluginWindowRole = pinned ? .referenceFloating : .transientPopover
        PluginAuxiliaryWindowFocus.registerWindow(
            floatingPanel,
            role: role,
            windowID: "HoverCard.\(title)",
            dismissHandler: { [weak self] in
                guard self?.pinned == false else { return }
                self?.close(restoreFocus: false)
            }
        )
        if activate {
            previousExternalApplication = PluginAuxiliaryWindowFocus.capturePreviousExternalApplication()
            PluginAuxiliaryWindowFocus.beginPresentation(window: floatingPanel, role: role, activateApp: true)
        } else {
            PluginAuxiliaryWindowFocus.beginPresentation(window: floatingPanel, role: role, activateApp: false)
        }
        isPresented = true
        // A keyboard invocation away from both surfaces must stay available until the first visit.
        entered = overIcon(NSEvent.mouseLocation) || floatingPanel.frame.contains(NSEvent.mouseLocation)
        updateTracking()

        deactivateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard self?.mayDismiss == true else { return }
                self?.close(restoreFocus: false)
            }
        }
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, let panel = self.panel, panel.isVisible else { return }
            guard self.mayDismiss else { return }
            if !NSPointInRect(NSEvent.mouseLocation, panel.frame) {
                self.close(restoreFocus: false)
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible, self.mayDismiss else { return event }
            if event.window !== panel,
               event.window?.level != .popUpMenu,
               !NSPointInRect(NSEvent.mouseLocation, panel.frame) {
                self.close(restoreFocus: false)
            }
            return event
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel, event.keyCode == 53, self.mayDismiss else { return event }
            if let inputClient = self.panel?.firstResponder as? NSTextInputClient, inputClient.hasMarkedText() {
                return event
            }
            self.close(restoreFocus: true)
            return nil
        }
    }

    private var mayDismiss: Bool {
        !pinned && !isEditing && panel?.attachedSheet == nil && NSApp.modalWindow == nil
    }

    private func updateTracking() {
        outsideSince = nil
        leaveTimer?.invalidate()
        leaveTimer = nil
        guard isVisible, !pinned, !isEditing else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.checkPointer(NSEvent.mouseLocation, now: ProcessInfo.processInfo.systemUptime)
            }
        }
        timer.tolerance = 0.01
        leaveTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func checkPointer(_ point: CGPoint, now: TimeInterval) {
        guard let panel, panel.isVisible else { close(); return }
        if overIcon(point) || panel.frame.contains(point) {
            entered = true
            outsideSince = nil
        } else if !mayDismiss || !entered {
            outsideSince = nil
        } else if let outsideSince {
            if now - outsideSince >= 0.35 { close(restoreFocus: true) }
        } else {
            outsideSince = now
        }
    }

    public func close(restoreFocus: Bool = false) {
        openTimer?.invalidate()
        openTimer = nil
        leaveTimer?.invalidate()
        leaveTimer = nil
        outsideSince = nil
        entered = false
        isEditing = false
        let previous = previousExternalApplication
        previousExternalApplication = nil
        let old = panel
        panel = nil
        old?.close()
        if isPresented { isPresented = false }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMonitor = nil
        }
        if let monitor = localMouseMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseMonitor = nil
        }
        if let observer = deactivateObserver {
            NotificationCenter.default.removeObserver(observer)
            deactivateObserver = nil
        }
        if let old {
            PluginAuxiliaryWindowFocus.endPresentation(window: old, restoreFocus: restoreFocus, previous: previous)
            PluginAuxiliaryWindowFocus.unregisterWindow(old)
        }
    }
}

public enum PluginWindowRole: String, Sendable {
    case persistent
    case transientPopover
    case referenceFloating
}

/// 插件侧受保护常驻窗口基类（与宿主 `WindowSessionCoordinator` 通过 `@objc` 选择器协作，零 Swift ABI 耦合）。
open class PluginManagedWindow: NSWindow {
    private var orderingSuppressed = false
    private var explicitClickHandler: (() -> Void)?

    @MainActor @objc(oneBoardSetOrderingSuppressed:)
    public func oneBoardSetOrderingSuppressed(_ suppressed: Bool) {
        orderingSuppressed = suppressed
    }

    @MainActor @objc(oneBoardIsOrderingSuppressed)
    public func oneBoardIsOrderingSuppressed() -> Bool {
        orderingSuppressed
    }

    @MainActor @objc(oneBoardSetExplicitClickHandler:)
    public func oneBoardSetExplicitClickHandler(_ handler: (() -> Void)?) {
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

/// 插件侧受保护常驻面板基类。
open class PluginManagedPanel: NSPanel {
    private var orderingSuppressed = false
    private var explicitClickHandler: (() -> Void)?

    @MainActor @objc(oneBoardSetOrderingSuppressed:)
    public func oneBoardSetOrderingSuppressed(_ suppressed: Bool) {
        orderingSuppressed = suppressed
    }

    @MainActor @objc(oneBoardIsOrderingSuppressed)
    public func oneBoardIsOrderingSuppressed() -> Bool {
        orderingSuppressed
    }

    @MainActor @objc(oneBoardSetExplicitClickHandler:)
    public func oneBoardSetExplicitClickHandler(_ handler: (() -> Void)?) {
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

@MainActor
public final class PluginAuxiliaryWindowFocus {
    public static let shared = PluginAuxiliaryWindowFocus()

    private var lastExternalApplication: NSRunningApplication?
    private var workspaceObserver: NSObjectProtocol?

    private init() {
        if let front = NSWorkspace.shared.frontmostApplication, Self.isExternalApplication(front) {
            lastExternalApplication = front
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app, Self.isExternalApplication(app) else { return }
                self.lastExternalApplication = app
            }
        }
    }

    public static func startTracking() {
        _ = shared
    }

    public static func registerWindow(
        _ window: NSWindow,
        role: PluginWindowRole,
        windowID: String,
        dismissHandler: (() -> Void)? = nil
    ) {
        guard let ctx = PluginHostBridge.context,
              ctx.responds(to: #selector(OneBoardPluginHostContext.registerManagedWindow(_:role:windowID:dismissHandler:))) else {
            return
        }
        ctx.registerManagedWindow?(window, role: role.rawValue, windowID: windowID, dismissHandler: dismissHandler)
    }

    public static func unregisterWindow(_ window: NSWindow) {
        guard let ctx = PluginHostBridge.context,
              ctx.responds(to: #selector(OneBoardPluginHostContext.unregisterManagedWindow(_:))) else {
            return
        }
        ctx.unregisterManagedWindow?(window)
    }

    public static func updateWindowRole(_ window: NSWindow, role: PluginWindowRole) {
        guard let ctx = PluginHostBridge.context,
              ctx.responds(to: #selector(OneBoardPluginHostContext.updateManagedWindowRole(_:role:))) else {
            return
        }
        ctx.updateManagedWindowRole?(window, role: role.rawValue)
    }

    public static func beginPresentation(
        window: NSWindow,
        role: PluginWindowRole,
        activateApp: Bool = true
    ) {
        if let ctx = PluginHostBridge.context,
           ctx.responds(to: #selector(OneBoardPluginHostContext.beginWindowPresentation(_:role:activateApp:))) {
            ctx.beginWindowPresentation?(window, role: role.rawValue, activateApp: activateApp)
            return
        }
        // 无宿主上下文（如独立单测或截图独立子进程）时的安全回退。
        if window.isMiniaturized { window.deminiaturize(nil) }
        if activateApp {
            postWillActivate()
            window.makeKeyAndOrderFront(nil)
            NSRunningApplication.current.activate(options: .activateIgnoringOtherApps)
        } else {
            window.orderFrontRegardless()
        }
    }

    public static func endPresentation(
        window: NSWindow,
        restoreFocus: Bool = true,
        previous: NSRunningApplication? = nil
    ) {
        if let ctx = PluginHostBridge.context,
           ctx.responds(to: #selector(OneBoardPluginHostContext.endWindowPresentation(_:restoreFocus:))) {
            ctx.endWindowPresentation?(window, restoreFocus: restoreFocus)
            return
        }
        postDidClose(restoreFocus: restoreFocus, previous: previous)
    }

    public static func beginPermissionFlow(originWindow: NSWindow? = nil) {
        guard let ctx = PluginHostBridge.context,
              ctx.responds(to: #selector(OneBoardPluginHostContext.beginPermissionFlow(_:))) else {
            return
        }
        ctx.beginPermissionFlow?(originWindow)
    }

    public static func completePermissionFlow(restoreOrigin: Bool = true) {
        guard let ctx = PluginHostBridge.context,
              ctx.responds(to: #selector(OneBoardPluginHostContext.completePermissionFlow(_:))) else {
            if restoreOrigin {
                NotificationCenter.default.post(name: Notification.Name("OneBoardBringSettingsToFrontIfVisible"), object: nil)
            }
            return
        }
        ctx.completePermissionFlow?(restoreOrigin)
    }

    private static func isExternalApplication(_ app: NSRunningApplication) -> Bool {
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return false
        }
        if let bundleID = Bundle.main.bundleIdentifier, app.bundleIdentifier == bundleID {
            return false
        }
        return true
    }

    private func validLastExternalApplication() -> NSRunningApplication? {
        guard let lastExternalApplication, !lastExternalApplication.isTerminated else { return nil }
        return lastExternalApplication
    }

    public static func capturePreviousExternalApplication() -> NSRunningApplication? {
        let tracker = shared
        if let front = NSWorkspace.shared.frontmostApplication, isExternalApplication(front) {
            tracker.lastExternalApplication = front
            return front
        }
        return tracker.validLastExternalApplication()
    }

    public static func postWillActivate() {
        _ = capturePreviousExternalApplication()
        NotificationCenter.default.post(name: Notification.Name("OneBoardWillActivateAuxiliaryWindow"), object: nil)
    }

    private static func hasOtherVisibleInteractiveWindow() -> Bool {
        guard NSApp != nil else { return false }
        return NSApp.windows.contains { win in
            guard win.isVisible,
                  !win.isMiniaturized,
                  win.alphaValue > 0.01,
                  win.canBecomeKey,
                  win.identifier?.rawValue != "SettingsWindow" else { return false }
            let className = NSStringFromClass(type(of: win))
            return !className.contains("StatusBar") && !className.contains("CarbonMenu")
        }
    }

    public static func postDidClose(restoreFocus: Bool, previous: NSRunningApplication? = nil) {
        NotificationCenter.default.post(
            name: Notification.Name("OneBoardDidCloseAuxiliaryWindow"),
            object: nil,
            userInfo: ["restoreFocus": restoreFocus]
        )
        guard restoreFocus,
              NSApp != nil,
              NSApp.isActive,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
              NSApp.modalWindow == nil,
              NSApp.keyWindow == nil,
              !hasOtherVisibleInteractiveWindow() else { return }
        let target = (previous.flatMap { !$0.isTerminated ? $0 : nil })
            ?? shared.validLastExternalApplication()
        guard let target else { return }
        NSApp.yieldActivation(to: target)
        if !target.activate(from: .current, options: []) {
            target.activate(options: [])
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
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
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
        let _ = themeObserver.revision
        let snap = PluginThemeBridge.shared.current()
        let customBrand = PluginHostBridge.resolveThemeIconImage(targetID: "app.brand", size: 48)
        let titleText = snap.sidebarBrandTitle ?? "OneBoard"
        HStack(spacing: 8) {
            if let customBrand {
                Image(nsImage: customBrand)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: snap.iconShape == "circle" ? 12 : 6, style: .continuous))
            } else if let icon = Self.appIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                PluginBadgeIcon(symbol: "square.stack.3d.up.fill", color: PluginPalette.accent, size: 22, targetID: "app.brand")
            }
            Text(titleText)
                .font(pluginThemeFont(size: 13.5 * snap.fontScale, weight: .semibold, snap: snap))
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
                    .font(pluginThemeFont(size: 12.5, weight: selected ? .semibold : .medium))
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
        ToggleBody(configuration: configuration)
    }

    private struct ToggleBody: View {
        let configuration: ToggleStyleConfiguration
        @ObservedObject private var themeObserver = PluginThemeObserver.shared
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.pluginCanvasPageID) private var pageID
        @State private var autoID = String(UUID().uuidString.prefix(6)).lowercased()

        var body: some View {
            let _ = themeObserver.revision
            let snap = PluginThemeBridge.shared.current()
            let targetID = "pluginToggle:\(pageID):\(autoID)"
            let labelID = "pluginLabel:toggle:\(pageID):\(autoID)"
            let ov = snap.resolvedOverride(elementID: targetID, role: "toggle", pageID: pageID)
            let labelOv = snap.resolvedOverride(elementID: labelID, role: "bodyText", pageID: pageID)
            let toggleAccent: Color = {
                if let hex = ov?.accentHex, !hex.isEmpty {
                    return Color(nsColor: pluginParseHexColor(hex, fallback: .systemBlue))
                }
                if let ns = snap.toggleAccentColor { return Color(nsColor: ns) }
                return PluginPalette.resolved(colorScheme == .dark ? \.darkAccent : \.lightAccent, colorScheme: colorScheme)
            }()
            HStack {
                configuration.label.accessibilityHidden(true)
                    .font(pluginThemeFont(size: 13 * snap.fontScale * (labelOv?.fontScale ?? 1.0), weight: .medium, snap: snap))
                    .foregroundStyle((labelOv?.textColorHex ?? ov?.textColorHex).flatMap { Color(nsColor: pluginParseHexColor($0, fallback: .labelColor)) } ?? Color.primary)
                    .pluginCanvasTarget(id: labelID, kind: "bodyText", label: PluginHostBridge.localize("设置项标签"))
                Spacer()
                Toggle(isOn: configuration.$isOn) { configuration.label }
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(toggleAccent)
                    .scaleEffect(snap.toggleScale)
                    .pluginCanvasTarget(id: targetID, kind: "toggle", label: PluginHostBridge.localize("开关控件"))
            }
            .opacity(ov?.resolvedIsHidden == true ? 0.25 : (ov?.opacity ?? 1.0))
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
        case .captionSmall: return pluginThemeFont(size: 10)
        case .caption: return pluginThemeFont(size: 11, weight: .medium)
        case .callout: return pluginThemeFont(size: 12)
        case .body: return pluginThemeFont(size: 13)
        case .subheadline: return pluginThemeFont(size: 12, weight: .medium)
        case .headline: return pluginThemeFont(size: 14, weight: .semibold)
        case .title: return pluginThemeFont(size: 16, weight: .semibold)
        case .titleLarge: return pluginThemeFont(size: 20, weight: .bold)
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

private struct PluginFeatureCardModifier: ViewModifier {
    let cornerRadius: CGFloat?
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let _ = themeObserver.revision
        let snap = PluginThemeBridge.shared.current()
        let radius = cornerRadius ?? snap.cardRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let surface = Color(nsColor: colorScheme == .dark ? snap.darkSurface : snap.lightSurface)
        let border = snap.cardBorderColor.map { Color(nsColor: $0) }
            ?? Color(nsColor: colorScheme == .dark ? snap.darkBorder : snap.lightBorder)
        let bw = max(0, snap.cardBorderWidth)
        let material: Material = snap.cardBlur >= 16 ? .regularMaterial : (snap.cardBlur >= 8 ? .thinMaterial : .ultraThinMaterial)
        let shadowColor = snap.cardShadowColor.map { Color(nsColor: $0) }
            ?? (colorScheme == .dark ? Color.black : Color(red: 0.05, green: 0.16, blue: 0.28))

        content
            .background {
                ZStack {
                    if snap.cardBlur > 0.5 { shape.fill(material) }
                    shape.fill(surface.opacity(snap.cardOpacity))
                }
            }
            .overlay(alignment: .top) {
                if snap.cardInnerHighlightOpacity > 0.01 {
                    LinearGradient(colors: [Color.white.opacity(snap.cardInnerHighlightOpacity), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 14)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(bw > 0 ? border : .clear, lineWidth: bw))
            .shadow(
                color: shadowColor.opacity(colorScheme == .dark ? min(0.45, snap.cardShadowOpacity * 2.0) : snap.cardShadowOpacity),
                radius: snap.cardShadowRadius * 0.7,
                y: max(1, snap.cardShadowRadius * 0.2)
            )
    }
}

private struct PluginFeaturePanelModifier: ViewModifier {
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let _ = themeObserver.revision
        let snap = PluginThemeBridge.shared.current()
        let radius = snap.panelRadius
        let border = snap.cardBorderColor.map { Color(nsColor: $0) }
            ?? Color(nsColor: colorScheme == .dark ? snap.darkBorder : snap.lightBorder)
        let bw = max(0.5, min(2.0, snap.cardBorderWidth))
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        content
            .font(pluginThemeFont(size: 13 * snap.fontScale, snap: snap))
            .tint(PluginPalette.accent)
            .buttonStyle(PluginActionStyle())
            .background(PluginBackdrop())
            .clipShape(shape)
            .overlay(shape.strokeBorder(border, lineWidth: bw))
    }
}

public extension View {
    func featureCardStyle(cornerRadius: CGFloat = PluginMetrics.cardRadius) -> some View {
        modifier(PluginFeatureCardModifier(cornerRadius: cornerRadius))
    }

    func featurePanelStyle() -> some View {
        modifier(PluginFeaturePanelModifier())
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

// MARK: - 跨插件 AI 能力桥接与统一模型选择器

/// AI 模型选项（与 `com.oneboard.plugin.ai-hub` 的 `listModels` 返回结构对齐）。
public struct PluginAIModelOption: Decodable, Identifiable, Equatable, Hashable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let group: String

    private enum CodingKeys: String, CodingKey {
        case id, title, subtitle, group
    }

    public init(id: String, title: String, subtitle: String = "", group: String = "") {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.group = group
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        self.subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        self.group = try container.decodeIfPresent(String.self, forKey: .group) ?? ""
    }
}

/// `listModels` 标准载荷结构。
public struct PluginAIModelCatalogPayload: Decodable {
    public let selection: String
    public let items: [PluginAIModelOption]
}

/// AI 中心插件的当前可用状态（供可选依赖 AI 能力的插件做三态优雅降级）。
public enum PluginAIHubAvailability: Equatable {
    case pluginDisabled
    case noModelsConfigured
    case ready(defaultSelection: String, items: [PluginAIModelOption])
}

/// 统一读取 AI 模型目录并校验模型选择是否可用，避免各插件重复解析协议。
@MainActor
public enum PluginAIBridge {
    public static let aiHubPluginID = "com.oneboard.plugin.ai-hub"

    public static func loadModelCatalog() -> PluginAIHubAvailability {
        guard PluginHostBridge.isPluginEnabled(aiHubPluginID) else {
            return .pluginDisabled
        }
        guard let raw = PluginHostBridge.performPluginAction(
            pluginID: aiHubPluginID,
            action: "listModels",
            payloadJSON: nil
        ),
        let data = raw.data(using: .utf8) else {
            return .noModelsConfigured
        }

        let decoder = JSONDecoder()
        if let payload = try? decoder.decode(PluginAIModelCatalogPayload.self, from: data) {
            return payload.items.isEmpty
                ? .noModelsConfigured
                : .ready(defaultSelection: payload.selection, items: payload.items)
        }
        if let items = try? decoder.decode([PluginAIModelOption].self, from: data) {
            return items.isEmpty
                ? .noModelsConfigured
                : .ready(defaultSelection: "", items: items)
        }
        return .noModelsConfigured
    }

    public static func isSelectionAvailable(_ selection: String) -> Bool {
        switch loadModelCatalog() {
        case .pluginDisabled, .noModelsConfigured:
            return false
        case let .ready(defaultSelection, _):
            let trimmed = selection.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return true
            }
            return !defaultSelection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

@MainActor
private final class PluginAIMenuActionTarget: NSObject {
    let handler: (Int) -> Void

    init(handler: @escaping (Int) -> Void) {
        self.handler = handler
        super.init()
    }

    @objc func pick(_ sender: NSMenuItem) {
        handler(sender.tag)
    }
}

/// Use the original selection ID for dispatch, even when several accounts have identical display names.
struct PluginModelSource {
    var title: String
    var options: [PluginAIModelOption]

    static func grouped(_ items: [PluginAIModelOption]) -> [Self] {
        var indices = [String: Int]()
        var sources = [Self]()
        var seen = Set<String>()
        var counts = [String: Int]()
        for item in items where !item.id.isEmpty && seen.insert(item.id).inserted {
            let parts = item.id.components(separatedBy: item.id.hasPrefix("codex:") ? ":" : "::")
            let raw = item.group.isEmpty ? item.subtitle : item.group
            let key = parts.count >= 3 && UUID(uuidString: parts[1]) != nil
                ? parts[0] + "::" + parts[1] : raw
            if let index = indices[key] {
                sources[index].options.append(item)
                continue
            }
            let fields = raw.components(separatedBy: " · ").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            var labels = [String]()
            for value in fields where !value.isEmpty && value != "。" && labels.count < 2 {
                if value.count >= 8 && value.allSatisfy({ $0.isHexDigit || $0 == "-" }) { continue }
                let short = value.contains("@") ? String(value.prefix(2)) + "•••" : String(value.prefix(20))
                if !labels.contains(short) { labels.append(short) }
            }
            let base = labels.isEmpty ? PluginHostBridge.localize("其他") : labels.joined(separator: " · ")
            counts[base, default: 0] += 1
            let number = counts[base] ?? 1
            indices[key] = sources.count
            sources.append(Self(title: number == 1 ? base : "\(base) (\(number))", options: [item]))
        }
        return sources
    }
}

/// 供工具箱、翻译面板等依赖 AI 能力的插件复用的统一模型下拉选择器（原生分组 NSMenu + 三态降级）。
public struct PluginAIModelPicker: View {
    private let fixedOptions: [PluginAIModelOption]?
    @Binding public var selection: String
    public var compact: Bool
    public var onSelectionChange: ((String) -> Void)?

    @State private var availability: PluginAIHubAvailability = .pluginDisabled
    @State private var hovered = false
    @State private var anchorView: NSView?
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        selection: Binding<String>,
        compact: Bool = false,
        options: [PluginAIModelOption]? = nil,
        onSelectionChange: ((String) -> Void)? = nil
    ) {
        self._selection = selection
        self.compact = compact
        self.fixedOptions = options
        self.onSelectionChange = onSelectionChange
    }

    public var body: some View {
        content
            .onAppear { reload() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
                reload()
            }
    }

    @ViewBuilder
    private var content: some View {
        switch availability {
        case .pluginDisabled:
            if compact {
                Button {
                    PluginHostBridge.openSettings(tab: "plugins")
                } label: {
                    Label(PluginHostBridge.localize("启用 AI 中心"), systemImage: "puzzlepiece.extension")
                        .font(pluginThemeFont(size: 11.5, weight: .medium))
                        .lineLimit(1)
                }
                .buttonStyle(PluginActionStyle())
                .help(PluginHostBridge.localize("需先在插件中启用「AI 模型与账号中心」"))
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Text(PluginHostBridge.localize("需启用「AI 模型与账号中心」插件"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Button(PluginHostBridge.localize("前往插件")) {
                        PluginHostBridge.openSettings(tab: "plugins")
                    }
                    .buttonStyle(PluginActionStyle())
                    refreshButton
                }
            }

        case .noModelsConfigured:
            if compact {
                HStack(spacing: 4) {
                    Button(PluginHostBridge.localize("配置模型")) {
                        PluginHostBridge.openSettings(tab: "aiModels")
                    }
                    .buttonStyle(PluginActionStyle())
                    refreshButton
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "cpu")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Text(PluginHostBridge.localize("尚未配置可用 AI 模型"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Button(PluginHostBridge.localize("配置模型")) {
                        PluginHostBridge.openSettings(tab: "aiModels")
                    }
                    .buttonStyle(PluginActionStyle())
                    refreshButton
                }
            }

        case let .ready(defaultSelection, items):
            Button {
                showMenu()
            } label: {
                HStack(spacing: 6) {
                    if !compact {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Text(currentTitle(defaultSelection: defaultSelection, items: items))
                        .font(pluginThemeFont(size: compact ? 11.5 : 12, weight: .medium))
                        .foregroundStyle(enabled ? PluginPalette.ink : PluginPalette.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, compact ? 9 : 10)
                .frame(minHeight: compact ? 26 : PluginMetrics.controlHeight, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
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
    }

    private var refreshButton: some View {
        Button {
            reload()
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 11))
        }
        .buttonStyle(PluginActionStyle())
        .help(PluginHostBridge.localize("刷新"))
    }

    private func showMenu() {
        reload()
        guard enabled, let anchor = anchorView,
              case let .ready(defaultSelection, items) = availability else {
            return
        }

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.minimumWidth = max(anchor.bounds.width, 220)

        var actions: [() -> Void] = []
        let target = PluginAIMenuActionTarget { tag in
            guard actions.indices.contains(tag) else { return }
            actions[tag]()
        }

        func addActionItem(to parent: NSMenu, title: String, checked: Bool, action: @escaping () -> Void) {
            let tag = actions.count
            actions.append(action)
            let item = NSMenuItem(
                title: title,
                action: #selector(PluginAIMenuActionTarget.pick(_:)),
                keyEquivalent: ""
            )
            item.target = target
            item.tag = tag
            item.state = checked ? .on : .off
            item.isEnabled = true
            parent.addItem(item)
        }

        if !defaultSelection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            addActionItem(to: menu,
                title: PluginHostBridge.localize("跟随 AI 中心默认"),
                checked: selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ) {
                updateSelection("")
            }
            menu.addItem(NSMenuItem.separator())
        }

        for source in PluginModelSource.grouped(items) {
            let submenu = NSMenu(title: source.title)
            submenu.autoenablesItems = false
            let parent = NSMenuItem(title: source.title, action: nil, keyEquivalent: "")
            parent.submenu = submenu
            parent.state = source.options.contains { $0.id == selection } ? .on : .off
            menu.addItem(parent)
            for option in source.options {
                addActionItem(to: submenu, title: option.title, checked: selection == option.id) {
                    updateSelection(option.id)
                }
            }
        }

        if fixedOptions == nil {
            menu.addItem(.separator())
            addActionItem(to: menu, title: PluginHostBridge.localize("配置模型…"), checked: false) {
                PluginHostBridge.openSettings(tab: "aiModels")
            }
        }

        _ = withExtendedLifetime(target) {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: anchor)
        }
    }

    private func currentTitle(defaultSelection: String, items: [PluginAIModelOption]) -> String {
        let trimmedDefault = defaultSelection.trimmingCharacters(in: .whitespacesAndNewlines)
        if selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if !trimmedDefault.isEmpty {
                if let def = items.first(where: { $0.id == defaultSelection }) {
                    return compact
                        ? def.title
                        : "\(PluginHostBridge.localize("跟随 AI 中心默认"))（\(def.title)）"
                }
                return PluginHostBridge.localize("跟随 AI 中心默认")
            }
            return PluginHostBridge.localize("选择模型")
        }
        for source in PluginModelSource.grouped(items) {
            if let matched = source.options.first(where: { $0.id == selection }) {
                return compact ? matched.title : "\(source.title) · \(matched.title)"
            }
        }
        return PluginHostBridge.localize("选择模型")
    }

    private func updateSelection(_ value: String) {
        selection = value
        onSelectionChange?(value)
    }

    private func reload() {
        if let fixedOptions { availability = .ready(defaultSelection: "", items: fixedOptions) }
        else { availability = PluginAIBridge.loadModelCatalog() }
    }
}

/// 启动台与应用管理共用的 macOS 应用保护规则。在索引队列和移动前执行文件检查。
enum PluginApplicationPolicy {
    static func protectedID(_ id: String) -> Bool {
        let lower = id.lowercased()
        return lower.isEmpty || lower.hasPrefix("com.apple.") || lower.hasPrefix("com.oneboard.")
            || !lower.contains(".") || lower.contains("/") || lower.hasPrefix("-")
    }

    static func canTrash(_ url: URL, id: String, files: FileManager = .default) -> Bool {
        guard !protectedID(id), url.isFileURL, url.pathExtension.lowercased() == "app" else { return false }
        let path = url.standardizedFileURL.path
        let roots = ["/Applications/", files.homeDirectoryForCurrentUser.path + "/Applications/"]
        guard roots.contains(where: { path.hasPrefix($0) }), !path.lowercased().contains(".app/"),
              url.resolvingSymlinksInPath().path == path,
              files.isDeletableFile(atPath: path),
              let flags = try? url.resourceValues(forKeys: [.isUserImmutableKey, .isSystemImmutableKey, .volumeIsReadOnlyKey, .isDirectoryKey]),
              flags.isDirectory == true, flags.isUserImmutable != true, flags.isSystemImmutable != true,
              flags.volumeIsReadOnly != true else { return false }
        return true
    }
}

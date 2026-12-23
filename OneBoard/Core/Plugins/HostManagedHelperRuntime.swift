import AppKit
import Foundation

/// 已安装或开发者挂载的外部插件记录。
public struct InstalledPluginRecord: Identifiable, Hashable, Sendable {
    public var id: String { manifest.id }
    public let manifest: OneBoardPluginManifest
    public let directoryURL: URL
    public let isDeveloperLink: Bool
    public let commands: [OneBoardPluginCommandManifest]
    public let lastError: String?

    public init(
        manifest: OneBoardPluginManifest,
        directoryURL: URL,
        isDeveloperLink: Bool,
        commands: [OneBoardPluginCommandManifest] = [],
        lastError: String? = nil
    ) {
        self.manifest = manifest
        self.directoryURL = directoryURL
        self.isDeveloperLink = isDeveloperLink
        self.commands = commands
        self.lastError = lastError
    }
}

/// 宿主托管型外部二进制 Helper 插件运行时（P5-D 双轨架构）：
/// 不依赖 SMAppService，由宿主通过 Foundation.Process 统一拉起、采集日志并在停用或退出时优雅终止。
@MainActor
public final class HostManagedHelperRuntime {
    public let manifest: OneBoardPluginManifest
    public let executableURL: URL
    public private(set) var isRunning = false

    private let onLog: @MainActor @Sendable (OneBoardPluginLogEntry) -> Void
    private var process: Process?
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?

    public init(
        manifest: OneBoardPluginManifest,
        executableURL: URL,
        onLog: @escaping @MainActor @Sendable (OneBoardPluginLogEntry) -> Void = { _ in }
    ) {
        self.manifest = manifest
        self.executableURL = executableURL
        self.onLog = onLog
    }

    public func start(arguments: [String] = [], environment: [String: String]? = nil) throws {
        guard !isRunning else { return }
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw OneBoardPluginValidationError.missingEntryFile(manifest.entry)
        }
        let proc = Process()
        proc.executableURL = executableURL
        proc.arguments = arguments
        if let environment {
            proc.environment = environment
        }
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        let pluginID = manifest.id
        let logCallback = onLog
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                Task { @MainActor in
                    logCallback(OneBoardPluginLogEntry(pluginID: pluginID, level: "info", message: text))
                }
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                Task { @MainActor in
                    logCallback(OneBoardPluginLogEntry(pluginID: pluginID, level: "warn", message: text))
                }
            }
        }
        proc.terminationHandler = { [weak self] terminated in
            Task { @MainActor [weak self] in
                self?.isRunning = false
                self?.process = nil
                self?.stdoutPipe?.fileHandleForReading.readabilityHandler = nil
                self?.stderrPipe?.fileHandleForReading.readabilityHandler = nil
                self?.stdoutPipe = nil
                self?.stderrPipe = nil
                logCallback(OneBoardPluginLogEntry(pluginID: pluginID, level: "info", message: "Helper exited (code \(terminated.terminationStatus))"))
            }
        }
        try proc.run()
        self.process = proc
        self.stdoutPipe = outPipe
        self.stderrPipe = errPipe
        self.isRunning = true
        onLog(OneBoardPluginLogEntry(pluginID: pluginID, level: "info", message: "Started helper \(manifest.name)"))
    }

    public func stop() {
        stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        stderrPipe?.fileHandleForReading.readabilityHandler = nil
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        stdoutPipe = nil
        stderrPipe = nil
        isRunning = false
    }
}

/// 宿主向外部原生 `.bundle` 插件暴露的零 Swift ABI 耦合桥接协议（纯 `@objc` 运行时派发）。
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

/// 官方原生 `.bundle` 插件运行时：校验代码签名 → 动态加载 Bundle → 注入宿主上下文 → 激活/停用入口对象。
@MainActor
public final class NativeBundlePluginRuntime {
    public let manifest: OneBoardPluginManifest
    public let bundleURL: URL
    public private(set) var isLoaded = false
    public private(set) var isActive = false

    private let hostContext: OneBoardPluginHostContext?
    private let stagingDirectory: URL
    private let onLog: @MainActor @Sendable (OneBoardPluginLogEntry) -> Void
    private var loadedBundle: Bundle?
    private var entryInstance: OneBoardNativePluginEntryPoint?
    private(set) var hasSignedAutomationEntry = false

    public init(
        manifest: OneBoardPluginManifest,
        bundleURL: URL,
        hostContext: OneBoardPluginHostContext? = nil,
        stagingDirectory: URL = FileManager.default.temporaryDirectory,
        onLog: @escaping @MainActor @Sendable (OneBoardPluginLogEntry) -> Void = { _ in }
    ) {
        self.manifest = manifest
        self.bundleURL = bundleURL
        self.hostContext = hostContext
        self.stagingDirectory = stagingDirectory
        self.onLog = onLog
    }

    // Swift/ObjC 类型不能安全热卸载。每个进程只保留一份已验签的引擎映像。
    // 独立的写时复制快照让任一安装目录被替换或卸载后，另一入口仍能访问 Metal 与 OCR 资源。
    private static var intelligenceImage: Bundle?
    private var sharedImage = false

    private func image(for candidate: Bundle) throws -> Bundle {
        guard manifest.id == OneBoardPluginID.screenMemory || manifest.id == OneBoardPluginID.localIntelligence else {
            return candidate
        }
        let conflict = OneBoardPluginValidationError.sourceConflict(manifest.id)
        guard candidate.object(forInfoDictionaryKey: "OneBoardIntelligenceABI") as? String == "1" else {
            guard manifest.id == OneBoardPluginID.localIntelligence, Self.intelligenceImage == nil else { throw conflict }
            return candidate
        }
        guard candidate.bundleIdentifier == OneBoardPluginID.localIntelligence,
              NSClassFromString("OneBoardLocalIntelligencePluginEntry") == nil || Self.intelligenceImage != nil else {
            throw conflict
        }
        sharedImage = true
        if let loaded = Self.intelligenceImage { return loaded }
        let root = stagingDirectory.appendingPathComponent("OneBoardIntelligence-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let copy = root.appendingPathComponent("LocalIntelligence.bundle")
        do {
            guard clonefile(bundleURL.path, copy.path, 0) == 0, let bundle = Bundle(url: copy) else { throw conflict }
            try OneBoardNativeCodeSignatureVerifier.verifyCodeSignature(at: copy)
            try bundle.loadAndReturnError()
            Self.intelligenceImage = bundle
            _ = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
                try? FileManager.default.removeItem(at: root)
            }
            return bundle
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    public func activate(verifySignature: Bool = true) throws {
        guard !isActive else { return }
        if !isLoaded {
            if verifySignature {
                try OneBoardNativeCodeSignatureVerifier.verifyInProcess(
                    at: bundleURL,
                    manifestTeam: manifest.expectedTeamID
                )
            }
            guard let candidate = Bundle(url: bundleURL) else {
                throw OneBoardPluginValidationError.nativeBundleLoadFailed("Cannot create Bundle at \(bundleURL.path)")
            }
            let bundle = try image(for: candidate)
            do {
                if !sharedImage { try bundle.loadAndReturnError() }
            } catch {
                throw OneBoardPluginValidationError.nativeBundleLoadFailed(error.localizedDescription)
            }
            let type: AnyClass? = manifest.id == OneBoardPluginID.screenMemory
                ? bundle.classNamed("OneBoardScreenMemoryPluginEntry") : bundle.principalClass
            guard let principalType = type as? NSObject.Type else {
                throw OneBoardPluginValidationError.nativeBundleLoadFailed("Principal class is not an NSObject subclass")
            }
            let rawInstance = principalType.init()
            let instance: OneBoardNativePluginEntryPoint
            if let direct = rawInstance as? OneBoardNativePluginEntryPoint {
                instance = direct
            } else if rawInstance.responds(to: Selector(("activate"))),
                      rawInstance.responds(to: Selector(("deactivate"))) {
                instance = ObjCDynamicPluginEntryProxy(target: rawInstance)
            } else {
                throw OneBoardPluginValidationError.nativeBundleLoadFailed("Principal class does not conform to OneBoardNativePluginEntryPoint")
            }
            if let hostContext {
                instance.configure?(host: hostContext)
            }
            // 清单在 bundle 外。仅当已验签代码自身声明相同版本和动作，且两个可选方法
            // 都存在时才允许候选注册。检查原对象，不能把转发代理本身当成能力证明。
            if verifySignature, let declaration = manifest.automation,
               let team = OneBoardNativeCodeSignatureVerifier.currentHostTeamID(),
               manifest.expectedTeamID == nil || manifest.expectedTeamID == team,
               bundle.bundleIdentifier == manifest.id,
               Bundle(for: principalType).bundleURL.standardizedFileURL == bundle.bundleURL.standardizedFileURL,
               bundle.infoDictionary?["CFBundleShortVersionString"] as? String == manifest.version,
               bundle.infoDictionary?["OneBoardAutomationVersion"] as? Int == declaration.contractVersion,
               bundle.infoDictionary?["OneBoardAutomationActions"] as? [String] == declaration.actions,
               rawInstance.responds(to: #selector(OneBoardNativePluginEntryPoint.performAutomation)),
               rawInstance.responds(to: #selector(OneBoardNativePluginEntryPoint.cancelAutomation)) {
                hasSignedAutomationEntry = true
            }
            loadedBundle = bundle
            entryInstance = instance
            isLoaded = true
        }
        entryInstance?.activate()
        isActive = true
        onLog(OneBoardPluginLogEntry(pluginID: manifest.id, level: "info", message: "Activated native bundle \(manifest.name)"))
    }

    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        guard isActive else { return nil }
        return entryInstance?.makeSettingsViewController?(forSlot: slot)
    }

    @discardableResult
    public func performAction(_ action: String, payloadJSON: String? = nil) -> String? {
        guard isActive else { return nil }
        return entryInstance?.performAction?(action, payloadJSON: payloadJSON)
    }

    public func receiveEvent(topic: String, payloadJSON: String? = nil) {
        guard isActive else { return }
        entryInstance?.receiveEvent?(topic: topic, payloadJSON: payloadJSON)
    }

    public func completeAIAsync(
        selection: String,
        prompt: String,
        attachmentsJSON: String?,
        bypassProxy: Bool,
        completion: @escaping @Sendable (String?, String?) -> Void
    ) -> Bool {
        guard isActive, let fn = entryInstance?.completeAIAsync else { return false }
        fn(selection, prompt, attachmentsJSON, bypassProxy, completion)
        return true
    }

    func performAutomation(_ id: String, requestJSON: String, beginCommit: @escaping @Sendable () -> Bool,
                           completion: @escaping @Sendable (String) -> Void) -> Bool {
        guard isActive, hasSignedAutomationEntry, let call = entryInstance?.performAutomation else { return false }
        call(id, requestJSON, beginCommit, completion)
        return true
    }

    func cancelAutomation(_ id: String) {
        guard hasSignedAutomationEntry else { return }
        entryInstance?.cancelAutomation?(id)
    }

    public func deactivate() {
        guard isActive else { return }
        isActive = false
        entryInstance?.deactivate()
        onLog(OneBoardPluginLogEntry(pluginID: manifest.id, level: "info", message: "Deactivated native bundle \(manifest.name)"))
    }

    public func unload() {
        deactivate()
        hasSignedAutomationEntry = false
        entryInstance = nil
        if !sharedImage { loadedBundle?.unload() }
        loadedBundle = nil
        isLoaded = false
    }
}

/// 兼容旧版 `.bundle` 插件的动态 ObjC 选择子代理：当 Swift 模块命名修饰导致 `as? OneBoardNativePluginEntryPoint` 失败时，按统一 ObjC 选择子安全转发。
@MainActor
final class ObjCDynamicPluginEntryProxy: NSObject, OneBoardNativePluginEntryPoint {
    private let target: NSObject

    init(target: NSObject) {
        self.target = target
        super.init()
    }

    func configure(host: OneBoardPluginHostContext) {
        let sel = Selector(("configureWithHost:"))
        guard target.responds(to: sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        let imp = target.method(for: sel)
        unsafeBitCast(imp, to: Fn.self)(target, sel, host)
    }

    func activate() {
        let sel = Selector(("activate"))
        guard target.responds(to: sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Void
        let imp = target.method(for: sel)
        unsafeBitCast(imp, to: Fn.self)(target, sel)
    }

    func deactivate() {
        let sel = Selector(("deactivate"))
        guard target.responds(to: sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Void
        let imp = target.method(for: sel)
        unsafeBitCast(imp, to: Fn.self)(target, sel)
    }

    func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        let sel = Selector(("makeSettingsViewControllerForSlot:"))
        guard target.responds(to: sel) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector, NSString) -> NSViewController?
        let imp = target.method(for: sel)
        return unsafeBitCast(imp, to: Fn.self)(target, sel, slot as NSString)
    }

    func performAction(_ action: String, payloadJSON: String?) -> String? {
        let sel = Selector(("performAction:payloadJSON:"))
        guard target.responds(to: sel) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector, NSString, NSString?) -> NSString?
        let imp = target.method(for: sel)
        return unsafeBitCast(imp, to: Fn.self)(target, sel, action as NSString, payloadJSON as NSString?) as String?
    }

    func receiveEvent(topic: String, payloadJSON: String?) {
        let sel = Selector(("receiveEventWithTopic:payloadJSON:"))
        guard target.responds(to: sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, NSString, NSString?) -> Void
        let imp = target.method(for: sel)
        unsafeBitCast(imp, to: Fn.self)(target, sel, topic as NSString, payloadJSON as NSString?)
    }

    func performAutomation(_ id: String, requestJSON: String, beginCommit: @escaping @Sendable () -> Bool,
                           completion: @escaping @Sendable (String) -> Void) {
        let sel = #selector(OneBoardNativePluginEntryPoint.performAutomation)
        guard target.responds(to: sel) else { completion(#"{"error":"DENIED"}"#); return }
        typealias Commit = @convention(block) () -> Bool
        typealias Finish = @convention(block) (NSString) -> Void
        typealias Fn = @convention(c) (AnyObject, Selector, NSString, NSString, Commit, Finish) -> Void
        let call = unsafeBitCast(target.method(for: sel), to: Fn.self)
        call(target, sel, id as NSString, requestJSON as NSString, { beginCommit() }, { completion($0 as String) })
    }

    func cancelAutomation(_ id: String) {
        let sel = #selector(OneBoardNativePluginEntryPoint.cancelAutomation)
        guard target.responds(to: sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, NSString) -> Void
        unsafeBitCast(target.method(for: sel), to: Fn.self)(target, sel, id as NSString)
    }

    func completeAIAsync(
        selection: String,
        prompt: String,
        attachmentsJSON: String?,
        bypassProxy: Bool,
        completion: @escaping @Sendable (String?, String?) -> Void
    ) {
        let sel = Selector(("completeAIAsyncWithSelection:prompt:attachmentsJSON:bypassProxy:completion:"))
        guard target.responds(to: sel) else {
            completion(nil, "Unsupported plugin entry")
            return
        }
        typealias BlockType = @convention(block) (NSString?, NSString?) -> Void
        let block: BlockType = { result, error in
            completion(result as String?, error as String?)
        }
        typealias Fn = @convention(c) (AnyObject, Selector, NSString, NSString, NSString?, ObjCBool, AnyObject) -> Void
        let imp = target.method(for: sel)
        unsafeBitCast(imp, to: Fn.self)(
            target,
            sel,
            selection as NSString,
            prompt as NSString,
            attachmentsJSON as NSString?,
            ObjCBool(bypassProxy),
            unsafeBitCast(block, to: AnyObject.self)
        )
    }
}

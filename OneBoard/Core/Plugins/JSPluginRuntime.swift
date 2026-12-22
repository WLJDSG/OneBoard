import Darwin
import Foundation
import JavaScriptCore

/// 插件运行时日志条目。
public struct OneBoardPluginLogEntry: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let pluginID: String
    public let level: String
    public let message: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), pluginID: String, level: String, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.pluginID = pluginID
        self.level = level
        self.message = message
    }
}

/// 宿主提供给 JS 沙箱的受控桥接回调（由 App 层注入真实剪贴板/通知能力，测试可注入桩实现）。
public struct OneBoardPluginHostBridge: Sendable {
    public var readClipboard: @MainActor @Sendable () -> String
    public var writeClipboard: @MainActor @Sendable (String) -> Void
    public var sendNotification: @MainActor @Sendable (_ title: String, _ body: String) -> Void

    public init(
        readClipboard: @escaping @MainActor @Sendable () -> String = { "" },
        writeClipboard: @escaping @MainActor @Sendable (String) -> Void = { _ in },
        sendNotification: @escaping @MainActor @Sendable (_ title: String, _ body: String) -> Void = { _, _ in }
    ) {
        self.readClipboard = readClipboard
        self.writeClipboard = writeClipboard
        self.sendNotification = sendNotification
    }
}

/// 线程安全单次恢复包装器：用于后台 JS 执行与超时看门狗竞态。
private final class OnceContinuationBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: T) -> Bool {
        let cont: CheckedContinuation<T, Error>? = lock.withLock {
            let c = continuation
            continuation = nil
            return c
        }
        cont?.resume(returning: value)
        return cont != nil
    }

    func resume(throwing error: Error) -> Bool {
        let cont: CheckedContinuation<T, Error>? = lock.withLock {
            let c = continuation
            continuation = nil
            return c
        }
        cont?.resume(throwing: error)
        return cont != nil
    }
}

/// 非 Sendable JS 对象在专用串行 worker 队列中的受控搬运盒。
private struct UncheckedJSBox<Value>: @unchecked Sendable {
    let value: Value
}

/// 记录本次执行是否被 VM 看门狗终止，用于区分超时与普通脚本异常。
private final class JSExecutionTerminationProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var terminated = false

    func markTerminated() {
        lock.lock()
        terminated = true
        lock.unlock()
    }

    var didTerminate: Bool {
        lock.lock()
        defer { lock.unlock() }
        return terminated
    }
}

/// JavaScriptCore 的 VM 执行时限 SPI（`JSContextGroupSetExecutionTimeLimit`）。
///
/// JSC 没有公开的中断 API；纯 CPU 死循环（如 `while (true) {}`）不会响应协作式取消，
/// 只能由 VM 自身的看门狗终止。符号通过 `dlsym` 解析，不写入链接依赖；
/// 符号缺失时降级为「返回超时但保留 JSContext」，避免主线程等待仍在执行的 JS 锁而死锁。
private enum JSExecutionTimeLimit {
    typealias TerminateCallback = @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?) -> Bool
    typealias SetLimit = @convention(c) (OpaquePointer?, Double, TerminateCallback?, UnsafeMutableRawPointer?) -> Void
    typealias ClearLimit = @convention(c) (OpaquePointer?) -> Void

    nonisolated(unsafe) private static let handle: UnsafeMutableRawPointer? = dlopen(
        "/System/Library/Frameworks/JavaScriptCore.framework/JavaScriptCore",
        RTLD_NOW
    )

    static let setLimit: SetLimit? = {
        guard let handle, let symbol = dlsym(handle, "JSContextGroupSetExecutionTimeLimit") else { return nil }
        return unsafeBitCast(symbol, to: SetLimit.self)
    }()

    static let clearLimit: ClearLimit? = {
        guard let handle, let symbol = dlsym(handle, "JSContextGroupClearExecutionTimeLimit") else { return nil }
        return unsafeBitCast(symbol, to: ClearLimit.self)
    }()

    static var isSupported: Bool { setLimit != nil }

    /// 开始计时；返回 false 表示当前系统没有可用的看门狗符号。
    static func begin(group: OpaquePointer?, seconds: Double, probe: JSExecutionTerminationProbe) -> Bool {
        guard let setLimit, let group else { return false }
        let box = Unmanaged.passUnretained(probe).toOpaque()
        setLimit(group, seconds, { _, context in
            if let context {
                Unmanaged<JSExecutionTerminationProbe>.fromOpaque(context).takeUnretainedValue().markTerminated()
            }
            return true
        }, box)
        return true
    }

    static func end(group: OpaquePointer?) {
        guard let clearLimit, let group else { return }
        clearLimit(group)
    }
}

/// 轻量级 JS 插件沙箱运行时（基于 macOS 原生 JavaScriptCore）：
/// 每个插件独享独立 JSContext，按 manifest 声明权限严格拦截 Bridge 调用，支持后台队列执行与超时熔断。
@MainActor
public final class JSPluginRuntime {
    public let manifest: OneBoardPluginManifest
    public private(set) var registeredCommands: [OneBoardPluginCommandManifest] = []
    public private(set) var isFaulted = false
    public var executionTimeout: TimeInterval

    private let permissions: Set<OneBoardPluginPermission>
    private let userDefaults: UserDefaults
    private let hostBridge: OneBoardPluginHostBridge
    private let onLog: @MainActor @Sendable (OneBoardPluginLogEntry) -> Void
    private let workerQueue: DispatchQueue
    private var context: JSContext?
    private var commandHandlers: [String: JSValue] = [:]

    public init(
        manifest: OneBoardPluginManifest,
        userDefaults: UserDefaults = .standard,
        hostBridge: OneBoardPluginHostBridge = OneBoardPluginHostBridge(),
        executionTimeout: TimeInterval = 3.0,
        onLog: @escaping @MainActor @Sendable (OneBoardPluginLogEntry) -> Void = { _ in }
    ) {
        self.manifest = manifest
        self.permissions = Set(manifest.permissions)
        self.userDefaults = userDefaults
        self.hostBridge = hostBridge
        self.executionTimeout = executionTimeout
        self.onLog = onLog
        self.workerQueue = DispatchQueue(label: "com.oneboard.plugin.js.\(manifest.id)", qos: .userInitiated)
    }

    private nonisolated static func runOnMain<T: Sendable>(_ work: @MainActor @Sendable () -> T) -> T {
        if Thread.isMainThread {
            return MainActor.assumeIsolated(work)
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated(work)
        }
    }

    private nonisolated static func emitLogAsync(
        pluginID: String,
        level: String,
        message: String,
        onLog: @escaping @MainActor @Sendable (OneBoardPluginLogEntry) -> Void
    ) {
        let entry = OneBoardPluginLogEntry(pluginID: pluginID, level: level, message: message)
        if Thread.isMainThread {
            MainActor.assumeIsolated { onLog(entry) }
        } else {
            Task { @MainActor in onLog(entry) }
        }
    }

    public func loadScript(_ source: String) throws {
        dispose()
        isFaulted = false
        guard let vm = JSVirtualMachine(), let ctx = JSContext(virtualMachine: vm) else {
            throw OneBoardPluginValidationError.scriptError("Failed to create JSContext")
        }

        var capturedError: String?
        let pluginID = manifest.id
        let permissions = self.permissions
        let kvDefaults = UncheckedJSBox(value: self.userDefaults)
        let logHandler = self.onLog
        let readClipboard = self.hostBridge.readClipboard
        let writeClipboard = self.hostBridge.writeClipboard
        let sendNotification = self.hostBridge.sendNotification

        ctx.exceptionHandler = { _, exception in
            let message = exception?.toString() ?? "Unknown JS exception"
            capturedError = message
            Self.emitLogAsync(pluginID: pluginID, level: "error", message: message, onLog: logHandler)
        }

        let config = Storage(pluginID, configuration: true)

        let configGetBlock: @convention(block) (String) -> String? = { key in
            kvDefaults.value.string(forKey: config.key(key))
        }

        let configSetBlock: @convention(block) (String, String) -> Void = { key, value in
            kvDefaults.value.set(value, forKey: config.key(key))
        }

        let kv = Storage(pluginID, configuration: false)

        let logBlock: @convention(block) (String, String) -> Void = { level, message in
            Self.emitLogAsync(pluginID: pluginID, level: level, message: message, onLog: logHandler)
        }

        let kvGetBlock: @convention(block) (String) -> String? = { key in
            kvDefaults.value.string(forKey: kv.key(key))
        }

        let kvSetBlock: @convention(block) (String, String) -> Void = { key, value in
            kvDefaults.value.set(value, forKey: kv.key(key))
        }

        let kvRemoveBlock: @convention(block) (String) -> Void = { key in
            kvDefaults.value.removeObject(forKey: kv.key(key))
        }

        let clipboardReadBlock: @convention(block) () -> String = {
            guard permissions.contains(.clipboardRead) else {
                Self.emitLogAsync(pluginID: pluginID, level: "warn", message: "Permission denied: clipboard.read", onLog: logHandler)
                JSContext.current()?.exception = JSValue(newErrorFromMessage: "Permission denied: clipboard.read", in: JSContext.current())
                return ""
            }
            return Self.runOnMain { readClipboard() }
        }

        let clipboardWriteBlock: @convention(block) (String) -> Bool = { text in
            guard permissions.contains(.clipboardWrite) else {
                Self.emitLogAsync(pluginID: pluginID, level: "warn", message: "Permission denied: clipboard.write", onLog: logHandler)
                JSContext.current()?.exception = JSValue(newErrorFromMessage: "Permission denied: clipboard.write", in: JSContext.current())
                return false
            }
            Self.runOnMain { writeClipboard(text) }
            return true
        }

        let notifyBlock: @convention(block) (String, String) -> Bool = { title, body in
            guard permissions.contains(.notifications) else {
                Self.emitLogAsync(pluginID: pluginID, level: "warn", message: "Permission denied: notifications", onLog: logHandler)
                JSContext.current()?.exception = JSValue(newErrorFromMessage: "Permission denied: notifications", in: JSContext.current())
                return false
            }
            Self.runOnMain { sendNotification(title, body) }
            return true
        }

        let registerCommandBlock: @convention(block) (String, String, JSValue) -> Void = { [weak self] cmdID, title, handler in
            MainActor.assumeIsolated {
                guard let self, !cmdID.isEmpty, handler.isObject else { return }
                self.commandHandlers[cmdID] = handler
                if !self.registeredCommands.contains(where: { $0.id == cmdID }) {
                    self.registeredCommands.append(OneBoardPluginCommandManifest(id: cmdID, title: title))
                }
            }
        }

        ctx.setObject(logBlock, forKeyedSubscript: "__obLog" as NSString)
        ctx.setObject(kvGetBlock, forKeyedSubscript: "__obKVGet" as NSString)
        ctx.setObject(kvSetBlock, forKeyedSubscript: "__obKVSet" as NSString)
        ctx.setObject(kvRemoveBlock, forKeyedSubscript: "__obKVRemove" as NSString)
        ctx.setObject(configGetBlock, forKeyedSubscript: "__obConfigGet" as NSString)
        ctx.setObject(configSetBlock, forKeyedSubscript: "__obConfigSet" as NSString)
        ctx.setObject(clipboardReadBlock, forKeyedSubscript: "__obClipboardRead" as NSString)
        ctx.setObject(clipboardWriteBlock, forKeyedSubscript: "__obClipboardWrite" as NSString)
        ctx.setObject(notifyBlock, forKeyedSubscript: "__obNotify" as NSString)
        ctx.setObject(registerCommandBlock, forKeyedSubscript: "__obRegisterCommand" as NSString)

        let bootstrapJS = """
        const oneboard = Object.freeze({
            pluginID: \(Self.jsonStringLiteral(pluginID)),
            version: \(Self.jsonStringLiteral(manifest.version)),
            log: (level, msg) => __obLog(String(level || "info"), String(msg ?? "")),
            kv: Object.freeze({
                get: (k) => __obKVGet(String(k)),
                set: (k, v) => __obKVSet(String(k), String(v ?? "")),
                remove: (k) => __obKVRemove(String(k))
            }),
            config: Object.freeze({
                get: (k) => __obConfigGet(String(k)),
                set: (k, v) => __obConfigSet(String(k), String(v ?? ""))
            }),
            clipboard: Object.freeze({
                read: () => __obClipboardRead(),
                write: (text) => __obClipboardWrite(String(text ?? ""))
            }),
            notify: (title, body) => __obNotify(String(title ?? ""), String(body ?? "")),
            registerCommand: (id, title, fn) => __obRegisterCommand(String(id), String(title || id), fn)
        });
        const console = Object.freeze({
            log: (...args) => oneboard.log("info", args.map(String).join(" ")),
            warn: (...args) => oneboard.log("warn", args.map(String).join(" ")),
            error: (...args) => oneboard.log("error", args.map(String).join(" "))
        });
        """

        ctx.evaluateScript(bootstrapJS)
        ctx.evaluateScript(source)
        if let err = capturedError {
            throw OneBoardPluginValidationError.scriptError(err)
        }
        self.context = ctx
        emitLog(level: "info", message: "Loaded JS plugin \(manifest.name) v\(manifest.version)")
    }

    public func invokeCommand(_ commandID: String, input: String = "") throws -> String {
        guard !isFaulted, let ctx = context, let handler = commandHandlers[commandID] else {
            throw OneBoardPluginValidationError.commandNotFound(commandID)
        }
        var capturedError: String?
        let previousHandler = ctx.exceptionHandler
        let pluginID = manifest.id
        let logHandler = onLog
        ctx.exceptionHandler = { _, exception in
            let message = exception?.toString() ?? "Unknown JS command error"
            capturedError = message
            Self.emitLogAsync(pluginID: pluginID, level: "error", message: message, onLog: logHandler)
        }
        defer { ctx.exceptionHandler = previousHandler }

        let timeout = max(0.05, executionTimeout)
        let group = JSContextGetGroup(ctx.jsGlobalContextRef)
        let probe = JSExecutionTerminationProbe()
        let guarded = JSExecutionTimeLimit.begin(group: group, seconds: timeout, probe: probe)
        let result = handler.call(withArguments: [input])
        if guarded {
            JSExecutionTimeLimit.end(group: group)
        }
        if probe.didTerminate {
            isFaulted = true
            dispose()
            throw OneBoardPluginValidationError.executionTimedOut(timeout)
        }
        if let err = capturedError {
            throw OneBoardPluginValidationError.scriptError(err)
        }
        if let result, !result.isUndefined, !result.isNull {
            return result.toString() ?? ""
        }
        return ""
    }

    /// 在后台串行队列执行 JS 命令，避免阻塞主线程；超过 `executionTimeout` 自动熔断并标记插件为 faulted。
    public func invokeCommandAsync(_ commandID: String, input: String = "") async throws -> String {
        guard !isFaulted, let ctx = context, let handler = commandHandlers[commandID] else {
            throw OneBoardPluginValidationError.commandNotFound(commandID)
        }
        let ctxBox = UncheckedJSBox(value: ctx)
        let handlerBox = UncheckedJSBox(value: handler)
        let timeout = max(0.05, executionTimeout)
        let pluginID = manifest.id
        let logHandler = onLog
        let queue = workerQueue

        do {
            return try await withCheckedThrowingContinuation { continuation in
                let once = OnceContinuationBox<String>(continuation)
                if !JSExecutionTimeLimit.isSupported {
                    // 无 VM 看门狗时只能用延时兜底；JS 线程可能仍在执行，因此不在此处释放 context。
                    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
                        if once.resume(throwing: OneBoardPluginValidationError.executionTimedOut(timeout)) {
                            Self.emitLogAsync(
                                pluginID: pluginID,
                                level: "error",
                                message: "Execution timed out after \(String(format: "%.1f", timeout))s; plugin faulted",
                                onLog: logHandler
                            )
                        }
                    }
                }
                queue.async {
                    var capturedError: String?
                    let previousHandler = ctxBox.value.exceptionHandler
                    ctxBox.value.exceptionHandler = { _, exception in
                        let message = exception?.toString() ?? "Unknown JS command error"
                        capturedError = message
                        Self.emitLogAsync(pluginID: pluginID, level: "error", message: message, onLog: logHandler)
                    }
                    defer { ctxBox.value.exceptionHandler = previousHandler }

                    let group = JSContextGetGroup(ctxBox.value.jsGlobalContextRef)
                    let probe = JSExecutionTerminationProbe()
                    let guarded = JSExecutionTimeLimit.begin(group: group, seconds: timeout, probe: probe)
                    let result = handlerBox.value.call(withArguments: [input])
                    if guarded {
                        JSExecutionTimeLimit.end(group: group)
                    }

                    if probe.didTerminate {
                        if once.resume(throwing: OneBoardPluginValidationError.executionTimedOut(timeout)) {
                            Self.emitLogAsync(
                                pluginID: pluginID,
                                level: "error",
                                message: "Execution timed out after \(String(format: "%.1f", timeout))s; plugin faulted",
                                onLog: logHandler
                            )
                        }
                    } else if let err = capturedError {
                        _ = once.resume(throwing: OneBoardPluginValidationError.scriptError(err))
                    } else if let result, !result.isUndefined, !result.isNull {
                        _ = once.resume(returning: result.toString() ?? "")
                    } else {
                        _ = once.resume(returning: "")
                    }
                }
            }
        } catch OneBoardPluginValidationError.executionTimedOut(let sec) {
            isFaulted = true
            if JSExecutionTimeLimit.isSupported {
                // JS 已被 VM 看门狗终止，可以安全释放 JSContext。
                dispose()
            }
            throw OneBoardPluginValidationError.executionTimedOut(sec)
        }
    }

    /// 当宿主声明式设置页修改字段值时，通知 JS 全局钩子 `onConfigChanged(key, value)`（若存在）。
    public func notifyConfigChanged(key: String, value: String) {
        guard !isFaulted, let ctx = context,
              let fn = ctx.objectForKeyedSubscript("onConfigChanged"),
              fn.isObject, !fn.isUndefined, !fn.isNull else {
            return
        }
        let ctxBox = UncheckedJSBox(value: ctx)
        let fnBox = UncheckedJSBox(value: fn)
        let pluginID = manifest.id
        let logHandler = onLog
        workerQueue.async {
            let previousHandler = ctxBox.value.exceptionHandler
            ctxBox.value.exceptionHandler = { _, exception in
                let message = exception?.toString() ?? "Unknown JS onConfigChanged error"
                Self.emitLogAsync(pluginID: pluginID, level: "error", message: message, onLog: logHandler)
            }
            defer { ctxBox.value.exceptionHandler = previousHandler }
            _ = fnBox.value.call(withArguments: [key, value])
        }
    }

    /// 触发设置页中的按钮动作：优先匹配已注册命令，其次调用全局 `onAction(actionID)`。
    public func invokeAction(_ actionID: String) async throws -> String {
        if commandHandlers[actionID] != nil {
            return try await invokeCommandAsync(actionID, input: "")
        }
        guard !isFaulted, let ctx = context,
              let fn = ctx.objectForKeyedSubscript("onAction"),
              fn.isObject, !fn.isUndefined, !fn.isNull else {
            throw OneBoardPluginValidationError.commandNotFound(actionID)
        }
        let ctxBox = UncheckedJSBox(value: ctx)
        let fnBox = UncheckedJSBox(value: fn)
        let timeout = max(0.05, executionTimeout)
        let pluginID = manifest.id
        let logHandler = onLog
        return try await withCheckedThrowingContinuation { continuation in
            let once = OnceContinuationBox<String>(continuation)
            workerQueue.async {
                var capturedError: String?
                let previousHandler = ctxBox.value.exceptionHandler
                ctxBox.value.exceptionHandler = { _, exception in
                    let message = exception?.toString() ?? "Unknown JS onAction error"
                    capturedError = message
                    Self.emitLogAsync(pluginID: pluginID, level: "error", message: message, onLog: logHandler)
                }
                defer { ctxBox.value.exceptionHandler = previousHandler }

                let group = JSContextGetGroup(ctxBox.value.jsGlobalContextRef)
                let probe = JSExecutionTerminationProbe()
                let guarded = JSExecutionTimeLimit.begin(group: group, seconds: timeout, probe: probe)
                let result = fnBox.value.call(withArguments: [actionID])
                if guarded {
                    JSExecutionTimeLimit.end(group: group)
                }
                if probe.didTerminate {
                    _ = once.resume(throwing: OneBoardPluginValidationError.executionTimedOut(timeout))
                } else if let err = capturedError {
                    _ = once.resume(throwing: OneBoardPluginValidationError.scriptError(err))
                } else if let result, !result.isUndefined, !result.isNull {
                    _ = once.resume(returning: result.toString() ?? "")
                } else {
                    _ = once.resume(returning: "")
                }
            }
        }
    }

    public func dispose() {
        commandHandlers.removeAll()
        registeredCommands.removeAll()
        context = nil
    }

    // A key such as "plus.runs" under a.b.c must never address "runs" under a.b.c.plus.
    // Keep unambiguous legacy keys in place so previous versions still see their values.
    struct Storage: Sendable {
        let legacy: String
        let scoped: String
        let prefix: String

        init(_ id: String, configuration: Bool) {
            legacy = configuration ? "oneboard.plugin.\(id).config." : "oneboard.plugin.kv.\(id)."
            scoped = "oneboard.js.\(configuration ? "config" : "kv")/\(id)/"
            // These two historical formats could also coincide across KV and settings.
            let overlaps = configuration ? id.hasPrefix("kv.") : id.hasSuffix(".config")
            prefix = overlaps ? scoped : legacy
        }

        func key(_ name: String) -> String {
            (name.contains(".") ? scoped : prefix) + name
        }

        func owns(_ key: String) -> Bool {
            key.hasPrefix(scoped) || (key.hasPrefix(prefix) && !key.dropFirst(prefix.count).contains("."))
        }
    }

    public static func kvPrefix(for pluginID: String) -> String {
        Storage(pluginID, configuration: false).prefix
    }

    public static func configPrefix(for pluginID: String) -> String {
        Storage(pluginID, configuration: true).prefix
    }

    /// Resolve the longest existing namespace before executing any JS, including disabled plugins.
    /// A tie or a conflicting new value leaves the old entry intact.
    static func migrateLegacyStorage(for ids: Set<String>, userDefaults: UserDefaults) {
        guard !ids.isEmpty else { return }
        let spaces = ids.flatMap { [Storage($0, configuration: true), Storage($0, configuration: false)] }
            .sorted { $0.legacy.count > $1.legacy.count }
        for (key, value) in userDefaults.dictionaryRepresentation() where key.hasPrefix("oneboard.plugin.") {
            guard let value = value as? String, let space = spaces.first(where: { key.hasPrefix($0.legacy) }),
                  !space.owns(key), spaces.filter({ $0.legacy == space.legacy }).count == 1 else { continue }
            let target = space.key(String(key.dropFirst(space.legacy.count)))
            if userDefaults.object(forKey: target) == nil { userDefaults.set(value, forKey: target) }
            if userDefaults.string(forKey: target) == value { userDefaults.removeObject(forKey: key) }
        }
    }

    public static func clearKVStorage(for pluginID: String, userDefaults: UserDefaults = .standard) {
        let kv = Storage(pluginID, configuration: false)
        let config = Storage(pluginID, configuration: true)
        for key in userDefaults.dictionaryRepresentation().keys where kv.owns(key) || config.owns(key) {
            userDefaults.removeObject(forKey: key)
        }
    }

    private func emitLog(level: String, message: String) {
        onLog(OneBoardPluginLogEntry(pluginID: manifest.id, level: level, message: message))
    }

    private static func jsonStringLiteral(_ value: String) -> String {
        if let data = try? JSONEncoder().encode(value),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "\"\""
    }
}

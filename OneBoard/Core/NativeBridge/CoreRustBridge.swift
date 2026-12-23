import Darwin
import Foundation

/// Phase 1 macOS 先行合流桥接层：通过动态加载 `liboneboard_ffi.dylib` 调用 `CoreRust` 共享领域内核。
/// 支持按环境变量 `ONEBOARD_CORE_RUST_DYLIB`、应用包 `Contents/Frameworks/` 与本地开发产物路径自动发现；
/// 所有由 Rust 堆分配的输出缓冲均在拷贝为 Swift 值类型后立即调用 `oneboard_ffi_free_bytes` 释放，杜绝跨边界泄漏。
public final class CoreRustBridge: @unchecked Sendable {
    public struct RedactionResult: Codable, Equatable, Sendable {
        public let output: String
        public let hitCount: Int
        public let categoryCounts: [String: Int]
    }

    public enum BridgeError: LocalizedError, Equatable, Sendable {
        case libraryUnavailable
        case symbolMissing(String)
        case rustError(Int32)
        case invalidUTF8

        public var errorDescription: String? {
            switch self {
            case .libraryUnavailable:
                return "liboneboard_ffi.dylib is unavailable"
            case .symbolMissing(let name):
                return "Missing C-ABI symbol in liboneboard_ffi.dylib: \(name)"
            case .rustError(let code):
                return "CoreRust FFI returned error code \(code)"
            case .invalidUTF8:
                return "CoreRust FFI returned invalid UTF-8 output"
            }
        }
    }

    public static let shared = CoreRustBridge()

    public static let redactFlagPhoneAndEmail: UInt32 = 1 << 0
    public static let redactFlagSecretsAndTokens: UInt32 = 1 << 1
    public static let redactFlagIPAddresses: UInt32 = 1 << 2
    public static let redactFlagIDCards: UInt32 = 1 << 3
    public static let redactFlagAll: UInt32 =
        redactFlagPhoneAndEmail | redactFlagSecretsAndTokens | redactFlagIPAddresses | redactFlagIDCards

    private typealias FnAbiVersion = @convention(c) () -> UInt32
    private typealias FnPluginApiVersion = @convention(c) () -> UInt32
    private typealias FnValidateManifest = @convention(c) (UnsafePointer<UInt8>?, Int) -> Int32
    private typealias FnHashBytes = @convention(c) (UnsafePointer<UInt8>?, Int) -> UInt64
    private typealias FnFormatJson = @convention(c) (
        UnsafePointer<UInt8>?, Int, Bool,
        UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?, UnsafeMutablePointer<Int>?
    ) -> Int32
    private typealias FnRedactText = @convention(c) (
        UnsafePointer<UInt8>?, Int, UInt32,
        UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?, UnsafeMutablePointer<Int>?
    ) -> Int32
    private typealias FnBytesTransform = @convention(c) (
        UnsafePointer<UInt8>?, Int,
        UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?, UnsafeMutablePointer<Int>?
    ) -> Int32
    private typealias FnScoreSearch = @convention(c) (
        UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int
    ) -> Int32
    private typealias FnObbackupCrypto = @convention(c) (
        UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int,
        UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?, UnsafeMutablePointer<Int>?
    ) -> Int32
    private typealias FnFreeBytes = @convention(c) (UnsafeMutablePointer<UInt8>?, Int) -> Void

    private let handle: UnsafeMutableRawPointer?
    public let loadedLibraryPath: String?

    private let fnAbiVersion: FnAbiVersion?
    private let fnPluginApiVersion: FnPluginApiVersion?
    private let fnValidateManifest: FnValidateManifest?
    private let fnHashBytes: FnHashBytes?
    private let fnFormatJson: FnFormatJson?
    private let fnFormatXml: FnFormatJson?
    private let fnRedactText: FnRedactText?
    private let fnAutomation: FnBytesTransform?
    private let fnToMarkdownTable: FnBytesTransform?
    private let fnScoreSearch: FnScoreSearch?
    private let fnEncryptObbackup: FnObbackupCrypto?
    private let fnDecryptObbackup: FnObbackupCrypto?
    private let fnFreeBytes: FnFreeBytes?

    public var isAvailable: Bool {
        handle != nil && fnFreeBytes != nil
    }

    public convenience init(explicitLibraryPath: String? = nil) {
        self.init(candidates: Self.candidateLibraryPaths(explicitLibraryPath: explicitLibraryPath))
    }

    // 工具路由只使用同团队签名、随宿主分发的内核，禁止回退到环境变量或工作目录。
    static func bundledAutomation() throws -> CoreRustBridge {
        guard let team = OneBoardNativeCodeSignatureVerifier.currentHostTeamID(),
              let url = Bundle.main.privateFrameworksURL?.appendingPathComponent("OneBoardAutomation.dylib"),
              url.resolvingSymlinksInPath() == url.standardizedFileURL else { throw BridgeError.libraryUnavailable }
        try OneBoardNativeCodeSignatureVerifier.verifyCodeSignature(at: url, expectedTeamID: team)
        return CoreRustBridge(candidates: [url.path])
    }

    private init(candidates: [String]) {
        var openedHandle: UnsafeMutableRawPointer?
        var resolvedPath: String?

        for path in candidates where FileManager.default.fileExists(atPath: path) {
            if let h = dlopen(path, RTLD_NOW | RTLD_LOCAL) {
                openedHandle = h
                resolvedPath = path
                break
            }
        }

        self.handle = openedHandle
        self.loadedLibraryPath = resolvedPath

        func load<T>(_ name: String, as type: T.Type) -> T? {
            guard let h = openedHandle, let sym = dlsym(h, name) else { return nil }
            return unsafeBitCast(sym, to: type)
        }

        self.fnAbiVersion = load("oneboard_ffi_abi_version", as: FnAbiVersion.self)
        self.fnPluginApiVersion = load("oneboard_ffi_plugin_api_version", as: FnPluginApiVersion.self)
        self.fnValidateManifest = load("oneboard_ffi_validate_manifest_json", as: FnValidateManifest.self)
        self.fnHashBytes = load("oneboard_ffi_hash_bytes", as: FnHashBytes.self)
        self.fnFormatJson = load("oneboard_ffi_format_json", as: FnFormatJson.self)
        self.fnFormatXml = load("oneboard_ffi_format_xml", as: FnFormatJson.self)
        self.fnRedactText = load("oneboard_ffi_redact_text", as: FnRedactText.self)
        self.fnAutomation = load("oneboard_ffi_automation", as: FnBytesTransform.self)
        self.fnToMarkdownTable = load("oneboard_ffi_to_markdown_table", as: FnBytesTransform.self)
        self.fnScoreSearch = load("oneboard_ffi_score_search", as: FnScoreSearch.self)
        self.fnEncryptObbackup = load("oneboard_ffi_encrypt_obbackup", as: FnObbackupCrypto.self)
        self.fnDecryptObbackup = load("oneboard_ffi_decrypt_obbackup", as: FnObbackupCrypto.self)
        self.fnFreeBytes = load("oneboard_ffi_free_bytes", as: FnFreeBytes.self)
    }

    deinit {
        if let h = handle {
            dlclose(h)
        }
    }

    private static func candidateLibraryPaths(explicitLibraryPath: String?) -> [String] {
        var paths: [String] = []
        if let explicitLibraryPath, !explicitLibraryPath.isEmpty {
            paths.append(explicitLibraryPath)
        }
        if let envPath = ProcessInfo.processInfo.environment["ONEBOARD_CORE_RUST_DYLIB"], !envPath.isEmpty {
            paths.append(envPath)
        }
        if let frameworksPath = Bundle.main.privateFrameworksPath {
            paths.append((frameworksPath as NSString).appendingPathComponent("liboneboard_ffi.dylib"))
        }
        let cwd = FileManager.default.currentDirectoryPath
        paths.append((cwd as NSString).appendingPathComponent("CoreRust/target/release/liboneboard_ffi.dylib"))
        paths.append((cwd as NSString).appendingPathComponent("CoreRust/target/debug/liboneboard_ffi.dylib"))
        paths.append((cwd as NSString).appendingPathComponent("../CoreRust/target/release/liboneboard_ffi.dylib"))
        paths.append((cwd as NSString).appendingPathComponent("../CoreRust/target/debug/liboneboard_ffi.dylib"))
        return paths
    }

    public func abiVersion() throws -> UInt32 {
        guard isAvailable else { throw BridgeError.libraryUnavailable }
        guard let fn = fnAbiVersion else { throw BridgeError.symbolMissing("oneboard_ffi_abi_version") }
        return fn()
    }

    public func pluginApiVersion() throws -> UInt32 {
        guard isAvailable else { throw BridgeError.libraryUnavailable }
        guard let fn = fnPluginApiVersion else { throw BridgeError.symbolMissing("oneboard_ffi_plugin_api_version") }
        return fn()
    }

    public func validateManifestJSON(_ json: String) throws -> Int32 {
        guard isAvailable else { throw BridgeError.libraryUnavailable }
        guard let fn = fnValidateManifest else { throw BridgeError.symbolMissing("oneboard_ffi_validate_manifest_json") }
        let data = Data(json.utf8)
        return data.withUnsafeBytes { raw in
            fn(raw.bindMemory(to: UInt8.self).baseAddress, data.count)
        }
    }

    public func hashBytes(_ data: Data) throws -> UInt64 {
        guard isAvailable else { throw BridgeError.libraryUnavailable }
        guard let fn = fnHashBytes else { throw BridgeError.symbolMissing("oneboard_ffi_hash_bytes") }
        return data.withUnsafeBytes { raw in
            fn(raw.bindMemory(to: UInt8.self).baseAddress, data.count)
        }
    }

    func automation(_ data: Data) throws -> Data {
        guard let fn = fnAutomation, let freeBytes = fnFreeBytes else { throw BridgeError.libraryUnavailable }
        var outPtr: UnsafeMutablePointer<UInt8>?
        var outLen = 0
        let code = data.withUnsafeBytes { bytes in
            fn(bytes.bindMemory(to: UInt8.self).baseAddress, data.count, &outPtr, &outLen)
        }
        guard code == 0, let outPtr else { throw BridgeError.rustError(code) }
        defer { freeBytes(outPtr, outLen) }
        return Data(bytes: outPtr, count: outLen)
    }

    public func formatJSON(_ input: String, compact: Bool = false) throws -> String {
        guard isAvailable else { throw BridgeError.libraryUnavailable }
        guard let fn = fnFormatJson, let freeBytes = fnFreeBytes else {
            throw BridgeError.symbolMissing("oneboard_ffi_format_json")
        }
        let data = Data(input.utf8)
        var outPtr: UnsafeMutablePointer<UInt8>?
        var outLen: Int = 0
        let code = data.withUnsafeBytes { raw in
            fn(raw.bindMemory(to: UInt8.self).baseAddress, data.count, compact, &outPtr, &outLen)
        }
        guard code == 0 else { throw BridgeError.rustError(code) }
        defer { freeBytes(outPtr, outLen) }
        guard let outPtr else { return "" }
        let outputData = Data(bytes: outPtr, count: outLen)
        guard let text = String(data: outputData, encoding: .utf8) else { throw BridgeError.invalidUTF8 }
        return text
    }

    public func formatXML(_ input: String, compact: Bool = false) throws -> String {
        guard isAvailable else { throw BridgeError.libraryUnavailable }
        guard let fn = fnFormatXml, let freeBytes = fnFreeBytes else {
            throw BridgeError.symbolMissing("oneboard_ffi_format_xml")
        }
        let data = Data(input.utf8)
        var outPtr: UnsafeMutablePointer<UInt8>?
        var outLen: Int = 0
        let code = data.withUnsafeBytes { raw in
            fn(raw.bindMemory(to: UInt8.self).baseAddress, data.count, compact, &outPtr, &outLen)
        }
        guard code == 0 else { throw BridgeError.rustError(code) }
        defer { freeBytes(outPtr, outLen) }
        guard let outPtr else { return "" }
        let outputData = Data(bytes: outPtr, count: outLen)
        guard let text = String(data: outputData, encoding: .utf8) else { throw BridgeError.invalidUTF8 }
        return text
    }

    public func redactPrivacyText(_ input: String, maskFlags: UInt32 = redactFlagAll) throws -> RedactionResult {
        guard isAvailable else { throw BridgeError.libraryUnavailable }
        guard let fn = fnRedactText, let freeBytes = fnFreeBytes else {
            throw BridgeError.symbolMissing("oneboard_ffi_redact_text")
        }
        let data = Data(input.utf8)
        var outPtr: UnsafeMutablePointer<UInt8>?
        var outLen: Int = 0
        let code = data.withUnsafeBytes { raw in
            fn(raw.bindMemory(to: UInt8.self).baseAddress, data.count, maskFlags, &outPtr, &outLen)
        }
        guard code == 0 else { throw BridgeError.rustError(code) }
        defer { freeBytes(outPtr, outLen) }
        guard let outPtr else {
            return RedactionResult(output: "", hitCount: 0, categoryCounts: [:])
        }
        let outputData = Data(bytes: outPtr, count: outLen)
        return try JSONDecoder().decode(RedactionResult.self, from: outputData)
    }

    public func toMarkdownTable(_ input: String) throws -> String {
        guard isAvailable else { throw BridgeError.libraryUnavailable }
        guard let fn = fnToMarkdownTable, let freeBytes = fnFreeBytes else {
            throw BridgeError.symbolMissing("oneboard_ffi_to_markdown_table")
        }
        let data = Data(input.utf8)
        var outPtr: UnsafeMutablePointer<UInt8>?
        var outLen: Int = 0
        let code = data.withUnsafeBytes { raw in
            fn(raw.bindMemory(to: UInt8.self).baseAddress, data.count, &outPtr, &outLen)
        }
        guard code == 0 else { throw BridgeError.rustError(code) }
        defer { freeBytes(outPtr, outLen) }
        guard let outPtr else { return "" }
        let outputData = Data(bytes: outPtr, count: outLen)
        guard let text = String(data: outputData, encoding: .utf8) else { throw BridgeError.invalidUTF8 }
        return text
    }

    public func scoreSearch(query: String, candidate: String) throws -> Int32 {
        guard isAvailable else { throw BridgeError.libraryUnavailable }
        guard let fn = fnScoreSearch else { throw BridgeError.symbolMissing("oneboard_ffi_score_search") }
        let qData = Data(query.utf8)
        let cData = Data(candidate.utf8)
        return qData.withUnsafeBytes { qRaw in
            cData.withUnsafeBytes { cRaw in
                fn(
                    qRaw.bindMemory(to: UInt8.self).baseAddress, qData.count,
                    cRaw.bindMemory(to: UInt8.self).baseAddress, cData.count
                )
            }
        }
    }

    public func encryptObbackup(_ plaintext: Data, passphrase: String) throws -> Data {
        guard isAvailable else { throw BridgeError.libraryUnavailable }
        guard let fn = fnEncryptObbackup, let freeBytes = fnFreeBytes else {
            throw BridgeError.symbolMissing("oneboard_ffi_encrypt_obbackup")
        }
        let passData = Data(passphrase.utf8)
        var outPtr: UnsafeMutablePointer<UInt8>?
        var outLen: Int = 0
        let code = plaintext.withUnsafeBytes { pRaw in
            passData.withUnsafeBytes { kRaw in
                fn(
                    pRaw.bindMemory(to: UInt8.self).baseAddress, plaintext.count,
                    kRaw.bindMemory(to: UInt8.self).baseAddress, passData.count,
                    &outPtr, &outLen
                )
            }
        }
        guard code == 0 else { throw BridgeError.rustError(code) }
        defer { freeBytes(outPtr, outLen) }
        guard let outPtr else { return Data() }
        return Data(bytes: outPtr, count: outLen)
    }

    public func decryptObbackup(_ ciphertext: Data, passphrase: String) throws -> Data {
        guard isAvailable else { throw BridgeError.libraryUnavailable }
        guard let fn = fnDecryptObbackup, let freeBytes = fnFreeBytes else {
            throw BridgeError.symbolMissing("oneboard_ffi_decrypt_obbackup")
        }
        let passData = Data(passphrase.utf8)
        var outPtr: UnsafeMutablePointer<UInt8>?
        var outLen: Int = 0
        let code = ciphertext.withUnsafeBytes { cRaw in
            passData.withUnsafeBytes { kRaw in
                fn(
                    cRaw.bindMemory(to: UInt8.self).baseAddress, ciphertext.count,
                    kRaw.bindMemory(to: UInt8.self).baseAddress, passData.count,
                    &outPtr, &outLen
                )
            }
        }
        guard code == 0 else { throw BridgeError.rustError(code) }
        defer { freeBytes(outPtr, outLen) }
        guard let outPtr else { return Data() }
        return Data(bytes: outPtr, count: outLen)
    }
}

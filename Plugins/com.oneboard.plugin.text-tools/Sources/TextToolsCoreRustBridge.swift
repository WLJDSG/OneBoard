import Darwin
import Foundation

/// 独立插件 `com.oneboard.plugin.text-tools` 的轻量 `CoreRust` 动态桥接层。
/// 优先加载随宿主或插件分发的 `liboneboard_ffi.dylib` 执行 JSON 格式化、隐私脱敏与洗表，
/// 缺失时静默返回 nil，由 Swift 存量实现无缝兜底，保证零破坏兼容。
enum TextToolsCoreRustBridge {
    struct RedactionPayload: Decodable {
        let output: String
        let hitCount: Int
        let categoryCounts: [String: Int]
    }

    private typealias FnFormatJson = @convention(c) (
        UnsafePointer<UInt8>?, Int, Bool,
        UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?, UnsafeMutablePointer<Int>?
    ) -> Int32
    private typealias FnRedactText = @convention(c) (
        UnsafePointer<UInt8>?, Int, UInt32,
        UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?, UnsafeMutablePointer<Int>?
    ) -> Int32
    private typealias FnToMarkdownTable = @convention(c) (
        UnsafePointer<UInt8>?, Int,
        UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?, UnsafeMutablePointer<Int>?
    ) -> Int32
    private typealias FnFreeBytes = @convention(c) (UnsafeMutablePointer<UInt8>?, Int) -> Void

    final class Loader: @unchecked Sendable {
        static let shared = Loader()

        private let handle: UnsafeMutableRawPointer?
        private let fnFormatJson: FnFormatJson?
        private let fnRedactText: FnRedactText?
        private let fnToMarkdownTable: FnToMarkdownTable?
        private let fnFreeBytes: FnFreeBytes?

        var isAvailable: Bool {
            handle != nil && fnFreeBytes != nil
        }

        private init() {
            #if ONEBOARD_MAC_APP_STORE
            let opened: UnsafeMutableRawPointer? = nil
            #else
            var candidates: [String] = []
            if let envPath = ProcessInfo.processInfo.environment["ONEBOARD_CORE_RUST_DYLIB"], !envPath.isEmpty {
                candidates.append(envPath)
            }
            if let frameworksPath = Bundle.main.privateFrameworksPath {
                candidates.append((frameworksPath as NSString).appendingPathComponent("liboneboard_ffi.dylib"))
            }
            let cwd = FileManager.default.currentDirectoryPath
            candidates.append((cwd as NSString).appendingPathComponent("CoreRust/target/release/liboneboard_ffi.dylib"))
            candidates.append((cwd as NSString).appendingPathComponent("CoreRust/target/debug/liboneboard_ffi.dylib"))

            var opened: UnsafeMutableRawPointer?
            for path in candidates where FileManager.default.fileExists(atPath: path) {
                if let h = dlopen(path, RTLD_NOW | RTLD_LOCAL) {
                    opened = h
                    break
                }
            }
            #endif
            self.handle = opened

            func load<T>(_ symbol: String, as type: T.Type) -> T? {
                guard let h = opened, let ptr = dlsym(h, symbol) else { return nil }
                return unsafeBitCast(ptr, to: type)
            }

            self.fnFormatJson = load("oneboard_ffi_format_json", as: FnFormatJson.self)
            self.fnRedactText = load("oneboard_ffi_redact_text", as: FnRedactText.self)
            self.fnToMarkdownTable = load("oneboard_ffi_to_markdown_table", as: FnToMarkdownTable.self)
            self.fnFreeBytes = load("oneboard_ffi_free_bytes", as: FnFreeBytes.self)
        }

        deinit {
            if let h = handle {
                dlclose(h)
            }
        }

        func formatJSON(_ input: String, compact: Bool) -> String? {
            guard isAvailable, let fn = fnFormatJson, let freeBytes = fnFreeBytes else { return nil }
            let data = Data(input.utf8)
            var outPtr: UnsafeMutablePointer<UInt8>?
            var outLen = 0
            let code = data.withUnsafeBytes { raw in
                fn(raw.bindMemory(to: UInt8.self).baseAddress, data.count, compact, &outPtr, &outLen)
            }
            guard code == 0, let outPtr else { return nil }
            defer { freeBytes(outPtr, outLen) }
            return String(data: Data(bytes: outPtr, count: outLen), encoding: .utf8)
        }

        func redact(_ input: String, maskFlags: UInt32) -> RedactionPayload? {
            guard isAvailable, let fn = fnRedactText, let freeBytes = fnFreeBytes else { return nil }
            let data = Data(input.utf8)
            var outPtr: UnsafeMutablePointer<UInt8>?
            var outLen = 0
            let code = data.withUnsafeBytes { raw in
                fn(raw.bindMemory(to: UInt8.self).baseAddress, data.count, maskFlags, &outPtr, &outLen)
            }
            guard code == 0, let outPtr else { return nil }
            defer { freeBytes(outPtr, outLen) }
            return try? JSONDecoder().decode(RedactionPayload.self, from: Data(bytes: outPtr, count: outLen))
        }

        func toMarkdownTable(_ input: String) -> String? {
            guard isAvailable, let fn = fnToMarkdownTable, let freeBytes = fnFreeBytes else { return nil }
            let data = Data(input.utf8)
            var outPtr: UnsafeMutablePointer<UInt8>?
            var outLen = 0
            let code = data.withUnsafeBytes { raw in
                fn(raw.bindMemory(to: UInt8.self).baseAddress, data.count, &outPtr, &outLen)
            }
            guard code == 0, let outPtr else { return nil }
            defer { freeBytes(outPtr, outLen) }
            return String(data: Data(bytes: outPtr, count: outLen), encoding: .utf8)
        }
    }

    static var shared: Loader { Loader.shared }
}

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
    private typealias FnBytesTransform = @convention(c) (
        UnsafePointer<UInt8>?, Int,
        UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?, UnsafeMutablePointer<Int>?
    ) -> Int32
    private typealias FnFreeBytes = @convention(c) (UnsafeMutablePointer<UInt8>?, Int) -> Void

    final class Loader: @unchecked Sendable {
        static let shared = Loader()
        static let automation = Loader(automationOnly: true)

        private let handle: UnsafeMutableRawPointer?
        private let fnFormatJson: FnFormatJson?
        private let fnFormatXml: FnFormatJson?
        private let fnRedactText: FnRedactText?
        private let fnToMarkdownTable: FnBytesTransform?
        private let fnAutomation: FnBytesTransform?
        private let fnFreeBytes: FnFreeBytes?

        var isAvailable: Bool {
            handle != nil && fnFreeBytes != nil
        }

        private init(automationOnly: Bool = false) {
            var candidates: [String] = []
            if automationOnly {
                if let frameworks = Bundle.main.privateFrameworksURL {
                    candidates.append(frameworks.appendingPathComponent("OneBoardAutomation.dylib").path)
                }
            } else {
                if let envPath = ProcessInfo.processInfo.environment["ONEBOARD_CORE_RUST_DYLIB"], !envPath.isEmpty {
                    candidates.append(envPath)
                }
                if let frameworksPath = Bundle.main.privateFrameworksPath {
                    candidates.append((frameworksPath as NSString).appendingPathComponent("liboneboard_ffi.dylib"))
                }
                let cwd = FileManager.default.currentDirectoryPath
                candidates.append((cwd as NSString).appendingPathComponent("CoreRust/target/release/liboneboard_ffi.dylib"))
                candidates.append((cwd as NSString).appendingPathComponent("CoreRust/target/debug/liboneboard_ffi.dylib"))
            }

            var opened: UnsafeMutableRawPointer?
            for path in candidates where FileManager.default.fileExists(atPath: path) {
                if let h = dlopen(path, RTLD_NOW | RTLD_LOCAL) {
                    opened = h
                    break
                }
            }
            self.handle = opened

            func load<T>(_ symbol: String, as type: T.Type) -> T? {
                guard let h = opened, let ptr = dlsym(h, symbol) else { return nil }
                return unsafeBitCast(ptr, to: type)
            }

            self.fnFormatJson = load("oneboard_ffi_format_json", as: FnFormatJson.self)
            self.fnFormatXml = load("oneboard_ffi_format_xml", as: FnFormatJson.self)
            self.fnRedactText = load("oneboard_ffi_redact_text", as: FnRedactText.self)
            self.fnToMarkdownTable = load("oneboard_ffi_to_markdown_table", as: FnBytesTransform.self)
            self.fnAutomation = load("oneboard_ffi_automation", as: FnBytesTransform.self)
            self.fnFreeBytes = load("oneboard_ffi_free_bytes", as: FnFreeBytes.self)
        }

        deinit {
            if let h = handle {
                dlclose(h)
            }
        }

        /// 自动化与旧界面的回退策略分开。只使用宿主已核验的契约库，错误只含行列。
        func formatForAutomation(text: String, compact: Bool) throws -> String {
            guard let fn = fnAutomation, let free = fnFreeBytes else { throw PluginAutomationError.denied }
            let command: [String: Any] = ["op": "format", "name": "oneboard_text_format_json",
                                          "value": ["text": text, "compact": compact] as [String: Any]]
            let data = try JSONSerialization.data(withJSONObject: command, options: .withoutEscapingSlashes)
            var output: UnsafeMutablePointer<UInt8>?
            var length = 0
            let code = data.withUnsafeBytes { bytes in
                fn(bytes.bindMemory(to: UInt8.self).baseAddress, data.count, &output, &length)
            }
            guard code == 0, let output else { throw PluginAutomationError.invalidInput }
            defer { free(output, length) }
            guard length <= 256 * 1024 else { throw PluginAutomationError.invalidInput }
            return String(decoding: UnsafeBufferPointer(start: output, count: length), as: UTF8.self)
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

        func formatXML(_ input: String, compact: Bool) -> String? {
            guard isAvailable, let fn = fnFormatXml, let freeBytes = fnFreeBytes else { return nil }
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

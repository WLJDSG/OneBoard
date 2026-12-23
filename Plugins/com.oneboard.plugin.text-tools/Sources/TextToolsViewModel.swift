import AppKit
import SwiftUI
import Combine

@MainActor
final class TextToolsViewModel: ObservableObject {
    @Published var tool: TextTool {
        didSet {
            guard oldValue != tool else { return }
            drafts[oldValue] = snapshot
            invalidate()
            restore(drafts[tool] ?? Draft())
            imageGeneration += 1
            loadingImages = false
            selectionChanged?(tool)
        }
    }
    @Published var input: String { didSet { invalidate() } }
    @Published var images: [AIImageAttachment] = [] { didSet { invalidate() } }
    @Published var loadingImages = false
    private var imageGeneration = 0
    @Published var output = ""
    @Published var error: String?
    @Published var errorRange: NSRange?
    @Published var busy = false
    @Published var providerID: String { didSet { invalidate() } }
    @Published var unit = TimestampUnit.seconds { didSet { invalidate() } }
    @Published var useUTC = false { didSet { invalidate() } }
    @Published var cryptoOperation = CryptoOperation.urlEncode {
        didSet {
            invalidate()
            if cryptoOperation == .md5 && oldValue != .md5 { cryptoOptions.md5Output = .all }
            cryptoOptions.inputFormat = cryptoOperation.decrypts ? .base64 : .utf8
            cryptoOptions.outputFormat = cryptoOperation.decrypts ? .utf8 : cryptoOperation.isHash || cryptoOperation.rawValue.hasPrefix("HMAC") ? .hex : .base64
        }
    }
    @Published var cryptoOptions = CryptoOptions() { didSet { invalidate() } }
    @Published var keyBits = 256
    @Published var rsaBits = 2048
    @Published var jwtMode = JWTMode.decode { didSet { invalidate() } }
    @Published var jwtKeyFormat = BinaryFormat.utf8 { didSet { invalidate() } }
    @Published var jwtAlgorithm = JWTAlgorithm.hs256 { didSet { invalidate() } }
    @Published var key = "" { didSet { invalidate() } }
    @Published var iv = "" { didSet { invalidate() } }
    @Published var addresses: [LocalIPAddress] = []
    @Published var publicIP: PublicIPInfo?
    @Published var networkError: String?
    @Published var networkBusy = false
    @Published var networkUpdatedAt: Date?
    private var networkGeneration = 0
    private var request: Task<Void, Never>?
    private var generation = 0
    private let keyStore: CryptoKeyStore
    private let keyHistoryLimit: () -> Int
    private let complete: (String, UUID?) async throws -> String
    private let completeImages: (String, [AIImageAttachment], UUID?) async throws -> String

    init(tool: TextTool = .json, input: String = "",
         keyStore: CryptoKeyStore = CryptoKeyStore(),
         keyHistoryLimit: @escaping () -> Int = { CryptoKeyStore.retentionLimit() },
         completeImages: @escaping (String, [AIImageAttachment], UUID?) async throws -> String = { prompt, images, id in
             let payload = images.map { AIImagePayload(id: $0.id, name: $0.name, data: $0.data, mimeType: $0.mimeType) }
             return try await OneBoardModuleHooks.completeWithTranslationService(id, prompt, payload)
         },
         complete: @escaping (String, UUID?) async throws -> String = { prompt, id in
             try await OneBoardModuleHooks.completeWithTranslationService(id, prompt, [])
         }) {
        self.keyStore = keyStore
        self.keyHistoryLimit = keyHistoryLimit
        self.tool = tool
        self.input = input
        self.providerID = UserDefaults.standard.string(forKey: "textTools.aiProviderID") ?? UserDefaults.standard.string(forKey: OneBoardModuleHooks.configuredAIModelSelectionKey) ?? ""
        self.complete = complete
        self.completeImages = completeImages
    }

    // 每个工具独立保留内存草稿；切换仍取消旧请求，防止迟到结果覆盖当前内容。
    var selectionChanged: ((TextTool) -> Void)?
    private var drafts: [TextTool: Draft] = [:]
    private var restoring = false
    private struct Draft {
        var input: String = ""
        var key: String = ""
        var iv: String = ""
        var output: String = ""
        var error: String? = nil
        var errorRange: NSRange? = nil
        var images: [AIImageAttachment] = []
        var cryptoOptions: CryptoOptions = CryptoOptions()
        var cryptoOperation: CryptoOperation = .urlEncode
        var unit: TimestampUnit = .seconds
        var useUTC: Bool = false
        var jwtMode: JWTMode = .decode
        var jwtKeyFormat: BinaryFormat = .utf8
        var jwtAlgorithm: JWTAlgorithm = .hs256
        var keyBits: Int = 256
        var rsaBits: Int = 2048
    }
    private var snapshot: Draft {
        Draft(input: input, key: key, iv: iv, output: output, error: error, errorRange: errorRange, images: images, cryptoOptions: cryptoOptions, cryptoOperation: cryptoOperation, unit: unit, useUTC: useUTC, jwtMode: jwtMode, jwtKeyFormat: jwtKeyFormat, jwtAlgorithm: jwtAlgorithm, keyBits: keyBits, rsaBits: rsaBits)
    }
    private func restore(_ draft: Draft) {
        restoring = true
        input = draft.input
        key = draft.key
        iv = draft.iv
        images = draft.images
        cryptoOperation = draft.cryptoOperation
        unit = draft.unit
        useUTC = draft.useUTC
        jwtMode = draft.jwtMode
        jwtKeyFormat = draft.jwtKeyFormat
        jwtAlgorithm = draft.jwtAlgorithm
        keyBits = draft.keyBits
        rsaBits = draft.rsaBits
        cryptoOptions = draft.cryptoOptions
        output = draft.output
        error = draft.error
        errorRange = draft.errorRange
        restoring = false
    }

    private var preservingCryptoResult = false

    func invalidate(clearOutput: Bool = true) {
        guard !restoring else { return }
        generation += 1
        request?.cancel()
        request = nil
        busy = false
        if clearOutput && !preservingCryptoResult { output = "" }
        error = nil
        errorRange = nil
    }

    var cryptoAlgorithm: CryptoAlgorithm { CryptoAlgorithm.containing(cryptoOperation) }
    var canReverseEncoding: Bool { tool == .crypto && cryptoOperation.isEncoding && !output.isEmpty && !busy }

    func runCrypto(_ operation: CryptoOperation) {
        guard tool == .crypto, !busy, !input.isEmpty else { return }
        preservingCryptoResult = true
        defer { preservingCryptoResult = false }
        if cryptoOperation != operation {
            let previous = cryptoOptions
            let sameAlgorithm = cryptoAlgorithm.id == CryptoAlgorithm.containing(operation).id
            cryptoOperation = operation
            if sameAlgorithm {
                cryptoOptions = previous
                if cryptoAlgorithm.category == .encryption {
                    cryptoOptions.inputFormat = previous.outputFormat
                    cryptoOptions.outputFormat = previous.inputFormat
                }
            }
        }
        run()
    }

    func reverseEncoding() {
        guard canReverseEncoding, let backward = cryptoAlgorithm.backward else { return }
        let next = cryptoOperation == cryptoAlgorithm.forward ? backward : cryptoAlgorithm.forward
        let result = output
        preservingCryptoResult = true
        input = result
        preservingCryptoResult = false
        runCrypto(next)
    }

    func run() {
        guard !loadingImages else { return }
        invalidate(clearOutput: tool != .crypto)
        let token = generation
        let tool = tool, text = input, images = images, selection = providerID, provider = UUID(uuidString: providerID)
        let unit = unit, timeZone = useUTC ? TimeZone(secondsFromGMT: 0)! : .current
        let operation = cryptoOperation
        var crypto = cryptoOptions
        crypto.key = key; crypto.iv = iv
        let options = crypto, jwtMode = jwtMode, algorithm = jwtAlgorithm, jwtKeyFormat = jwtKeyFormat
        busy = true
        request = Task { [weak self, complete, completeImages] in
            do {
                try TextToolService.validate(text)
                let result: String
                if tool.usesAI {
                    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty else { throw TextToolError(message: "请先输入待处理文本") }
                    // 模型选择是 "deepseek-model::账号::模型" 这类组合串，只有整串交给选择服务才能带上账号与模型；
                    // 拆成 UUID 会丢掉后缀，回落到翻译用的旧键并报「请先选择供应商模型」。
                    let prompt = images.isEmpty ? tool.prompt(for: text)
                        : tool.prompt(for: text) + "\n请结合附图解释报错，引用图片中可辨认的信息；看不清时说明，不猜测。"
                    if provider == nil, !selection.isEmpty {
                        guard OneBoardModuleHooks.isBuiltInAISelectionTarget(selection) else {
                            throw TextToolError(message: "所选模型已不可用，请在左上角重新选择")
                        }
                        let payload = images.map { AIImagePayload(id: $0.id, name: $0.name, data: $0.data, mimeType: $0.mimeType) }
                        result = try await OneBoardModuleHooks.completeWithSelectionService(selection, prompt, payload, false)
                    } else if images.isEmpty { result = try await complete(prompt, provider) }
                    else { result = try await completeImages(prompt, images, provider) }
                } else {
                    result = try await Task.detached(priority: .userInitiated) {
                        switch tool {
                        case .json: return try TextToolService.formatJSON(text)
                        case .xml: return try TextToolService.formatXML(text)
                        case .timestamp: return try TextToolService.convertTimestamp(text, unit: unit, timeZone: timeZone)
                        case .crypto: return try CryptoWorkbenchService.run(text, operation: operation, options: options)
                        case .jwt:
                            if jwtMode == .generate {
                                return try JWTService.generate(text, algorithm: algorithm, key: options.key, keyFormat: jwtKeyFormat)
                            }
                            return try JWTService.inspect(text, verify: jwtMode == .verify, expected: algorithm, key: options.key, keyFormat: jwtKeyFormat)
                        default: return ""
                        }
                    }.value
                }
                guard let self, !Task.isCancelled, self.generation == token else { return }
                self.output = result
                self.busy = false
            } catch {
                guard let self, !Task.isCancelled, self.generation == token else { return }
                if tool == .crypto { self.output = "" }
                self.error = error.localizedDescription
                self.errorRange = (error as? TextToolError)?.highlightRange
                self.busy = false
            }
        }
    }

    func refreshIP() async {
        networkGeneration += 1
        let token = networkGeneration
        networkBusy = true
        networkError = nil
        publicIP = nil
        networkUpdatedAt = nil
        defer { if token == networkGeneration { networkBusy = false } }
        do {
            let local = try await Task.detached { try LocalIPService.addresses() }.value
            guard token == networkGeneration, !Task.isCancelled else { return }
            addresses = local
        } catch { networkError = error.localizedDescription }
        do {
            let info = try await PublicIPService.fetch()
            guard token == networkGeneration, !Task.isCancelled else { return }
            publicIP = info
            networkUpdatedAt = Date()
        } catch {
            guard token == networkGeneration, !Task.isCancelled else { return }
            networkError = error.localizedDescription
        }
    }

    struct GeneratedKeyPair: Identifiable {
        let id = UUID()
        let privateKey: String
        let publicKey: String
        let title: String
    }
    @Published var generatedKeyPair: GeneratedKeyPair?
    @Published var generatedKeyRecord: SavedCryptoKey?
    @Published var generatedKeyWasSaved = false
    @Published var keyRecordError: String?

    private func recordGeneratedKey(_ record: SavedCryptoKey) async -> (saved: Bool, error: String?) {
        let limit = keyHistoryLimit()
        guard limit > 0 else { return (false, nil) }
        do { try await keyStore.save(record, limit: limit); return (true, nil) }
        catch { return (false, L10n.tr("密钥已生成，但记录保存失败：") + error.localizedDescription) }
    }

    func generateSymmetricKey(bytes: Int) {
        guard !busy, !cryptoOperation.asymmetric, !cryptoOperation.isHash, !cryptoOperation.isEncoding else { return }
        invalidate(clearOutput: false)
        let token = generation
        let record = SavedCryptoKey(id: UUID().uuidString, name: cryptoAlgorithm.title,
            algorithm: cryptoAlgorithm.title, privateKey: TextToolService.generateKey(bytes: bytes))
        busy = true
        request = Task { [weak self] in
            guard let self else { return }
            let recording = await self.recordGeneratedKey(record)
            guard !Task.isCancelled, self.generation == token else { return }
            self.generatedKeyWasSaved = recording.saved
            self.keyRecordError = recording.error
            self.generatedKeyRecord = record
            self.busy = false
        }
    }

    func applySavedKey(_ record: SavedCryptoKey, value: String) {
        if !record.publicKey.isEmpty {
            if record.algorithm.hasPrefix("SM2") {
                if !cryptoOperation.isSM2 { cryptoOperation = .sm2Encrypt }
            } else if !cryptoOperation.asymmetric || cryptoOperation.isSM2 { cryptoOperation = .rsaEncrypt }
        } else {
            if let algorithm = CryptoAlgorithm.all.first(where: { $0.title == record.algorithm }), cryptoAlgorithm.id != algorithm.id {
                cryptoOperation = algorithm.forward
            }
            cryptoOptions.keyFormat = .base64
        }
        key = value
    }


    func generateKeyPair() {
        guard !busy, cryptoOperation.asymmetric else { return }
        invalidate(clearOutput: false)
        let token = generation, sm2 = cryptoOperation.isSM2, bits = rsaBits
        busy = true
        request = Task { [weak self] in
            do {
                let pair = try await Task.detached { try OpenSSLCrypto.keypair(sm2: sm2, bits: bits) }.value
                guard let self, !Task.isCancelled, self.generation == token else { return }
                let generated = GeneratedKeyPair(privateKey: pair.privateKey, publicKey: pair.publicKey, title: sm2 ? "SM2" : "RSA · \(bits)")
                let record = SavedCryptoKey(id: generated.id.uuidString, name: generated.title, algorithm: generated.title, publicKey: generated.publicKey, privateKey: generated.privateKey)
                let recording = await self.recordGeneratedKey(record)
                guard !Task.isCancelled, self.generation == token else { return }
                self.generatedKeyWasSaved = recording.saved
                self.keyRecordError = recording.error
                self.generatedKeyPair = generated
                self.generatedKeyRecord = record
                self.busy = false
            } catch {
                guard let self, !Task.isCancelled, self.generation == token else { return }
                self.error = error.localizedDescription; self.busy = false
            }
        }
    }

    func importImages(_ sources: [ToolImageSource], autoRun: Bool = false) {
        guard tool == .explainError, !loadingImages else { return }
        guard images.count + sources.count <= AIImageAttachment.maxCount else {
            error = "最多添加 4 张图片"; return
        }
        imageGeneration += 1
        let token = imageGeneration
        loadingImages = true
        invalidate()
        let contentToken = generation
        Task { [weak self] in
            do {
                let attachments = try await Task.detached(priority: .userInitiated) {
                    try sources.map { source in
                        switch source {
                        case .file(let url): return try AIImageAttachment.load(url: url)
                        case .data(let data): return try AIImageAttachment.prepare(data: data, name: "粘贴的图片")
                        }
                    }
                }.value
                guard let self, self.imageGeneration == token, self.tool == .explainError else { return }
                guard (self.images + attachments).reduce(0, { $0 + $1.data.count }) <= 12 * 1024 * 1024 else {
                    throw TextToolError(message: "图片总量过大，请减少图片或裁剪报错区域")
                }
                let shouldRun = autoRun && self.generation == contentToken
                self.images += attachments
                self.loadingImages = false
                if shouldRun { self.run() }
            } catch {
                guard let self, self.imageGeneration == token else { return }
                self.loadingImages = false
                self.error = error.localizedDescription
                self.errorRange = nil
            }
        }
    }

    func suspend() {
        generation += 1
        request?.cancel()
        request = nil
        busy = false
        imageGeneration += 1
        loadingImages = false
    }

    func close() {
        generatedKeyPair = nil
        generatedKeyRecord = nil
        keyRecordError = nil
        drafts.removeAll()
        imageGeneration += 1
        images = []
        invalidate()
        key = ""; iv = ""; input = ""; cryptoOptions = CryptoOptions()
    }
}

@MainActor
public final class TextToolsWindowManager: NSObject, NSWindowDelegate {
    public static let shared = TextToolsWindowManager()
    private var window: NSWindow?
    private var model: TextToolsViewModel?
    static let lastToolKey = "textTools.lastSelectedTool"
    private var shortcutGeneration = 0

    public func show(tool: TextTool? = nil, text: String = "", autoRun: Bool = false, imageSources: [ToolImageSource] = []) {
        let model: TextToolsViewModel
        let window: NSWindow
        if let existingModel = self.model, let existingWindow = self.window {
            model = existingModel
            window = existingWindow
            if let tool { model.tool = tool }
            if !text.isEmpty { model.input = text }
        } else {
            let selected = tool ?? UserDefaults.standard.string(forKey: Self.lastToolKey).flatMap(TextTool.init(rawValue:)) ?? .json
            model = TextToolsViewModel(tool: selected, input: text)
            model.selectionChanged = { UserDefaults.standard.set($0.rawValue, forKey: Self.lastToolKey) }
            window = Self.makeWindow(model: model)
            window.delegate = self
            self.model = model; self.window = window
            window.center()
        }
        UserDefaults.standard.set(model.tool.rawValue, forKey: Self.lastToolKey)
        PluginAuxiliaryWindowFocus.registerWindow(window, role: .persistent, windowID: "TextToolsWindow")
        PluginAuxiliaryWindowFocus.beginPresentation(window: window, role: .persistent, activateApp: true)
        if !imageSources.isEmpty { model.importImages(imageSources, autoRun: autoRun) }
        else if autoRun { model.run() }
    }

    public func toggleFromShortcut(tool: TextTool) async {
        if let window, window.isVisible, NSApp.isActive, window.isKeyWindow, model?.tool == tool {
            window.orderOut(nil)
            PluginAuxiliaryWindowFocus.endPresentation(window: window, restoreFocus: true)
            return
        }
        await showFromShortcut(tool: tool)
    }

    static func makeWindow(model: TextToolsViewModel) -> NSWindow {
        let window = PluginManagedWindow(contentRect: NSRect(x: 0, y: 0, width: 1160, height: 760),
                                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "OneBoard 工具箱"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.backgroundColor = NSColor.windowBackgroundColor
        window.toolbarStyle = .unifiedCompact
        window.titlebarSeparatorStyle = .none
        window.minSize = NSSize(width: 960, height: 680)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: TextToolsView(model: model))
        // 窗口尺寸由用户和 minSize 管理，不随算法参数的固有尺寸增长。
        hosting.sizingOptions = []
        window.contentView = hosting
        return window
    }

    public func showSelected(tool: TextTool) async {
        await showFromShortcut(tool: tool)
    }

    public func showFromShortcut(tool: TextTool) async {
        shortcutGeneration += 1
        let generation = shortcutGeneration
        await TextToolShortcutAction.run(tool: tool,
            hasPermission: OneBoardModuleHooks.hasAccessibilityPermission(),
            requestPermission: { OneBoardModuleHooks.promptAccessibilityPermission() },
            readText: { await OneBoardModuleHooks.readSelectedText() },
            readImages: { ToolTextEditor.Editor.imageSources(.general) },
            openImages: { if generation == self.shortcutGeneration { self.show(tool: tool, autoRun: true, imageSources: $0) } },
            open: { if generation == self.shortcutGeneration { self.show(tool: tool, text: $0, autoRun: $1) } })
    }

    func close() {
        shortcutGeneration += 1
        if let window {
            PluginAuxiliaryWindowFocus.unregisterWindow(window)
            window.close()
        }
        window = nil
        model = nil
    }

    public func windowWillClose(_ notification: Notification) {
        model?.suspend()
        if let closed = notification.object as? NSWindow {
            PluginAuxiliaryWindowFocus.endPresentation(window: closed, restoreFocus: true)
        }
    }
}

/// 先读取原应用选区，再激活工具箱，避免窗口抢走选区焦点。
@MainActor
enum TextToolShortcutAction {
    static func run(tool: TextTool, hasPermission: Bool, requestPermission: () -> Void,
                    readText: () async -> String,
                    readImages: () -> [ToolImageSource] = { [] },
                    openImages: ([ToolImageSource]) -> Void = { _ in },
                    open: (String, Bool) -> Void) async {
        if tool == .ip { open("", false); return }
        // 先保存截图引用，再读取当前选文；复制回退会恢复剪贴板。
        let images = tool == .explainError ? readImages() : []
        guard hasPermission else {
            if !images.isEmpty { openImages(images); return }
            open("", false); requestPermission(); return
        }
        let text = await readText().trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty && !images.isEmpty { openImages(images); return }
        open(text, !text.isEmpty && tool != .crypto)
    }
}

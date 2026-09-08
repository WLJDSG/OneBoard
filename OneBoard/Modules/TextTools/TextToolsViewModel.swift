import AppKit
import SwiftUI
import Combine

@MainActor
final class TextToolsViewModel: ObservableObject {
    @Published var tool: TextTool {
        didSet {
            guard oldValue != tool else { return }
            invalidate()
            input = ""
            key = ""
            iv = ""
            cryptoOptions = CryptoOptions()
            images = []
            imageGeneration += 1
            loadingImages = false
        }
    }
    @Published var input: String { didSet { invalidate() } }
    @Published var images: [AIImageAttachment] = [] { didSet { invalidate() } }
    @Published var loadingImages = false
    private var imageGeneration = 0
    @Published var output = ""
    @Published var error: String?
    @Published var busy = false
    @Published var providerID: String { didSet { invalidate() } }
    @Published var compactJSON = false { didSet { invalidate() } }
    @Published var unit = TimestampUnit.seconds { didSet { invalidate() } }
    @Published var useUTC = false { didSet { invalidate() } }
    @Published var cryptoOperation = CryptoOperation.aesEncrypt {
        didSet {
            invalidate()
            cryptoOptions.inputFormat = cryptoOperation.decrypts ? .base64 : .utf8
            cryptoOptions.outputFormat = cryptoOperation.decrypts ? .utf8 : cryptoOperation.isHash || cryptoOperation.rawValue.hasPrefix("HMAC") ? .hex : .base64
        }
    }
    @Published var cryptoOptions = CryptoOptions() { didSet { invalidate() } }
    @Published var keyBits = 256
    @Published var rsaBits = 2048
    @Published var jwtVerify = false { didSet { invalidate() } }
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
    private let complete: (String, UUID?) async throws -> String
    private let completeImages: (String, [AIImageAttachment], UUID?) async throws -> String

    init(tool: TextTool = .json, input: String = "",
         completeImages: @escaping (String, [AIImageAttachment], UUID?) async throws -> String = { prompt, images, id in
             try await ConfiguredAITranslationService(providerID: id).complete(prompt: prompt, images: images)
         },
         complete: @escaping (String, UUID?) async throws -> String = { prompt, id in
             try await ConfiguredAITranslationService(providerID: id).complete(prompt: prompt)
         }) {
        self.tool = tool
        self.input = input
        self.providerID = UserDefaults.standard.string(forKey: "textTools.aiProviderID") ?? UserDefaults.standard.string(forKey: ConfiguredAITranslationService.selectionKey) ?? ""
        self.complete = complete
        self.completeImages = completeImages
    }

    func invalidate() {
        generation += 1
        request?.cancel()
        request = nil
        busy = false
        output = ""
        error = nil
    }

    func run() {
        guard !loadingImages else { return }
        invalidate()
        let token = generation
        let tool = tool, text = input, images = images, provider = UUID(uuidString: providerID)
        let compact = compactJSON, unit = unit, timeZone = useUTC ? TimeZone(secondsFromGMT: 0)! : .current
        let operation = cryptoOperation
        var crypto = cryptoOptions
        crypto.key = key; crypto.iv = iv
        let options = crypto, verifyJWT = jwtVerify, algorithm = jwtAlgorithm
        busy = true
        request = Task { [weak self, complete, completeImages] in
            do {
                try TextToolService.validate(text)
                let result: String
                if tool.usesAI {
                    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty else { throw TextToolError(message: "请先输入待处理文本") }
                    if images.isEmpty { result = try await complete(tool.prompt(for: text), provider) }
                    else { result = try await completeImages(tool.prompt(for: text) + "\n请结合附图解释报错，引用图片中可辨认的信息；看不清时说明，不猜测。", images, provider) }
                } else {
                    result = try await Task.detached(priority: .userInitiated) {
                        switch tool {
                        case .json: return try TextToolService.formatJSON(text, compact: compact)
                        case .timestamp: return try TextToolService.convertTimestamp(text, unit: unit, timeZone: timeZone)
                        case .crypto: return try CryptoWorkbenchService.run(text, operation: operation, options: options)
                        case .jwt: return try JWTService.inspect(text, verify: verifyJWT, expected: algorithm, key: options.key, keyFormat: options.keyFormat)
                        default: return ""
                        }
                    }.value
                }
                guard let self, !Task.isCancelled, self.generation == token else { return }
                self.output = result
                self.busy = false
            } catch {
                guard let self, !Task.isCancelled, self.generation == token else { return }
                self.error = error.localizedDescription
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

    func generateKeyPair() {
        invalidate()
        let token = generation, sm2 = cryptoOperation.isSM2, bits = rsaBits
        busy = true
        request = Task { [weak self] in
            do {
                let pair = try await Task.detached { try OpenSSLCrypto.keypair(sm2: sm2, bits: bits) }.value
                guard let self, !Task.isCancelled, self.generation == token else { return }
                self.key = (self.cryptoOperation.decrypts || self.cryptoOperation.signs) ? pair.privateKey : pair.publicKey
                self.output = pair.publicKey + "\n" + pair.privateKey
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
            }
        }
    }

    func close() {
        imageGeneration += 1
        images = []
        invalidate()
        key = ""; iv = ""; input = ""; cryptoOptions = CryptoOptions()
    }
}

@MainActor
final class TextToolsWindowManager: NSObject, NSWindowDelegate {
    static let shared = TextToolsWindowManager()
    private var window: NSWindow?
    private var model: TextToolsViewModel?

    func show(tool: TextTool = .json, text: String = "", autoRun: Bool = false, imageSources: [ToolImageSource] = []) {
        window?.close()
        let model = TextToolsViewModel(tool: tool, input: text)
        let window = Self.makeWindow(model: model)
        window.delegate = self
        self.model = model; self.window = window
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if !imageSources.isEmpty { model.importImages(imageSources, autoRun: autoRun) }
        else if autoRun { model.run() }
    }

    static func makeWindow(model: TextToolsViewModel) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1160, height: 760),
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
        window.contentView = NSHostingView(rootView: TextToolsView(model: model))
        return window
    }

    func showSelected(tool: TextTool) async {
        await showFromShortcut(tool: tool)
    }

    func showFromShortcut(tool: TextTool) async {
        await TextToolShortcutAction.run(tool: tool,

            hasPermission: PermissionManager.shared.hasAccessibilityPermission,
            requestPermission: { PermissionManager.shared.promptAccessibilityPermission() },
            readText: { await SelectedTextReader.readSelectedText() },
            readImages: { ToolTextEditor.Editor.imageSources(.general) },
            openImages: { self.show(tool: tool, autoRun: true, imageSources: $0) },
            open: { self.show(tool: tool, text: $0, autoRun: $1) })
    }

    func windowWillClose(_ notification: Notification) {
        model?.close(); model = nil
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
        if tool == .explainError {
            let images = readImages()
            if !images.isEmpty { openImages(images); return }
        }
        guard hasPermission else { open("", false); requestPermission(); return }
        let text = await readText().trimmingCharacters(in: .whitespacesAndNewlines)
        open(text, !text.isEmpty && tool != .crypto)
    }
}

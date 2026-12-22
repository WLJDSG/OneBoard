import AppKit
import CoreImage
import Darwin
import Foundation
import Network
import Security
import UniformTypeIdentifiers

struct LanDropInterface: Identifiable, Equatable, Sendable {
    var id: String { "\(name)-\(ip)" }
    let name: String
    let ip: String
    let isWiFi: Bool
}

struct LanDropSharedFile: Identifiable, Equatable, Sendable {
    let id: String
    let url: URL
    let name: String
    let size: Int64
    let mimeType: String
}

enum LanDropReceivedKind: Equatable, Sendable {
    case file(URL, Int64)
    case text(String)
}

struct LanDropReceivedItem: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let subtitle: String
    let kind: LanDropReceivedKind
    let receivedAt: Date
}

/// 供网络队列无阻塞读取的线程安全会话快照。
final class LanDropSessionState: @unchecked Sendable {
    private let lock = NSLock()
    var token: String = ""
    var filesByID: [String: LanDropSharedFile] = [:]
    var orderedFiles: [LanDropSharedFile] = []
    var sharedText: String?
    var receiveDirectoryURL: URL = LanDropServer.defaultReceiveDirectoryURL()
    var tempZipURLs: [URL] = []
    var remainingSeconds: Int = 300
    private var connections: [ObjectIdentifier: NWConnection] = [:]

    func registerConnection(_ connection: NWConnection, sessionToken: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !token.isEmpty, token == sessionToken else { return false }
        connections[ObjectIdentifier(connection)] = connection
        return true
    }

    func unregisterConnection(_ connection: NWConnection) {
        lock.lock()
        connections.removeValue(forKey: ObjectIdentifier(connection))
        lock.unlock()
    }

    func cancelAllConnections() {
        lock.lock()
        let active = Array(connections.values)
        connections.removeAll()
        lock.unlock()
        for conn in active {
            conn.cancel()
        }
    }

    func update(
        token: String,
        files: [LanDropSharedFile],
        sharedText: String?,
        receiveDirectoryURL: URL,
        remainingSeconds: Int
    ) {
        lock.lock()
        self.token = token
        self.orderedFiles = files
        self.filesByID = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
        self.sharedText = sharedText
        self.receiveDirectoryURL = receiveDirectoryURL
        self.remainingSeconds = remainingSeconds
        lock.unlock()
    }

    func snapshot() -> (
        token: String,
        filesByID: [String: LanDropSharedFile],
        orderedFiles: [LanDropSharedFile],
        sharedText: String?,
        receiveDirectoryURL: URL,
        remainingSeconds: Int
    ) {
        lock.lock()
        defer { lock.unlock() }
        return (token, filesByID, orderedFiles, sharedText, receiveDirectoryURL, remainingSeconds)
    }

    @discardableResult
    func registerTempZip(_ url: URL, session: String? = nil) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let session, session != token || session.isEmpty { return false }
        tempZipURLs.append(url)
        return true
    }

    func drainTempZips() -> [URL] {
        lock.lock()
        let urls = tempZipURLs
        tempZipURLs.removeAll()
        lock.unlock()
        return urls
    }

    func setRemainingSeconds(_ seconds: Int) {
        lock.lock()
        remainingSeconds = seconds
        lock.unlock()
    }
}

/// 零依赖局域网扫码互传 HTTP 服务（基于 `Network.framework` 流式收发）。
@MainActor
final class LanDropServer: ObservableObject {
    static let shared = LanDropServer()

    nonisolated static let chunkSize = 256 * 1024 // 256 KB
    nonisolated static let maxHeaderBytes = 64 * 1024
    nonisolated static let maxTextBytes = 1_048_576 // 1 MB
    nonisolated static let maxUploadBytes: Int64 = 2_147_483_648 // 2 GB
    static let defaultTimeoutSeconds = 300

    @Published private(set) var isRunning = false
    @Published private(set) var port: UInt16 = 0
    @Published private(set) var token: String = ""
    @Published private(set) var interfaces: [LanDropInterface] = []
    @Published var selectedInterface: LanDropInterface?
    @Published private(set) var sharedFiles: [LanDropSharedFile] = []
    @Published private(set) var sharedText: String?
    @Published private(set) var receivedItems: [LanDropReceivedItem] = []
    @Published private(set) var remainingSeconds: Int = LanDropServer.defaultTimeoutSeconds
    @Published private(set) var activeTransfers: Int = 0
    @Published private(set) var errorMessage: String?

    var receiveDirectoryURL: URL
    var onReceiveFile: (@MainActor (URL) -> Void)?
    var onReceiveText: (@MainActor (String) -> Void)?

    let serverQueue = DispatchQueue(label: "com.oneboard.landrop.server", qos: .userInitiated)
    let sessionState = LanDropSessionState()
    private var listener: NWListener?
    private var countdownTimer: Timer?

    init(receiveDirectoryURL: URL = LanDropServer.defaultReceiveDirectoryURL()) {
        self.receiveDirectoryURL = receiveDirectoryURL
    }

    var shareURLString: String? {
        guard isRunning, port > 0, !token.isEmpty else { return nil }
        let host = selectedInterface?.ip ?? interfaces.first?.ip ?? "127.0.0.1"
        return "http://\(host):\(port)/s/\(token)"
    }

    nonisolated static var enabled: Bool {
        UserDefaults.standard.object(forKey: "lanDrop.enabled") as? Bool ?? true
    }

    func updateDestination() {
        receiveDirectoryURL = Self.defaultReceiveDirectoryURL()
        if isRunning {
            sessionState.update(token: token, files: sharedFiles, sharedText: sharedText,
                                receiveDirectoryURL: receiveDirectoryURL, remainingSeconds: remainingSeconds)
        }
    }

    nonisolated static func defaultReceiveDirectoryURL() -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        switch UserDefaults.standard.string(forKey: "lanDrop.location") {
        case "desktop": return home.appendingPathComponent("Desktop/OneBoard 互传", isDirectory: true)
        case "staging": return AppStoragePaths.stagedOutputsDir.appendingPathComponent("LanDrop-Received", isDirectory: true)
        default: return home.appendingPathComponent("Downloads/OneBoard 互传", isDirectory: true)
        }
    }

    func start(files: [URL] = [], text: String? = nil) {
        stop()
        errorMessage = nil
        guard Self.enabled else { return }
        receivedItems = []

        let discovered = Self.discoverLANInterfaces()
        interfaces = discovered
        selectedInterface = discovered.first

        let newToken = Self.generateRandomHexToken(byteCount: 16)
        token = newToken
        remainingSeconds = Self.defaultTimeoutSeconds
        activeTransfers = 0

        let preparedFiles = Self.prepareSharedFiles(from: files, registeringTempZipsTo: sessionState)
        sharedFiles = preparedFiles
        let trimmedText = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        sharedText = (trimmedText?.isEmpty == false) ? text : nil

        sessionState.update(
            token: newToken,
            files: preparedFiles,
            sharedText: sharedText,
            receiveDirectoryURL: receiveDirectoryURL,
            remainingSeconds: remainingSeconds
        )

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            #if ONEBOARD_LANDROP_TEST
            params.requiredInterfaceType = .loopback
            #endif
            let nwListener = try NWListener(using: params, on: .any)
            nwListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self, self.listener === nwListener else { return }
                    switch state {
                    case .ready:
                        self.port = nwListener.port?.rawValue ?? 0
                        self.isRunning = self.port > 0
                    case .failed(let error):
                        AppLogger.shared.error("[LanDropServer] 监听失败: \(error.localizedDescription, privacy: .public)")
                        self.errorMessage = error.localizedDescription
                        self.stop()
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }
            nwListener.newConnectionHandler = { [weak self] connection in
                guard let self, self.sessionState.registerConnection(connection, sessionToken: newToken) else {
                    connection.cancel()
                    return
                }
                self.handleNewConnection(connection)
            }
            listener = nwListener
            nwListener.start(queue: serverQueue)
            startCountdownTimer()
        } catch {
            AppLogger.shared.error("[LanDropServer] 启动 NWListener 失败: \(error.localizedDescription, privacy: .public)")
            errorMessage = error.localizedDescription
            stop()
        }
    }

    func extendFiveMinutes() {
        guard isRunning else { return }
        remainingSeconds += 300
        sessionState.setRemainingSeconds(remainingSeconds)
    }

    func appendSharedFiles(_ urls: [URL]) {
        guard isRunning, !urls.isEmpty else { return }
        let existingPaths = Set(sharedFiles.map { $0.url.path })
        let candidates = urls.filter { !existingPaths.contains($0.path) }
        let added = Self.prepareSharedFiles(from: candidates, registeringTempZipsTo: sessionState)
        guard !added.isEmpty else { return }
        sharedFiles.append(contentsOf: added)
        sessionState.update(
            token: token,
            files: sharedFiles,
            sharedText: sharedText,
            receiveDirectoryURL: receiveDirectoryURL,
            remainingSeconds: remainingSeconds
        )
    }

    func stop() {
        countdownTimer?.invalidate()
        countdownTimer = nil

        // 先同步清空 token 与会话数据，再取消 listener 和所有活跃连接，确保关闭后手机端立即失效
        sessionState.update(
            token: "",
            files: [],
            sharedText: nil,
            receiveDirectoryURL: receiveDirectoryURL,
            remainingSeconds: 0
        )

        token = ""
        remainingSeconds = 0
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        sessionState.cancelAllConnections()

        let zips = sessionState.drainTempZips()
        for zipURL in zips {
            try? FileManager.default.removeItem(at: zipURL)
        }

        isRunning = false
        port = 0
        activeTransfers = 0
        sharedFiles = []
        sharedText = nil
    }

    // MARK: - 倒计时与传输状态

    private func startCountdownTimer() {
        countdownTimer?.invalidate()
        let session = token
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning, self.token == session else { return }
                guard self.activeTransfers == 0 else { return }
                if self.remainingSeconds <= 1 {
                    self.stop()
                } else {
                    self.remainingSeconds -= 1
                    self.sessionState.setRemainingSeconds(self.remainingSeconds)
                }
            }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        countdownTimer = timer
    }

    // Network callbacks can reach the main queue after stop or a new start.
    nonisolated func inCurrentSession(_ session: String, _ update: @escaping @MainActor (LanDropServer) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !session.isEmpty, self.token == session else { return }
            update(self)
        }
    }

    func beginTransfer() {
        activeTransfers += 1
    }

    func endTransfer() {
        activeTransfers = max(0, activeTransfers - 1)
        if activeTransfers == 0 && isRunning {
            remainingSeconds = Self.defaultTimeoutSeconds
            sessionState.setRemainingSeconds(remainingSeconds)
        }
    }

    func recordReceivedFile(url: URL, size: Int64) {
        let item = LanDropReceivedItem(
            id: UUID(),
            title: url.lastPathComponent,
            subtitle: Self.formatByteCount(size),
            kind: .file(url, size),
            receivedAt: Date()
        )
        receivedItems.insert(item, at: 0)
        if let onReceiveFile {
            onReceiveFile(url)
        } else {
            FileStagingViewModel.shared.addFile(url: url)
        }
    }

    func recordReceivedText(_ text: String) {
        let preview = text.replacingOccurrences(of: "\n", with: " ")
        let item = LanDropReceivedItem(
            id: UUID(),
            title: String(preview.prefix(64)),
            subtitle: L10n.tr("已写入 Mac 剪贴板"),
            kind: .text(text),
            receivedAt: Date()
        )
        receivedItems.insert(item, at: 0)
        if let onReceiveText {
            onReceiveText(text)
        } else {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
    }
}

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
private final class LanDropSessionState: @unchecked Sendable {
    private let lock = NSLock()
    var token: String = ""
    var filesByID: [String: LanDropSharedFile] = [:]
    var orderedFiles: [LanDropSharedFile] = []
    var sharedText: String?
    var receiveDirectoryURL: URL = LanDropServer.defaultReceiveDirectoryURL()
    var tempZipURLs: [URL] = []
    var remainingSeconds: Int = 300
    private var connections: [ObjectIdentifier: NWConnection] = [:]

    func registerConnection(_ connection: NWConnection) {
        lock.lock()
        connections[ObjectIdentifier(connection)] = connection
        lock.unlock()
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

    func registerTempZip(_ url: URL) {
        lock.lock()
        tempZipURLs.append(url)
        lock.unlock()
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

    static let chunkSize = 256 * 1024 // 256 KB
    static let maxHeaderBytes = 64 * 1024
    static let maxTextBytes = 1_048_576 // 1 MB
    static let maxUploadBytes: Int64 = 2_147_483_648 // 2 GB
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

    private let serverQueue = DispatchQueue(label: "com.oneboard.landrop.server", qos: .userInitiated)
    private let sessionState = LanDropSessionState()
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

    nonisolated static func defaultReceiveDirectoryURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Downloads/OneBoard 互传", isDirectory: true)
    }

    func start(files: [URL] = [], text: String? = nil) {
        stop()
        errorMessage = nil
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
            let nwListener = try NWListener(using: params, on: .any)
            nwListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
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
                self?.handleNewConnection(connection)
            }
            nwListener.start(queue: serverQueue)
            listener = nwListener
            startCountdownTimer()
        } catch {
            AppLogger.shared.error("[LanDropServer] 启动 NWListener 失败: \(error.localizedDescription, privacy: .public)")
            errorMessage = error.localizedDescription
            isRunning = false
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
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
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

    private func beginTransfer() {
        activeTransfers += 1
    }

    private func endTransfer() {
        activeTransfers = max(0, activeTransfers - 1)
        if activeTransfers == 0 && isRunning {
            remainingSeconds = Self.defaultTimeoutSeconds
            sessionState.setRemainingSeconds(remainingSeconds)
        }
    }

    private func recordReceivedFile(url: URL, size: Int64) {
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

    private func recordReceivedText(_ text: String) {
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

    // MARK: - 连接与 HTTP 路由

    private nonisolated func handleNewConnection(_ connection: NWConnection) {
        sessionState.registerConnection(connection)

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.sessionState.unregisterConnection(connection)
            default:
                break
            }
        }
        connection.start(queue: serverQueue)
        readHTTPHeaders(on: connection, buffer: Data())
    }

    private nonisolated func readHTTPHeaders(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let error {
                AppLogger.shared.debug("[LanDropServer] 读取请求头失败: \(error.localizedDescription, privacy: .public)")
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let data { accumulated.append(data) }

            let separator = Data("\r\n\r\n".utf8)
            if let range = accumulated.range(of: separator) {
                let headerData = accumulated[..<range.lowerBound]
                let bodyRemainder = Data(accumulated[range.upperBound...])
                self.dispatchRequest(headerData: Data(headerData), bodyRemainder: bodyRemainder, on: connection)
                return
            }

            if accumulated.count > Self.maxHeaderBytes {
                self.sendSimpleResponse(status: "431 Request Header Fields Too Large", body: "Header too large", on: connection)
                return
            }

            if isComplete {
                connection.cancel()
                return
            }
            self.readHTTPHeaders(on: connection, buffer: accumulated)
        }
    }

    private nonisolated func dispatchRequest(headerData: Data, bodyRemainder: Data, on connection: NWConnection) {
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            sendSimpleResponse(status: "400 Bad Request", body: "Bad request", on: connection)
            return
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendSimpleResponse(status: "400 Bad Request", body: "Empty request", on: connection)
            return
        }

        let parts = requestLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            sendSimpleResponse(status: "400 Bad Request", body: "Invalid request line", on: connection)
            return
        }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colonIdx = line.firstIndex(of: ":") {
                let key = line[..<colonIdx].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colonIdx)...].trimmingCharacters(in: .whitespaces)
                headers[key] = value
            }
        }

        let urlComponents = URLComponents(string: rawTarget)
        let path = urlComponents?.path ?? rawTarget
        let queryItems = urlComponents?.queryItems ?? []

        let snap = sessionState.snapshot()
        guard !snap.token.isEmpty else {
            sendSimpleResponse(status: "404 Not Found", body: "Session closed", on: connection)
            return
        }

        let pagePath = "/s/\(snap.token)"
        let apiPrefix = "/api/s/\(snap.token)/"

        if method == "GET" && path == pagePath {
            let html = Self.mobileHTMLPage(token: snap.token)
            sendResponse(
                status: "200 OK",
                contentType: "text/html; charset=utf-8",
                body: Data(html.utf8),
                on: connection
            )
            return
        }

        guard path.hasPrefix(apiPrefix) else {
            sendSimpleResponse(status: "404 Not Found", body: "Not found", on: connection)
            return
        }

        let subPath = String(path.dropFirst(apiPrefix.count))

        if method == "GET" && subPath == "manifest" {
            handleManifest(snap: snap, on: connection)
        } else if method == "GET" && subPath.hasPrefix("file/") {
            let fileID = String(subPath.dropFirst("file/".count))
            guard let file = snap.filesByID[fileID] else {
                sendSimpleResponse(status: "404 Not Found", body: "File not found", on: connection)
                return
            }
            handleFileDownload(file: file, headers: headers, on: connection)
        } else if method == "GET" && subPath == "zip" {
            handleZipDownload(files: snap.orderedFiles, on: connection)
        } else if method == "POST" && subPath == "text" {
            if headers["expect"]?.lowercased().contains("100-continue") == true {
                connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
            }
            handleTextUpload(headers: headers, bodyRemainder: bodyRemainder, on: connection)
        } else if method == "POST" && subPath == "upload" {
            if headers["expect"]?.lowercased().contains("100-continue") == true {
                connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
            }
            let rawName = queryItems.first(where: { $0.name == "name" })?.value ?? "upload.bin"
            handleFileUpload(
                rawFileName: rawName,
                receiveDirectoryURL: snap.receiveDirectoryURL,
                headers: headers,
                bodyRemainder: bodyRemainder,
                on: connection
            )
        } else {
            sendSimpleResponse(status: "404 Not Found", body: "Not found", on: connection)
        }
    }

    private nonisolated func handleManifest(
        snap: (
            token: String,
            filesByID: [String: LanDropSharedFile],
            orderedFiles: [LanDropSharedFile],
            sharedText: String?,
            receiveDirectoryURL: URL,
            remainingSeconds: Int
        ),
        on connection: NWConnection
    ) {
        let filesPayload: [[String: Any]] = snap.orderedFiles.map { file in
            [
                "id": file.id,
                "name": file.name,
                "size": file.size,
                "mime": file.mimeType,
            ]
        }
        var payload: [String: Any] = [
            "files": filesPayload,
            "remainingSeconds": snap.remainingSeconds,
        ]
        if let text = snap.sharedText {
            payload["text"] = text
        }
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        sendResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: data, on: connection)
    }

    private nonisolated func handleFileDownload(
        file: LanDropSharedFile,
        headers: [String: String],
        on connection: NWConnection
    ) {
        guard let handle = try? FileHandle(forReadingFrom: file.url) else {
            sendSimpleResponse(status: "404 Not Found", body: "Cannot open file", on: connection)
            return
        }

        let totalSize = file.size
        var startOffset: Int64 = 0
        var endOffset: Int64 = max(0, totalSize - 1)
        var isPartial = false

        if totalSize > 0, let rangeHeader = headers["range"],
           let parsed = Self.parseByteRange(rangeHeader, totalSize: totalSize) {
            startOffset = parsed.lowerBound
            endOffset = parsed.upperBound
            isPartial = true
        }

        let lengthToSend: Int64 = totalSize == 0 ? 0 : (endOffset - startOffset + 1)
        let encodedName = file.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "download"
        let asciiFallback = file.name.replacingOccurrences(of: "\"", with: "_")

        var headerLines = [
            isPartial ? "HTTP/1.1 206 Partial Content" : "HTTP/1.1 200 OK",
            "Content-Type: \(file.mimeType)",
            "Content-Length: \(lengthToSend)",
            "Accept-Ranges: bytes",
            "Content-Disposition: attachment; filename=\"\(asciiFallback)\"; filename*=UTF-8''\(encodedName)",
            "Cache-Control: no-store",
            "Connection: close",
        ]
        if isPartial {
            headerLines.append("Content-Range: bytes \(startOffset)-\(endOffset)/\(totalSize)")
        }

        let headerBytes = Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)

        Task { @MainActor [weak self] in self?.beginTransfer() }

        do {
            try handle.seek(toOffset: UInt64(startOffset))
        } catch {
            try? handle.close()
            Task { @MainActor [weak self] in self?.endTransfer() }
            sendSimpleResponse(status: "500 Internal Server Error", body: "Seek error", on: connection)
            return
        }

        connection.send(content: headerBytes, completion: .contentProcessed { [weak self] error in
            if let error {
                AppLogger.shared.debug("[LanDropServer] 发送下载头失败: \(error.localizedDescription, privacy: .public)")
                try? handle.close()
                connection.cancel()
                Task { @MainActor [weak self] in self?.endTransfer() }
                return
            }
            self?.streamFileChunks(handle: handle, remainingBytes: lengthToSend, on: connection)
        })
    }

    private nonisolated func streamFileChunks(handle: FileHandle, remainingBytes: Int64, on connection: NWConnection) {
        guard remainingBytes > 0 else {
            try? handle.close()
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
                connection.cancel()
                Task { @MainActor [weak self] in self?.endTransfer() }
            })
            return
        }

        let toRead = Int(min(Int64(Self.chunkSize), remainingBytes))
        let chunk = (try? handle.read(upToCount: toRead)) ?? Data()
        if chunk.isEmpty {
            try? handle.close()
            connection.cancel()
            Task { @MainActor [weak self] in self?.endTransfer() }
            return
        }

        let nextRemaining = remainingBytes - Int64(chunk.count)
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            if error != nil {
                try? handle.close()
                connection.cancel()
                Task { @MainActor [weak self] in self?.endTransfer() }
                return
            }
            self?.streamFileChunks(handle: handle, remainingBytes: nextRemaining, on: connection)
        })
    }

    private nonisolated func handleZipDownload(files: [LanDropSharedFile], on connection: NWConnection) {
        guard !files.isEmpty else {
            sendSimpleResponse(status: "404 Not Found", body: "No files to zip", on: connection)
            return
        }

        let fm = FileManager.default
        let stagingDir = AppStoragePaths.stagedOutputsDir
        try? fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let id = UUID().uuidString.prefix(8)
        let bundleDir = stagingDir.appendingPathComponent("OneBoard-Drop-\(id)", isDirectory: true)
        let zipURL = stagingDir.appendingPathComponent("OneBoard-Drop-\(id).zip")

        do {
            try fm.createDirectory(at: bundleDir, withIntermediateDirectories: true)
            for file in files {
                let target = Self.uniqueDestinationURL(in: bundleDir, preferredName: file.name)
                try fm.copyItem(at: file.url, to: target)
            }
        } catch {
            try? fm.removeItem(at: bundleDir)
            sendSimpleResponse(status: "500 Internal Server Error", body: "Zip staging failed", on: connection)
            return
        }

        let result = ProcessRunner.run(
            executablePath: "/usr/bin/ditto",
            arguments: ["-c", "-k", "--sequesterRsrc", bundleDir.path, zipURL.path],
            timeout: 30
        )
        try? fm.removeItem(at: bundleDir)

        guard result.exitCode == 0,
              let attrs = try? fm.attributesOfItem(atPath: zipURL.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value else {
            try? fm.removeItem(at: zipURL)
            sendSimpleResponse(status: "500 Internal Server Error", body: "Zip build failed", on: connection)
            return
        }

        sessionState.registerTempZip(zipURL)
        let zipFile = LanDropSharedFile(
            id: "zip",
            url: zipURL,
            name: "OneBoard-Drop.zip",
            size: size,
            mimeType: "application/zip"
        )
        handleFileDownload(file: zipFile, headers: [:], on: connection)
    }

    private nonisolated func handleTextUpload(
        headers: [String: String],
        bodyRemainder: Data,
        on connection: NWConnection
    ) {
        guard let contentLengthStr = headers["content-length"],
              let contentLength = Int(contentLengthStr),
              contentLength >= 0 else {
            sendSimpleResponse(status: "411 Length Required", body: "Content-Length required", on: connection)
            return
        }
        guard contentLength <= Self.maxTextBytes else {
            sendSimpleResponse(status: "413 Payload Too Large", body: "Text too large", on: connection)
            return
        }

        readFixedBody(expectedLength: contentLength, accumulated: bodyRemainder, on: connection) { [weak self] data in
            guard let self else { return }
            guard let data, let text = String(data: data, encoding: .utf8) else {
                self.sendSimpleResponse(status: "400 Bad Request", body: "Invalid UTF-8", on: connection)
                return
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                self.sendSimpleResponse(status: "400 Bad Request", body: "Empty text", on: connection)
                return
            }
            Task { @MainActor [weak self] in
                self?.recordReceivedText(text)
            }
            self.sendResponse(
                status: "200 OK",
                contentType: "application/json; charset=utf-8",
                body: Data("{\"ok\":true}".utf8),
                on: connection
            )
        }
    }

    private nonisolated func readFixedBody(
        expectedLength: Int,
        accumulated: Data,
        on connection: NWConnection,
        completion: @escaping (Data?) -> Void
    ) {
        if accumulated.count >= expectedLength {
            completion(Data(accumulated.prefix(expectedLength)))
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.chunkSize) { [weak self] data, _, isComplete, error in
            if error != nil {
                completion(nil)
                return
            }
            var next = accumulated
            if let data { next.append(data) }
            if next.count >= expectedLength {
                completion(Data(next.prefix(expectedLength)))
            } else if isComplete {
                completion(nil)
            } else {
                self?.readFixedBody(expectedLength: expectedLength, accumulated: next, on: connection, completion: completion)
            }
        }
    }

    private nonisolated func handleFileUpload(
        rawFileName: String,
        receiveDirectoryURL: URL,
        headers: [String: String],
        bodyRemainder: Data,
        on connection: NWConnection
    ) {
        guard let contentLengthStr = headers["content-length"],
              let contentLength = Int64(contentLengthStr),
              contentLength > 0 else {
            sendSimpleResponse(status: "411 Length Required", body: "Content-Length required", on: connection)
            return
        }
        guard contentLength <= Self.maxUploadBytes else {
            sendSimpleResponse(status: "413 Payload Too Large", body: "File exceeds 2GB limit", on: connection)
            return
        }

        let safeName = Self.sanitizeUploadFileName(rawFileName)
        let fm = FileManager.default
        let fallbackDir = AppStoragePaths.stagedOutputsDir.appendingPathComponent("LanDrop-Received", isDirectory: true)

        var targetDir = receiveDirectoryURL
        if (try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)) == nil {
            AppLogger.shared.warning("[LanDropServer] 无法写入接收目录，回退至暂存缓存目录: \(targetDir.path, privacy: .public)")
            targetDir = fallbackDir
            do {
                try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            } catch {
                sendSimpleResponse(status: "500 Internal Server Error", body: "Cannot create directory", on: connection)
                return
            }
        }

        var destURL = Self.uniqueDestinationURL(in: targetDir, preferredName: safeName)
        if !fm.createFile(atPath: destURL.path, contents: nil) {
            targetDir = fallbackDir
            try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            destURL = Self.uniqueDestinationURL(in: targetDir, preferredName: safeName)
            guard fm.createFile(atPath: destURL.path, contents: nil) else {
                sendSimpleResponse(status: "500 Internal Server Error", body: "Cannot open destination file", on: connection)
                return
            }
        }
        guard let handle = try? FileHandle(forWritingTo: destURL) else {
            try? fm.removeItem(at: destURL)
            sendSimpleResponse(status: "500 Internal Server Error", body: "Cannot open destination file", on: connection)
            return
        }

        Task { @MainActor [weak self] in self?.beginTransfer() }

        var written: Int64 = 0
        if !bodyRemainder.isEmpty {
            let slice = bodyRemainder.prefix(Int(min(Int64(bodyRemainder.count), contentLength)))
            do {
                try handle.write(contentsOf: slice)
                written += Int64(slice.count)
            } catch {
                try? handle.close()
                try? fm.removeItem(at: destURL)
                Task { @MainActor [weak self] in self?.endTransfer() }
                sendSimpleResponse(status: "500 Internal Server Error", body: "Write failed", on: connection)
                return
            }
        }

        if written >= contentLength {
            finishUpload(handle: handle, destURL: destURL, totalBytes: written, on: connection)
        } else {
            streamUploadChunks(
                handle: handle,
                destURL: destURL,
                writtenBytes: written,
                expectedBytes: contentLength,
                on: connection
            )
        }
    }

    private nonisolated func streamUploadChunks(
        handle: FileHandle,
        destURL: URL,
        writtenBytes: Int64,
        expectedBytes: Int64,
        on connection: NWConnection
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.chunkSize) { [weak self] data, _, isComplete, error in
            guard let self else {
                try? handle.close()
                return
            }
            if error != nil {
                try? handle.close()
                try? FileManager.default.removeItem(at: destURL)
                connection.cancel()
                Task { @MainActor [weak self] in self?.endTransfer() }
                return
            }

            var totalWritten = writtenBytes
            if let data, !data.isEmpty {
                let remaining = expectedBytes - totalWritten
                let slice = data.prefix(Int(min(Int64(data.count), remaining)))
                do {
                    try handle.write(contentsOf: slice)
                    totalWritten += Int64(slice.count)
                } catch {
                    try? handle.close()
                    try? FileManager.default.removeItem(at: destURL)
                    Task { @MainActor [weak self] in self?.endTransfer() }
                    self.sendSimpleResponse(status: "500 Internal Server Error", body: "Disk write error", on: connection)
                    return
                }
            }

            if totalWritten >= expectedBytes {
                self.finishUpload(handle: handle, destURL: destURL, totalBytes: totalWritten, on: connection)
            } else if isComplete {
                try? handle.close()
                try? FileManager.default.removeItem(at: destURL)
                connection.cancel()
                Task { @MainActor [weak self] in self?.endTransfer() }
            } else {
                self.streamUploadChunks(
                    handle: handle,
                    destURL: destURL,
                    writtenBytes: totalWritten,
                    expectedBytes: expectedBytes,
                    on: connection
                )
            }
        }
    }

    private nonisolated func finishUpload(
        handle: FileHandle,
        destURL: URL,
        totalBytes: Int64,
        on connection: NWConnection
    ) {
        try? handle.close()
        Task { @MainActor [weak self] in
            self?.recordReceivedFile(url: destURL, size: totalBytes)
            self?.endTransfer()
        }
        let payload = (try? JSONSerialization.data(withJSONObject: [
            "ok": true,
            "name": destURL.lastPathComponent,
            "size": totalBytes,
        ])) ?? Data("{\"ok\":true}".utf8)
        sendResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: payload, on: connection)
    }

    private nonisolated func sendSimpleResponse(status: String, body: String, on connection: NWConnection) {
        sendResponse(status: status, contentType: "text/plain; charset=utf-8", body: Data(body.utf8), on: connection)
    }

    private nonisolated func sendResponse(status: String, contentType: String, body: Data, on connection: NWConnection) {
        let header = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
            "Connection: close",
            "",
            "",
        ].joined(separator: "\r\n")
        var packet = Data(header.utf8)
        packet.append(body)
        connection.send(content: packet, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - 纯函数工具（网络探测 / 文件名安全 / 二维码）

    nonisolated static func isAllowedInterfaceName(_ name: String) -> Bool {
        let blockedPrefixes = ["lo", "utun", "awdl", "llw", "bridge", "ipsec", "ppp", "anpi"]
        return !blockedPrefixes.contains { name.hasPrefix($0) }
    }

    nonisolated static func isPrivateLANIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ (0...255).contains($0) }) else { return false }
        if parts[0] == 10 { return true }
        if parts[0] == 192 && parts[1] == 168 { return true }
        if parts[0] == 172 && (16...31).contains(parts[1]) { return true }
        return false
    }

    nonisolated static func discoverLANInterfaces() -> [LanDropInterface] {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else { return [] }
        defer { freeifaddrs(firstAddr) }

        var found: [LanDropInterface] = []
        var seenIPs: Set<String> = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr

        while let ptr = cursor {
            defer { cursor = ptr.pointee.ifa_next }
            let flags = Int32(ptr.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_RUNNING) != 0 else { continue }
            guard let addr = ptr.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            let name = String(cString: ptr.pointee.ifa_name)
            guard isAllowedInterfaceName(name) else { continue }

            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &hostBuffer,
                socklen_t(hostBuffer.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { continue }
            let ip = String(cString: hostBuffer)
            guard isPrivateLANIPv4(ip), seenIPs.insert(ip).inserted else { continue }

            found.append(LanDropInterface(name: name, ip: ip, isWiFi: name == "en0"))
        }

        found.sort { lhs, rhs in
            if lhs.name == "en0" && rhs.name != "en0" { return true }
            if rhs.name == "en0" && lhs.name != "en0" { return false }
            let lhsEn = lhs.name.hasPrefix("en")
            let rhsEn = rhs.name.hasPrefix("en")
            if lhsEn != rhsEn { return lhsEn }
            return lhs.name < rhs.name
        }
        return found
    }

    nonisolated static func sanitizeUploadFileName(_ raw: String) -> String {
        let decoded = raw.removingPercentEncoding ?? raw
        let normalizedSlashes = decoded.replacingOccurrences(of: "\\", with: "/")
        let last = normalizedSlashes
            .split(separator: "/", omittingEmptySubsequences: true)
            .last
            .map(String.init) ?? ""
        var cleaned = last.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalid = CharacterSet(charactersIn: "/\\:\0").union(.controlCharacters)
        cleaned = cleaned.components(separatedBy: invalid).joined(separator: "_")
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            return "upload.bin"
        }
        return String(cleaned.prefix(180))
    }

    nonisolated static func parseByteRange(_ header: String, totalSize: Int64) -> ClosedRange<Int64>? {
        guard totalSize > 0 else { return nil }
        let lower = header.lowercased().trimmingCharacters(in: .whitespaces)
        guard lower.hasPrefix("bytes=") else { return nil }
        let spec = String(lower.dropFirst("bytes=".count)).split(separator: ",").first.map(String.init) ?? ""
        let bounds = spec.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard bounds.count == 2 else { return nil }

        if bounds[0].isEmpty, let suffix = Int64(bounds[1]), suffix > 0 {
            let start = max(0, totalSize - suffix)
            return start...(totalSize - 1)
        }
        guard let start = Int64(bounds[0]), start >= 0, start < totalSize else { return nil }
        if bounds[1].isEmpty {
            return start...(totalSize - 1)
        }
        guard let end = Int64(bounds[1]), end >= start else { return nil }
        return start...min(end, totalSize - 1)
    }

    nonisolated static func uniqueDestinationURL(in directory: URL, preferredName: String) -> URL {
        let fm = FileManager.default
        var candidate = directory.appendingPathComponent(preferredName)
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        let stem = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        var index = 1
        while fm.fileExists(atPath: candidate.path) {
            let nextName = ext.isEmpty ? "\(stem)-\(index)" : "\(stem)-\(index).\(ext)"
            candidate = directory.appendingPathComponent(nextName)
            index += 1
        }
        return candidate
    }

    nonisolated static func generateRandomHexToken(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func prepareSharedFiles(
        from urls: [URL],
        registeringTempZipsTo sessionState: LanDropSessionState? = nil
    ) -> [LanDropSharedFile] {
        let fm = FileManager.default
        var result: [LanDropSharedFile] = []
        for rawURL in urls {
            let url = rawURL.isFileURL ? rawURL.standardizedFileURL : URL(fileURLWithPath: rawURL.path).standardizedFileURL
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let stagingDir = AppStoragePaths.stagedOutputsDir
                try? fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
                let zipURL = stagingDir.appendingPathComponent("\(url.lastPathComponent)-\(generateRandomHexToken(byteCount: 3)).zip")
                let res = ProcessRunner.run(
                    executablePath: "/usr/bin/ditto",
                    arguments: ["-c", "-k", "--sequesterRsrc", "--keepParent", url.path, zipURL.path],
                    timeout: 30
                )
                guard res.exitCode == 0,
                      let attrs = try? fm.attributesOfItem(atPath: zipURL.path),
                      let size = (attrs[.size] as? NSNumber)?.int64Value else {
                    try? fm.removeItem(at: zipURL)
                    continue
                }
                sessionState?.registerTempZip(zipURL)
                result.append(LanDropSharedFile(
                    id: generateRandomHexToken(byteCount: 6),
                    url: zipURL,
                    name: "\(url.lastPathComponent).zip",
                    size: size,
                    mimeType: "application/zip"
                ))
            } else {
                let attrs = try? fm.attributesOfItem(atPath: url.path)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                result.append(LanDropSharedFile(
                    id: generateRandomHexToken(byteCount: 6),
                    url: url,
                    name: url.lastPathComponent,
                    size: size,
                    mimeType: mime
                ))
            }
        }
        return result
    }

    nonisolated static func formatByteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    nonisolated static func generateQRCodeImage(for string: String, dimension: CGFloat = 220) -> NSImage? {
        guard let data = string.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let outputImage = filter.outputImage else { return nil }
        let scale = max(1.0, dimension / max(outputImage.extent.width, 1.0))
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: dimension, height: dimension))
    }

    // MARK: - 内嵌单文件移动端 H5

    nonisolated static func mobileHTMLPage(token: String) -> String {
        """
        <!doctype html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,viewport-fit=cover" />
        <title>OneBoard 互传</title>
        <style>
        :root {
          color-scheme: light dark;
          --bg: #f2f2f7;
          --card: #ffffff;
          --fill: #f4f5f7;
          --ink: #111827;
          --sub: #6b7280;
          --bd: rgba(0,0,0,0.07);
          --acc: #007aff;
          --acc-soft: rgba(0,122,255,0.11);
          --ok: #34c759;
          --err: #ff3b30;
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --bg: #000000;
            --card: #1c1c1e;
            --fill: #2c2c2e;
            --ink: #f5f5f7;
            --sub: #98989f;
            --bd: rgba(255,255,255,0.10);
            --acc: #0a84ff;
            --acc-soft: rgba(10,132,255,0.16);
          }
        }
        * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
        body {
          margin: 0;
          padding: 16px 14px 32px;
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
          background: var(--bg);
          color: var(--ink);
          -webkit-font-smoothing: antialiased;
        }
        .wrap { max-width: 460px; margin: 0 auto; display: flex; flex-direction: column; gap: 14px; }
        .topbar {
          display: flex; align-items: center; justify-content: space-between;
          padding: 4px 2px;
        }
        .brand { display: flex; align-items: center; gap: 8px; }
        .dot { width: 8px; height: 8px; border-radius: 50%; background: var(--ok); box-shadow: 0 0 0 3px rgba(52,199,89,0.18); }
        .dot.off { background: var(--sub); box-shadow: none; }
        .brand-title { font-size: 17px; font-weight: 700; letter-spacing: -0.3px; }
        .pill {
          font-size: 12px; font-weight: 600; font-variant-numeric: tabular-nums;
          padding: 5px 10px; border-radius: 999px;
          background: var(--card); border: 1px solid var(--bd); color: var(--sub);
        }
        .closed-banner {
          display: none; background: var(--card); border: 1px solid var(--bd);
          border-radius: 14px; padding: 14px; text-align: center;
          font-size: 13px; color: var(--sub);
        }
        .card {
          background: var(--card); border: 1px solid var(--bd);
          border-radius: 16px; padding: 14px;
          box-shadow: 0 1px 3px rgba(0,0,0,0.03);
        }
        .sec-head {
          display: flex; align-items: center; justify-content: space-between;
          margin-bottom: 10px;
        }
        .sec-title { font-size: 13px; font-weight: 600; color: var(--sub); }
        .chip-btn {
          border: 0; border-radius: 999px; padding: 5px 11px;
          font-size: 12px; font-weight: 600; cursor: pointer;
          background: var(--acc-soft); color: var(--acc); text-decoration: none;
        }
        .file-list { display: flex; flex-direction: column; gap: 8px; }
        .file-row {
          display: flex; align-items: center; gap: 10px;
          padding: 10px 12px; border-radius: 12px; background: var(--fill);
        }
        .file-meta { flex: 1; min-width: 0; }
        .file-name { font-size: 13.5px; font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        .file-size { font-size: 11.5px; color: var(--sub); margin-top: 2px; }
        .dl-btn {
          width: 32px; height: 32px; border-radius: 50%;
          display: flex; align-items: center; justify-content: center;
          background: var(--acc); color: #fff; text-decoration: none; flex-shrink: 0;
        }
        .shared-text-box {
          margin-top: 10px; padding: 11px 12px; border-radius: 12px; background: var(--fill);
        }
        pre {
          margin: 0; white-space: pre-wrap; word-break: break-word;
          font-family: inherit; font-size: 13.5px; line-height: 1.45;
          max-height: 160px; overflow: auto;
        }
        .pick-grid { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }
        .pick-tile {
          display: flex; flex-direction: column; align-items: center; justify-content: center;
          gap: 5px; padding: 16px 10px; border-radius: 14px;
          border: 1.5px dashed rgba(0,122,255,0.32);
          background: var(--acc-soft); cursor: pointer; text-align: center;
        }
        .drop-title { font-size: 13.5px; font-weight: 600; color: var(--acc); }
        .drop-sub { font-size: 11px; color: var(--sub); }
        .prog-wrap { margin-top: 10px; display: none; }
        .prog-track { height: 5px; border-radius: 99px; background: var(--fill); overflow: hidden; }
        .prog-bar { height: 100%; width: 0%; background: var(--acc); transition: width 0.12s linear; }
        .status-line { font-size: 12px; color: var(--sub); margin-top: 8px; min-height: 16px; }
        .status-line.err { color: var(--err); }
        .status-line.ok { color: var(--ok); }
        .compose {
          margin-top: 12px; display: flex; align-items: flex-end; gap: 8px;
          padding: 8px 8px 8px 12px; border-radius: 14px;
          background: var(--fill); border: 1px solid var(--bd);
        }
        textarea {
          flex: 1; border: 0; outline: none; background: transparent; color: var(--ink);
          font-family: inherit; font-size: 14px; line-height: 1.4;
          min-height: 22px; max-height: 110px; resize: none; padding: 3px 0;
        }
        .send-btn {
          width: 32px; height: 32px; border-radius: 50%; border: 0;
          background: var(--acc); color: #fff; cursor: pointer;
          display: flex; align-items: center; justify-content: center; flex-shrink: 0;
        }
        .empty-hint { font-size: 12.5px; color: var(--sub); padding: 4px 0; }
        </style>
        </head>
        <body>
        <div class="wrap">
          <div class="topbar">
            <div class="brand">
              <div class="dot" id="liveDot"></div>
              <div class="brand-title">OneBoard 互传</div>
            </div>
            <div class="pill" id="ttl">连接中…</div>
          </div>

          <div class="closed-banner" id="closedBanner">传输已结束 · 请在 Mac 上重新开启</div>

          <div class="card" id="fromMacCard" style="display:none">
            <div class="sec-head">
              <span class="sec-title">来自 Mac</span>
              <a class="chip-btn" id="zipBtn" style="display:none" href="/api/s/\(token)/zip">打包 ZIP</a>
            </div>
            <div class="file-list" id="fileList"></div>
            <div class="shared-text-box" id="textBox" style="display:none">
              <pre id="sharedText"></pre>
              <div style="margin-top:8px;display:flex;justify-content:space-between;align-items:center;">
                <span class="empty-hint" id="copyStatus"></span>
                <button class="chip-btn" onclick="copySharedText()">复制文本</button>
              </div>
            </div>
          </div>

          <div class="card" id="toMacCard">
            <div class="sec-head">
              <span class="sec-title">发给 Mac</span>
              <span style="font-size:11.5px;color:var(--sub)">原图无损直传</span>
            </div>
            <input type="file" id="mediaInput" accept="image/*,video/*" multiple style="display:none" onchange="uploadFiles(this)" />
            <input type="file" id="docInput" accept="application/*,text/*,.pdf,.zip,.rar,.7z,.tar,.gz,.doc,.docx,.xls,.xlsx,.ppt,.pptx,.txt,.md,.json,.yaml,.yml,.xml,.csv,.log,.apk,.ipa,.dmg,.mp3,.m4a,.wav" multiple style="display:none" onchange="uploadFiles(this)" />
            <div class="pick-grid">
              <label for="mediaInput" class="pick-tile">
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="color:var(--acc)">
                  <rect x="3" y="3" width="18" height="18" rx="2" ry="2"/><circle cx="8.5" cy="8.5" r="1.5"/><polyline points="21 15 16 10 5 21"/>
                </svg>
                <div class="drop-title">相册原图</div>
                <div class="drop-sub">照片 / 视频无损</div>
              </label>
              <label for="docInput" class="pick-tile">
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="color:var(--acc)">
                  <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><line x1="12" y1="18" x2="12" y2="12"/><polyline points="9 15 12 12 15 15"/>
                </svg>
                <div class="drop-title">本地文件</div>
                <div class="drop-sub">文档 / 压缩包 / 任意</div>
              </label>
            </div>
            <div class="prog-wrap" id="progBox">
              <div class="prog-track"><div class="prog-bar" id="progBar"></div></div>
            </div>
            <div class="status-line" id="uploadHint"></div>

            <div class="compose">
              <textarea id="sendText" rows="1" placeholder="发送文本到 Mac 剪贴板…"></textarea>
              <button class="send-btn" onclick="sendText()" aria-label="发送">
                <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round">
                  <line x1="12" y1="19" x2="12" y2="5"/><polyline points="5 12 12 5 19 12"/>
                </svg>
              </button>
            </div>
            <div class="status-line" id="textHint"></div>
          </div>
        </div>

        <script>
        const TOKEN = "\(token)";
        let currentSharedText = "";
        let sessionClosed = false;

        function formatBytes(bytes) {
          if (!bytes || bytes <= 0) return "0 B";
          const units = ["B", "KB", "MB", "GB"];
          const i = Math.min(units.length - 1, Math.floor(Math.log(bytes) / Math.log(1024)));
          const val = bytes / Math.pow(1024, i);
          return `${val >= 10 || i === 0 ? val.toFixed(0) : val.toFixed(1)} ${units[i]}`;
        }

        function markClosed() {
          sessionClosed = true;
          document.getElementById('liveDot').classList.add('off');
          document.getElementById('ttl').textContent = '已结束';
          document.getElementById('closedBanner').style.display = 'block';
          document.getElementById('toMacCard').style.opacity = '0.5';
          document.getElementById('toMacCard').style.pointerEvents = 'none';
        }

        async function loadManifest() {
          if (sessionClosed) return;
          try {
            const res = await fetch(`/api/s/${TOKEN}/manifest`, { cache: 'no-store' });
            if (!res.ok) { markClosed(); return; }
            const data = await res.json();
            const m = Math.floor(data.remainingSeconds / 60);
            const s = String(data.remainingSeconds % 60).padStart(2, '0');
            document.getElementById('ttl').textContent = `${m}:${s}`;

            const hasFiles = data.files && data.files.length > 0;
            const hasText = Boolean(data.text);
            document.getElementById('fromMacCard').style.display = (hasFiles || hasText) ? 'block' : 'none';

            const listEl = document.getElementById('fileList');
            listEl.innerHTML = '';
            if (hasFiles) {
              document.getElementById('zipBtn').style.display = data.files.length > 1 ? 'inline-block' : 'none';
              data.files.forEach(f => {
                const row = document.createElement('div');
                row.className = 'file-row';
                const meta = document.createElement('div');
                meta.className = 'file-meta';
                const name = document.createElement('div');
                name.className = 'file-name';
                name.textContent = f.name;
                const size = document.createElement('div');
                size.className = 'file-size';
                size.textContent = formatBytes(f.size);
                meta.appendChild(name);
                meta.appendChild(size);

                const a = document.createElement('a');
                a.className = 'dl-btn';
                a.href = `/api/s/${TOKEN}/file/${encodeURIComponent(f.id)}`;
                a.setAttribute('aria-label', '下载');
                a.innerHTML = '<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" y1="15" x2="12" y2="3"/></svg>';
                row.appendChild(meta);
                row.appendChild(a);
                listEl.appendChild(row);
              });
            }
            if (hasText) {
              currentSharedText = data.text;
              document.getElementById('sharedText').textContent = data.text;
              document.getElementById('textBox').style.display = 'block';
            } else {
              document.getElementById('textBox').style.display = 'none';
            }
          } catch (_) {
            markClosed();
          }
        }

        async function copySharedText() {
          if (!currentSharedText) return;
          const st = document.getElementById('copyStatus');
          try {
            if (navigator.clipboard && navigator.clipboard.writeText) {
              await navigator.clipboard.writeText(currentSharedText);
              st.textContent = '已复制';
              return;
            }
          } catch (_) {}
          const ta = document.createElement('textarea');
          ta.value = currentSharedText;
          ta.style.position = 'fixed';
          ta.style.opacity = '0';
          document.body.appendChild(ta);
          ta.focus();
          ta.select();
          ta.setSelectionRange(0, ta.value.length);
          document.execCommand('copy');
          document.body.removeChild(ta);
          st.textContent = '已复制';
        }

        async function uploadFiles(input) {
          const files = input.files;
          if (!files || files.length === 0) return;
          const progBox = document.getElementById('progBox');
          const progBar = document.getElementById('progBar');
          const hint = document.getElementById('uploadHint');
          hint.className = 'status-line';
          progBox.style.display = 'block';
          progBar.style.width = '0%';

          try {
            for (let i = 0; i < files.length; i++) {
              const file = files[i];
              await new Promise((resolve, reject) => {
                const xhr = new XMLHttpRequest();
                xhr.open('POST', `/api/s/${TOKEN}/upload?name=${encodeURIComponent(file.name)}`);
                xhr.setRequestHeader('Content-Type', 'application/octet-stream');
                xhr.upload.onprogress = e => {
                  if (e.lengthComputable) {
                    const pct = Math.round((e.loaded / e.total) * 100);
                    progBar.style.width = pct + '%';
                    hint.textContent = `正在上传 (${i + 1}/${files.length}) ${file.name} · ${pct}%`;
                  }
                };
                xhr.onload = () => xhr.status < 300 ? resolve() : reject(new Error(`HTTP ${xhr.status}`));
                xhr.onerror = () => reject(new Error('网络断开'));
                xhr.send(file);
              });
            }
            progBar.style.width = '100%';
            hint.className = 'status-line ok';
            hint.textContent = `已无损发送 ${files.length} 个文件到 Mac`;
          } catch (err) {
            hint.className = 'status-line err';
            hint.textContent = `发送失败：${err && err.message ? err.message : '连接已关闭'}`;
          } finally {
            input.value = '';
          }
        }

        async function sendText() {
          const el = document.getElementById('sendText');
          const hint = document.getElementById('textHint');
          const val = el.value;
          if (!val.trim()) return;
          hint.className = 'status-line';
          try {
            const res = await fetch(`/api/s/${TOKEN}/text`, {
              method: 'POST',
              headers: { 'Content-Type': 'text/plain; charset=utf-8' },
              body: val
            });
            if (res.ok) {
              el.value = '';
              hint.className = 'status-line ok';
              hint.textContent = '已发送到 Mac 剪贴板';
            } else {
              hint.className = 'status-line err';
              hint.textContent = '发送失败（会话可能已关闭）';
            }
          } catch (_) {
            hint.className = 'status-line err';
            hint.textContent = '连接已断开';
          }
        }

        loadManifest();
        setInterval(loadManifest, 3000);
        </script>
        </body>
        </html>
        """
    }
}

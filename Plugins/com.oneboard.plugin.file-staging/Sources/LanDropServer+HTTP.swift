import AppKit
import CoreImage
import Darwin
import Foundation
import Network
import Security
import UniformTypeIdentifiers

extension LanDropServer {
    // MARK: - 连接与 HTTP 路由

    nonisolated func handleNewConnection(_ connection: NWConnection) {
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
            handleFileDownload(session: snap.token, file: file, headers: headers, on: connection)
        } else if method == "GET" && subPath == "zip" {
            handleZipDownload(session: snap.token, files: snap.orderedFiles, on: connection)
        } else if method == "POST" && (subPath == "text" || subPath == "upload") {
            let name = queryItems.first(where: { $0.name == "name" })?.value ?? "upload.bin"
            let session = snap.token
            let requestHeaders = headers
            @Sendable func receive(_ allowed: Bool) {
                let current = self.sessionState.snapshot()
                guard allowed, Self.enabled, !current.token.isEmpty, current.token == session else {
                    self.sendSimpleResponse(status: "403 Forbidden", body: "Declined", on: connection)
                    return
                }
                if requestHeaders["expect"]?.lowercased().contains("100-continue") == true {
                    connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
                }
                if subPath == "text" {
                    self.handleTextUpload(session: session, headers: requestHeaders, bodyRemainder: bodyRemainder, on: connection)
                } else {
                    self.handleFileUpload(session: session, rawFileName: name, receiveDirectoryURL: current.receiveDirectoryURL,
                        headers: requestHeaders, bodyRemainder: bodyRemainder, on: connection)
                }
            }
            if UserDefaults.standard.bool(forKey: "lanDrop.ask") {
                guard sessionState.snapshot().token == session else { connection.cancel(); return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isRunning, self.token == session else { connection.cancel(); return }
                    let label = subPath == "text" ? L10n.tr("文本") : String(Self.sanitizeUploadFileName(name).prefix(120))
                    LanDropWindowManager.shared.confirmReceive(label) { accepted in
                        self.serverQueue.async { receive(accepted) }
                    }
                }
            } else { receive(true) }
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
        session: String,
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

        self.inCurrentSession(session) { $0.beginTransfer() }

        do {
            try handle.seek(toOffset: UInt64(startOffset))
        } catch {
            try? handle.close()
            self.inCurrentSession(session) { $0.endTransfer() }
            sendSimpleResponse(status: "500 Internal Server Error", body: "Seek error", on: connection)
            return
        }

        connection.send(content: headerBytes, completion: .contentProcessed { [weak self] error in
            if let error {
                AppLogger.shared.debug("[LanDropServer] 发送下载头失败: \(error.localizedDescription, privacy: .public)")
                try? handle.close()
                connection.cancel()
                self?.inCurrentSession(session) { $0.endTransfer() }
                return
            }
            self?.streamFileChunks(session: session, handle: handle, remainingBytes: lengthToSend, on: connection)
        })
    }

    private nonisolated func streamFileChunks(session: String, handle: FileHandle, remainingBytes: Int64, on connection: NWConnection) {
        guard remainingBytes > 0 else {
            try? handle.close()
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
                connection.cancel()
                self?.inCurrentSession(session) { $0.endTransfer() }
            })
            return
        }

        let toRead = Int(min(Int64(Self.chunkSize), remainingBytes))
        let chunk = (try? handle.read(upToCount: toRead)) ?? Data()
        if chunk.isEmpty {
            try? handle.close()
            connection.cancel()
            self.inCurrentSession(session) { $0.endTransfer() }
            return
        }

        let nextRemaining = remainingBytes - Int64(chunk.count)
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            if error != nil {
                try? handle.close()
                connection.cancel()
                self?.inCurrentSession(session) { $0.endTransfer() }
                return
            }
            self?.streamFileChunks(session: session, handle: handle, remainingBytes: nextRemaining, on: connection)
        })
    }

    private nonisolated func handleZipDownload(session: String, files: [LanDropSharedFile], on connection: NWConnection) {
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

        guard sessionState.registerTempZip(zipURL, session: session) else {
            try? fm.removeItem(at: zipURL)
            connection.cancel()
            return
        }
        let zipFile = LanDropSharedFile(
            id: "zip",
            url: zipURL,
            name: "OneBoard-Drop.zip",
            size: size,
            mimeType: "application/zip"
        )
        handleFileDownload(session: session, file: zipFile, headers: [:], on: connection)
    }

    private nonisolated func handleTextUpload(
        session: String,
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
            self.inCurrentSession(session) { $0.recordReceivedText(text) }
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
        session: String,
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

        self.inCurrentSession(session) { $0.beginTransfer() }

        var written: Int64 = 0
        if !bodyRemainder.isEmpty {
            let slice = bodyRemainder.prefix(Int(min(Int64(bodyRemainder.count), contentLength)))
            do {
                try handle.write(contentsOf: slice)
                written += Int64(slice.count)
            } catch {
                try? handle.close()
                try? fm.removeItem(at: destURL)
                self.inCurrentSession(session) { $0.endTransfer() }
                sendSimpleResponse(status: "500 Internal Server Error", body: "Write failed", on: connection)
                return
            }
        }

        if written >= contentLength {
            finishUpload(session: session, handle: handle, destURL: destURL, totalBytes: written, on: connection)
        } else {
            streamUploadChunks(
                session: session,
                handle: handle,
                destURL: destURL,
                writtenBytes: written,
                expectedBytes: contentLength,
                on: connection
            )
        }
    }

    private nonisolated func streamUploadChunks(
        session: String,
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
            if error != nil || self.sessionState.snapshot().token != session {
                try? handle.close()
                try? FileManager.default.removeItem(at: destURL)
                connection.cancel()
                self.inCurrentSession(session) { $0.endTransfer() }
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
                    self.inCurrentSession(session) { $0.endTransfer() }
                    self.sendSimpleResponse(status: "500 Internal Server Error", body: "Disk write error", on: connection)
                    return
                }
            }

            if totalWritten >= expectedBytes {
                self.finishUpload(session: session, handle: handle, destURL: destURL, totalBytes: totalWritten, on: connection)
            } else if isComplete {
                try? handle.close()
                try? FileManager.default.removeItem(at: destURL)
                connection.cancel()
                self.inCurrentSession(session) { $0.endTransfer() }
            } else {
                self.streamUploadChunks(
                    session: session,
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
        session: String,
        handle: FileHandle,
        destURL: URL,
        totalBytes: Int64,
        on connection: NWConnection
    ) {
        try? handle.close()
        guard sessionState.snapshot().token == session else {
            try? FileManager.default.removeItem(at: destURL)
            connection.cancel()
            return
        }
        inCurrentSession(session) { server in
            server.recordReceivedFile(url: destURL, size: totalBytes)
            server.endTransfer()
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

    nonisolated static func prepareSharedFiles(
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
}

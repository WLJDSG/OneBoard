import AppKit
import CryptoKit
import Foundation

public enum UpdateInstallStage: Sendable {
    case downloading(progress: Double, downloadedBytes: Int64, totalBytes: Int64)
    case verifying
    case installing
}

public protocol AppUpdateInstalling: AnyObject {
    func install(
        release: UpdateRelease,
        onStage: @escaping @Sendable (UpdateInstallStage) -> Void
    ) async throws
    func cancelCurrentDownload()
}

public enum AppUpdateInstallError: LocalizedError, Sendable {
    case missingDMGAsset
    case downloadCancelled
    case downloadFailed(String)
    case checksumMismatch
    case mountFailed(String)
    case appNotFoundInDMG
    case bundleIdentifierMismatch
    case signatureVerificationFailed(String)
    case fallbackOpenedExternally(String)

    public var errorDescription: String? {
        switch self {
        case .missingDMGAsset:
            return L10n.tr("该版本未提供 DMG 安装包，请前往发布页下载。")
        case .downloadCancelled:
            return L10n.tr("已取消下载。")
        case .downloadFailed(let detail):
            return L10n.format("下载安装包失败：%@", detail)
        case .checksumMismatch:
            return L10n.tr("安装包 SHA-256 校验未通过，已中止安装。")
        case .mountFailed(let detail):
            return L10n.format("无法打开安装包镜像：%@", detail)
        case .appNotFoundInDMG:
            return L10n.tr("安装包内未找到 OneBoard.app。")
        case .bundleIdentifierMismatch:
            return L10n.tr("安装包标识与当前应用不匹配，已中止安装。")
        case .signatureVerificationFailed(let detail):
            return L10n.format("安装包代码签名校验失败：%@", detail)
        case .fallbackOpenedExternally(let detail):
            return detail
        }
    }
}

/// 下载、校验并原地替换 OneBoard.app 的安装器。
public final class AppUpdateInstaller: NSObject, AppUpdateInstalling {
    private var activeDownloader: DMGDownloader?
    private let lock = NSLock()

    public override init() {
        super.init()
    }

    private func setActiveDownloader(_ downloader: DMGDownloader) {
        lock.lock()
        activeDownloader = downloader
        lock.unlock()
    }

    private func clearActiveDownloader(_ downloader: DMGDownloader) {
        lock.lock()
        if activeDownloader === downloader { activeDownloader = nil }
        lock.unlock()
    }

    public func cancelCurrentDownload() {
        lock.lock()
        let downloader = activeDownloader
        lock.unlock()
        downloader?.cancel()
    }

    public func install(
        release: UpdateRelease,
        onStage: @escaping @Sendable (UpdateInstallStage) -> Void
    ) async throws {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        guard let dmgAsset = release.dmgAsset else {
            throw AppUpdateInstallError.missingDMGAsset
        }

        let cacheDir = Self.updatesCacheDirectory().appendingPathComponent(release.tagName, isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let destinationDMG = cacheDir.appendingPathComponent(dmgAsset.name)

        // 1. 下载 DMG
        onStage(.downloading(progress: 0, downloadedBytes: 0, totalBytes: max(dmgAsset.size, 0)))
        let downloader = DMGDownloader(expectedTotalBytes: dmgAsset.size)
        setActiveDownloader(downloader)
        defer { clearActiveDownloader(downloader) }

        try await downloader.download(from: dmgAsset.downloadURL, to: destinationDMG) { progress, received, total in
            onStage(.downloading(progress: progress, downloadedBytes: received, totalBytes: total))
        }

        // 2. 校验 SHA-256 与代码签名
        onStage(.verifying)
        if let shaAsset = release.sha256Asset {
            try await verifySHA256(fileURL: destinationDMG, shaAssetURL: shaAsset.downloadURL)
        }

        let targetAppURL = Bundle.main.bundleURL
        guard Self.isInPlaceReplaceSupported(targetAppURL: targetAppURL) else {
            await MainActor.run {
                NSWorkspace.shared.activateFileViewerSelecting([destinationDMG])
            }
            throw AppUpdateInstallError.fallbackOpenedExternally(
                L10n.tr("当前运行位置不支持直接原地替换，已在 Finder 中定位下载的 DMG 安装包，请手动拖入“应用程序”。")
            )
        }

        let mountPoint = try await Task.detached(priority: .userInitiated) {
            try Self.attachDMG(at: destinationDMG)
        }.value

        var detached = false
        func ensureDetached() {
            if !detached {
                detached = true
                Self.detachDMG(mountPoint: mountPoint)
            }
        }

        do {
            let candidateApp = mountPoint.appendingPathComponent("OneBoard.app", isDirectory: true)
            guard FileManager.default.fileExists(atPath: candidateApp.path) else {
                ensureDetached()
                throw AppUpdateInstallError.appNotFoundInDMG
            }

            try Self.verifyCandidateApp(candidateApp, currentApp: targetAppURL)

            // 3. 复制候选包到目标同级临时目录并执行原子替换重启
            onStage(.installing)
            let parentDir = targetAppURL.deletingLastPathComponent()
            let token = UUID().uuidString.prefix(8)
            let stagedApp = parentDir.appendingPathComponent(".OneBoard-update-\(token).app", isDirectory: true)
            let backupApp = parentDir.appendingPathComponent(".OneBoard-backup-\(token).app", isDirectory: true)

            if FileManager.default.fileExists(atPath: stagedApp.path) {
                try FileManager.default.removeItem(at: stagedApp)
            }
            _ = try await Task.detached(priority: .userInitiated) {
                try Self.runProcess("/usr/bin/ditto", arguments: [candidateApp.path, stagedApp.path])
            }.value

            ensureDetached()

            await MainActor.run {
                AppDelegate.shared?.suppressReinstallWatchdogForSelfUpdate()
            }

            try Self.launchReplaceAndRelaunchScript(
                currentPID: ProcessInfo.processInfo.processIdentifier,
                targetAppPath: targetAppURL.path,
                stagedAppPath: stagedApp.path,
                backupAppPath: backupApp.path
            )

            await MainActor.run {
                AppDelegate.shared?.requestTermination()
            }
        } catch {
            ensureDetached()
            throw error
        }
        #endif
    }

    // MARK: - Helpers

    private static func updatesCacheDirectory() -> URL {
        AppStoragePaths.updateDownloadsDir
    }

    private func verifySHA256(fileURL: URL, shaAssetURL: URL) async throws {
        var request = URLRequest(url: shaAssetURL)
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let text = String(data: data, encoding: .utf8),
              let expectedHex = Self.parseSHA256Hex(from: text) else {
            throw AppUpdateInstallError.checksumMismatch
        }
        let actualHex = try await Task.detached(priority: .userInitiated) {
            try Self.computeSHA256Hex(for: fileURL)
        }.value
        guard actualHex.caseInsensitiveCompare(expectedHex) == .orderedSame else {
            throw AppUpdateInstallError.checksumMismatch
        }
    }

    static func parseSHA256Hex(from content: String) -> String? {
        let pattern = #"[A-Fa-f0-9]{64}"#
        guard let range = content.range(of: pattern, options: .regularExpression) else { return nil }
        return String(content[range]).lowercased()
    }

    private static func computeSHA256Hex(for fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = handle.readData(ofLength: 1024 * 1024)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func isInPlaceReplaceSupported(targetAppURL: URL) -> Bool {
        let path = targetAppURL.path
        guard path.hasSuffix(".app") else { return false }
        if path.hasPrefix("/Volumes/") || path.contains("/.build/") { return false }
        let parent = targetAppURL.deletingLastPathComponent()
        return FileManager.default.isWritableFile(atPath: parent.path)
    }

    #if !ONEBOARD_MAC_APP_STORE
    private static func attachDMG(at dmgURL: URL) throws -> URL {
        let output = try runProcess(
            "/usr/bin/hdiutil",
            arguments: ["attach", "-nobrowse", "-readonly", "-plist", dmgURL.path]
        )
        guard let plistData = output.data(using: .utf8),
              let plist = try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let mountPath = entities.compactMap({ $0["mount-point"] as? String }).first else {
            throw AppUpdateInstallError.mountFailed(L10n.tr("无法解析挂载目录"))
        }
        return URL(fileURLWithPath: mountPath, isDirectory: true)
    }

    private static func detachDMG(mountPoint: URL) {
        _ = try? runProcess("/usr/bin/hdiutil", arguments: ["detach", "-quiet", mountPoint.path])
    }

    private static func verifyCandidateApp(_ candidateApp: URL, currentApp: URL) throws {
        let candidateInfoURL = candidateApp.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: candidateInfoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let candidateBundleID = plist["CFBundleIdentifier"] as? String,
              let currentBundleID = Bundle.main.bundleIdentifier,
              candidateBundleID == currentBundleID else {
            throw AppUpdateInstallError.bundleIdentifierMismatch
        }

        do {
            _ = try runProcess("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", candidateApp.path])
        } catch {
            throw AppUpdateInstallError.signatureVerificationFailed(error.localizedDescription)
        }

        if let currentTeam = extractTeamID(for: currentApp) {
            let candidateTeam = extractTeamID(for: candidateApp)
            if candidateTeam != currentTeam {
                throw AppUpdateInstallError.signatureVerificationFailed(
                    L10n.tr("签名团队标识与当前版本不一致")
                )
            }
        }
    }

    private static func extractTeamID(for appURL: URL) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["-dv", appURL.path]
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = Pipe()
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        for line in text.split(separator: "\n") where line.hasPrefix("TeamIdentifier=") {
            let value = line.replacingOccurrences(of: "TeamIdentifier=", with: "").trimmingCharacters(in: .whitespaces)
            if !value.isEmpty && value != "not set" {
                return value
            }
        }
        return nil
    }

    static func makeReplaceAndRelaunchScript() -> String {
        """
        PID="$1"
        TARGET="$2"
        STAGED="$3"
        BACKUP="$4"
        i=0
        while kill -0 "$PID" 2>/dev/null && [ "$i" -lt 40 ]; do
            sleep 0.25
            i=$((i + 1))
        done
        if kill -0 "$PID" 2>/dev/null; then
            kill -TERM "$PID" 2>/dev/null || true
            i=0
            while kill -0 "$PID" 2>/dev/null && [ "$i" -lt 12 ]; do
                sleep 0.25
                i=$((i + 1))
            done
        fi
        if kill -0 "$PID" 2>/dev/null; then
            kill -KILL "$PID" 2>/dev/null || true
            i=0
            while kill -0 "$PID" 2>/dev/null && [ "$i" -lt 8 ]; do
                sleep 0.25
                i=$((i + 1))
            done
        fi
        if kill -0 "$PID" 2>/dev/null; then
            rm -rf "$STAGED"
            exit 1
        fi
        if [ -d "$TARGET" ]; then
            mv "$TARGET" "$BACKUP" || exit 1
        fi
        if mv "$STAGED" "$TARGET"; then
            rm -rf "$BACKUP"
            /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET" >/dev/null 2>&1 || true
            /usr/bin/killall OneBoardWidgets >/dev/null 2>&1 || true
            /usr/bin/open "$TARGET"
        else
            [ -d "$BACKUP" ] && mv "$BACKUP" "$TARGET"
            exit 1
        fi
        """
    }

    private static func launchReplaceAndRelaunchScript(
        currentPID: Int32,
        targetAppPath: String,
        stagedAppPath: String,
        backupAppPath: String
    ) throws {
        let script = makeReplaceAndRelaunchScript()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "oneboard-self-update", "\(currentPID)", targetAppPath, stagedAppPath, backupAppPath]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    @discardableResult
    private static func runProcess(_ executable: String, arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()
        let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            let message = err.trimmingCharacters(in: .whitespacesAndNewlines)
            throw AppUpdateInstallError.mountFailed(message.isEmpty ? "exit \(process.terminationStatus)" : message)
        }
        return out
    }
    #endif
}

private final class DMGDownloader: NSObject, URLSessionDownloadDelegate {
    private let expectedTotalBytes: Int64
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var destinationURL: URL?
    private var continuation: CheckedContinuation<Void, Error>?
    private var progressHandler: (@Sendable (Double, Int64, Int64) -> Void)?
    private var isCancelled = false

    init(expectedTotalBytes: Int64) {
        self.expectedTotalBytes = expectedTotalBytes
    }

    func download(
        from url: URL,
        to destination: URL,
        onProgress: @escaping @Sendable (Double, Int64, Int64) -> Void
    ) async throws {
        self.destinationURL = destination
        self.progressHandler = onProgress

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuation = continuation
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 600
            let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            self.session = session
            let task = session.downloadTask(with: url)
            self.task = task
            task.resume()
        }
    }

    func cancel() {
        isCancelled = true
        task?.cancel()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedTotalBytes
        let fraction = total > 0 ? min(1, max(0, Double(totalBytesWritten) / Double(total))) : 0
        progressHandler?(fraction, totalBytesWritten, max(total, 0))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let destinationURL else {
            finish(with: .failure(AppUpdateInstallError.downloadFailed("Missing destination")))
            return
        }
        do {
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.moveItem(at: location, to: destinationURL)
            finish(with: .success(()))
        } catch {
            finish(with: .failure(AppUpdateInstallError.downloadFailed(error.localizedDescription)))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let nsError = error as NSError
        if isCancelled || (nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled) {
            finish(with: .failure(AppUpdateInstallError.downloadCancelled))
        } else {
            finish(with: .failure(AppUpdateInstallError.downloadFailed(error.localizedDescription)))
        }
    }

    private func finish(with result: Result<Void, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        session?.finishTasksAndInvalidate()
        session = nil
        task = nil
        continuation.resume(with: result)
    }
}

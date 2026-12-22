import AppKit

/// 剪贴板监控服务 - 轮询 NSPasteboard 变化，直接保存到数据库
final class PasteboardMonitor {
    static let shared = PasteboardMonitor()

    /// 剪贴板变化通知（通知 ViewModel 刷新 UI）
    static let didDetectNewContent = Notification.Name(Constants.NotificationNames.pasteboardDidChange)

    private var timer: Timer?
    private var lastChangeCount: Int = -1
    private var lastContentHash: Int = 0  // 用于去重
    private let repository = ClipboardRepository()

    /// 标记是否正在执行粘贴操作（暂停监控，避免重复记录）
    var isPasting: Bool = false

    private init() {}

    // MARK: - Start / Stop

    func start() {
        guard timer == nil else { return }
        lastChangeCount = NSPasteboard.general.changeCount
        timer = Timer.scheduledTimer(
            withTimeInterval: Constants.pasteboardPollInterval,
            repeats: true
        ) { [weak self] _ in
            self?.checkPasteboard()
        }
        timer?.tolerance = 0.15
        // 允许计时器在 Popover 打开时也运行
        if let timer = timer {
            RunLoop.current.add(timer, forMode: .common)
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// 执行期间忽略剪贴板变化，用于读取选中文本等临时复制场景。
    @MainActor
    func performIgnoringChanges<T>(_ operation: () async -> T) async -> T {
        isPasting = true
        defer {
            lastChangeCount = NSPasteboard.general.changeCount
            isPasting = false
        }
        return await operation()
    }

    @MainActor
    func setIgnoringChanges(_ ignoring: Bool) {
        if !ignoring {
            lastChangeCount = NSPasteboard.general.changeCount
        }
        isPasting = ignoring
    }

    // MARK: - Polling

    private func checkPasteboard() {
        // 粘贴操作期间跳过监控，避免重复记录
        guard !isPasting else { return }

        let pasteboard = NSPasteboard.general
        let currentCount = pasteboard.changeCount

        guard currentCount != lastChangeCount else { return }
        lastChangeCount = currentCount

        guard let entry = forceRecordCurrent() else { return }
        let contentHash = entry.data.hashValue
        guard contentHash != lastContentHash else { return }
        lastContentHash = contentHash
        saveEntryToDatabase(entry)
    }

    /// 直接保存条目到数据库
    private func saveEntryToDatabase(_ entry: ClipboardEntry) {
        Task {
            do {
                let id = try await repository.insert(entry)
                AppLogger.clipboard.info("[PasteboardMonitor] 新记录已保存, id=\(id)")

                if entry.isImage {
                    await ClipboardOCRIndexer.shared.enqueue(id: id, imageData: entry.data)
                }

                // 领域事件：通知订阅方（如屏幕记忆库）消费纯文本剪贴板条目，避免模块间硬编码耦合。
                if let plainText = entry.plainText, !plainText.isEmpty {
                    let payload: [String: Any] = [
                        "text": plainText,
                        "sourceAppBundleID": entry.sourceAppBundleId ?? "",
                        "createdAt": entry.createdAt.timeIntervalSince1970,
                    ]
                    if let data = try? JSONSerialization.data(withJSONObject: payload),
                       let json = String(data: data, encoding: .utf8) {
                        await MainActor.run {
                            PluginHostBridge.publishEvent(topic: "clipboard.captured", payloadJSON: json)
                        }
                    }
                }

                // 应用保留策略
                await repository.applyRetentionPolicy()

                // 通知 ViewModel 刷新 UI
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: Self.didDetectNewContent,
                        object: self
                    )
                }
            } catch {
                AppLogger.clipboard.error("[PasteboardMonitor] 保存失败: \(error)")
            }
        }
    }

    /// 手动将当前剪贴板内容写入历史（用于"强制记录"场景）
    func forceRecordCurrent() -> ClipboardEntry? {
        let pasteboard = NSPasteboard.general
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else { return nil }

        let defaults = UserDefaults.standard
        let sourceAppBundleId = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if defaults.object(forKey: Constants.UserDefaultsKeys.ignorePasswords) as? Bool ?? true {
            let sensitive = ["org.nspasteboard.ConcealedType", "com.agilebits.onepassword", "com.1password.1password"]
            let managers = ["com.apple.Passwords", "com.1password.1password", "com.agilebits.onepassword7",
                            "com.bitwarden.desktop", "org.keepassxc.keepassxc", "com.dashlane.dashlanephonefinal"]
            if pasteboard.types?.contains(where: { sensitive.contains($0.rawValue) }) == true ||
                managers.contains(sourceAppBundleId ?? "") { return nil }
        }
        if defaults.object(forKey: Constants.UserDefaultsKeys.images) as? Bool != false,
           let bytes = PasteboardTypeMapper.preferredImage(in: items, source: sourceAppBundleId) {
            return ClipboardEntry(contentType: "image", plainText: nil, data: bytes, sourceAppBundleId: sourceAppBundleId)
        }
        // 附件与封面分成多个剪贴板项时，也要优先保留附件。
        if let file = items.first(where: { $0.types.contains(.fileURL) }) {
            return extractEntry(from: file, pasteboard: pasteboard, sourceAppBundleId: sourceAppBundleId)
        }
        for item in items {
            if let entry = extractEntry(from: item, pasteboard: pasteboard, sourceAppBundleId: sourceAppBundleId) {
                return entry
            }
        }
        return nil
    }

    private func extractEntry(from item: NSPasteboardItem, pasteboard: NSPasteboard, sourceAppBundleId: String?) -> ClipboardEntry? {
        let defaults = UserDefaults.standard
        guard var contentType = PasteboardTypeMapper.inferContentType(from: item) else {
            return nil
        }

        if contentType == .image && defaults.object(forKey: Constants.UserDefaultsKeys.images) as? Bool == false { return nil }
        if contentType == .fileURL && defaults.object(forKey: Constants.UserDefaultsKeys.files) as? Bool == false { return nil }
        let plainText = PasteboardTypeMapper.readPlainText(from: item)
        let data: Data
        if (contentType == .html || contentType == .rtf) && defaults.object(forKey: Constants.UserDefaultsKeys.formatted) as? Bool == false {
            guard let plainText, !plainText.isEmpty else { return nil }
            contentType = .text
            data = Data(plainText.utf8)
        } else {
            guard let raw = PasteboardTypeMapper.readRawData(from: item, contentType: contentType, pasteboard: pasteboard) else { return nil }
            data = raw
        }

        return ClipboardEntry(
            contentType: contentType.rawValue,
            plainText: plainText,
            data: data,
            sourceAppBundleId: sourceAppBundleId,
            createdAt: Date()
        )
    }
}

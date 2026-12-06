import Foundation

/// 剪贴板 → 统一记忆层桥接（P1#6）：复用剪贴板模块的 PasteboardMonitor 变化监听，
/// 把新复制的文本镜像成 sourceType=2 的记忆条目，问答与检索天然覆盖剪贴板内容。
///
/// 隐私约束：入库前过 ScreenMemoryInputSanitizer 脱敏（邮箱/长数字/密钥模式），
/// 超长条目截断，连续相同内容去重。不记录图片（画面采集已覆盖「看到的图」）。
enum ScreenMemoryClipboardBridge {
    static let enabledDefaultsKey = "screenMemoryClipboardMemoryEnabled"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledDefaultsKey) as? Bool ?? true
    }

    private static let maxTextLength = 8000

    /// 识别 OneBoard 自身「回想」窗口截图产生的 OCR 文本，避免截屏自回声循环污染检索。
    static func isOwnScreenMemoryUIOCR(_ text: String) -> Bool {
        let markers = [
            "隐私清理",
            "问一句",
            "已直接为你提取最相关的本地文档",
            "继续追问",
            "证据 (",
            "条记忆 ·",
            "文件与范围",
        ]
        let hitCount = markers.reduce(0) { $0 + (text.contains($1) ? 1 : 0) }
        return hitCount >= 2
    }

    /// PasteboardMonitor 每次保存新条目后调用：纯文本条目镜像进记忆库。
    /// 幂等：相同文本短时间内重复复制不重复入库（按内容哈希与最近条目比对）。
    static func record(text: String, sourceAppBundleID: String?, createdAt: Date) {
        guard isEnabled else { return }
        if let sourceAppBundleID, ScreenMemoryCaptureScheduler.isOwnAppBundleID(sourceAppBundleID) {
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let sanitized = ScreenMemoryInputSanitizer.sanitize(trimmed)
        guard !sanitized.isEmpty else { return }
        let content = String(sanitized.prefix(maxTextLength))

        Task.detached(priority: .utility) {
            let store = ScreenMemoryStore.shared
            // 与最近 3 条剪贴板记忆去重，避免反复复制同一段内容刷库。
            let recent = (try? store.recentClipboardMemoryTexts(limit: 3)) ?? []
            guard !recent.contains(where: { $0 == content }) else { return }
            let title = content
                .components(separatedBy: .newlines)
                .first.map { String($0.prefix(40)) } ?? "剪贴板"
            try? store.saveClipboardMemoryFrame(
                text: content,
                title: title,
                sourceAppBundleID: sourceAppBundleID,
                capturedAt: createdAt.timeIntervalSince1970
            )
        }
    }

    /// 剪贴板图片后台 Vision OCR 完成后调用：把图中文字也镜像进回想库（脱敏去重）。
    static func recordImageOCR(ocrText: String, sourceAppBundleID: String?, createdAt: Date = Date()) {
        guard isEnabled else { return }
        if let sourceAppBundleID, ScreenMemoryCaptureScheduler.isOwnAppBundleID(sourceAppBundleID) {
            return
        }
        let trimmed = ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 else { return }
        guard !isOwnScreenMemoryUIOCR(trimmed) else { return }
        let sanitized = ScreenMemoryInputSanitizer.sanitize(trimmed)
        guard !sanitized.isEmpty else { return }
        let content = String(sanitized.prefix(maxTextLength))

        Task.detached(priority: .utility) {
            let store = ScreenMemoryStore.shared
            let recent = (try? store.recentClipboardMemoryTexts(limit: 5)) ?? []
            guard !recent.contains(where: { $0 == content }) else { return }
            let firstLine = content
                .components(separatedBy: .newlines)
                .first.map { String($0.prefix(32)) } ?? "图片文字"
            try? store.saveClipboardMemoryFrame(
                text: content,
                title: "截图文字 · \(firstLine)",
                sourceAppBundleID: sourceAppBundleID,
                capturedAt: createdAt.timeIntervalSince1970
            )
        }
    }
}

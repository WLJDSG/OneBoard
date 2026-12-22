import Foundation

/// 剪贴板 → 统一记忆层桥接（P1#6）：复用剪贴板模块的 PasteboardMonitor 变化监听，
/// 把新复制的文本镜像成 sourceType=2 的记忆条目，问答与检索天然覆盖剪贴板内容。
///
/// 隐私约束：入库前过 ScreenMemoryInputSanitizer 脱敏（邮箱/长数字/密钥模式），
/// 超长条目截断，连续相同内容去重。不记录图片（画面采集已覆盖「看到的图」）。
enum ScreenMemoryClipboardBridge {
    static let enabledDefaultsKey = "screenMemoryClipboardMemoryEnabled"

    static var isEnabled: Bool {
        IntelligenceServices.memory && UserDefaults.standard.bool(forKey: enabledDefaultsKey)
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
        enqueue(text, source: sourceAppBundleID, date: createdAt, image: false)
    }

    /// 剪贴板图片后台 Vision OCR 完成后，把图中文字镜像进回想库。
    static func recordImageOCR(ocrText: String, sourceAppBundleID: String?, createdAt: Date = Date()) {
        enqueue(ocrText, source: sourceAppBundleID, date: createdAt, image: true)
    }

    // 与采集帧共用串行 I/O 队列，高峰期最多保留 16 条已脱敏的待写入记录。
    private static let pending = DispatchSemaphore(value: 16)

    private static func accepts(_ source: String?) -> Bool {
        guard isEnabled else { return false }
        guard let source else { return true }
        let key = ScreenMemoryCaptureScheduler.blacklistDefaultsKey
        let blocked = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        return !ScreenMemoryCaptureScheduler.shouldSkipCapture(
            bundleID: source, windowTitle: "", isSecureInput: false, customBlacklist: blocked
        )
    }

    private static func enqueue(_ text: String, source: String?, date: Date, image: Bool) {
        guard let lease = IntelligenceServices.memoryLease, accepts(source) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !image || (trimmed.count >= 4 && !isOwnScreenMemoryUIOCR(trimmed)) else { return }
        let content = String(ScreenMemoryInputSanitizer.sanitize(trimmed).prefix(maxTextLength))
        guard !content.isEmpty, pending.wait(timeout: .now()) == .success else { return }
        ScreenMemoryStore.ioQueue.async {
            defer { pending.signal() }
            guard IntelligenceServices.memoryLease == lease, accepts(source) else { return }
            let line = content.prefix(while: { !$0.isNewline })
            let title = image ? "截图文字 · \(line.prefix(32))" : String(line.prefix(40))
            try? ScreenMemoryStore.shared.saveClipboardMemoryFrame(
                text: content, title: title, sourceAppBundleID: source, capturedAt: date.timeIntervalSince1970,
                lease: lease, recentLimit: image ? 5 : 3
            )
        }
    }
}

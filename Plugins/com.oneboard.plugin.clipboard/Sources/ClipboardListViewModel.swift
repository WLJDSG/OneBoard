import Foundation
import AppKit
import CoreGraphics
import Combine

/// 剪贴板列表 ViewModel
@MainActor
final class ClipboardListViewModel: ObservableObject {
    typealias PasteCoordinatorFactory = @MainActor (_ write: @escaping (ClipboardEntry) -> Void, _ paste: @escaping (NSRunningApplication?) async -> Void) -> ClipboardPasteCoordinator
    @Published var entries: [ClipboardEntry] = []
    @Published var searchText: String = ""
    @Published var favoritesOnly = false
    @Published var errorMessage: String?
    private var loadGeneration = 0
    @Published var isSearching: Bool = false
    @Published var selectedEntry: ClipboardEntry?

    private let repository: ClipboardRepository
    private let pasteCoordinatorFactory: PasteCoordinatorFactory
    private var maxItems: Int {
        UserDefaults.standard.integer(forKey: Constants.UserDefaultsKeys.maxClipboardItems)
    }

    private var pasteboardObserver: NSObjectProtocol?
    private var ocrUpdateObserver: NSObjectProtocol?

    init(repository: ClipboardRepository = ClipboardRepository(),
         pasteCoordinatorFactory: @escaping PasteCoordinatorFactory = { write, paste in
             ClipboardPasteCoordinator(pasteboardWriter: write, pasteAction: paste)
         }) {
        self.repository = repository
        self.pasteCoordinatorFactory = pasteCoordinatorFactory

        // 监听剪贴板变化，自动刷新列表
        pasteboardObserver = NotificationCenter.default.addObserver(
            forName: PasteboardMonitor.didDetectNewContent,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.loadEntries()
            }
        }

        // 后台 OCR 索引完成后刷新列表，使图片卡片及时显示 OCR 标识与可检索文本
        ocrUpdateObserver = NotificationCenter.default.addObserver(
            forName: ClipboardOCRIndexer.didUpdateOCRNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.loadEntries()
            }
        }
    }

    deinit {
        if let observer = pasteboardObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = ocrUpdateObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - 数据加载

    func loadEntries() async {
        loadGeneration += 1
        let generation = loadGeneration, query = searchText, favorites = favoritesOnly
        let effectiveMax = maxItems > 0 ? maxItems : Constants.defaultMaxClipboardItems
        do {
            let loaded: [ClipboardEntry]
            if favorites { loaded = try await repository.fetchFavorites(query: query) }
            else if query.isEmpty { loaded = try await repository.fetchAll(limit: effectiveMax) }
            else { loaded = try await repository.search(query: query, limit: effectiveMax) }
            guard generation == loadGeneration else { return }
            entries = loaded.filter(isSupportedEntry)
            errorMessage = nil
        } catch {
            guard generation == loadGeneration else { return }
            errorMessage = "加载失败：" + error.localizedDescription
        }
    }

    func loadMore() async {
        // 分页加载（暂不实现，后续扩展）
    }

    // MARK: - 搜索

    func performSearch() async {
        isSearching = true
        await loadEntries()
        isSearching = false
    }

    func clearSearch() {
        searchText = ""
        Task { await loadEntries() }
    }

    // MARK: - 操作

    func togglePin(_ entry: ClipboardEntry) async {
        guard let id = entry.id else { return }
        do {
            try await repository.togglePin(id: id)
            await loadEntries()
        } catch {
            errorMessage = "收藏失败：" + error.localizedDescription
        }
    }

    func delete(_ entry: ClipboardEntry) async {
        guard let id = entry.id else { return }
        do {
            try await repository.delete(id: id)
            await loadEntries()
        } catch {
            AppLogger.clipboard.error("[ClipboardListViewModel] 删除失败: \(error)")
        }
    }

    func clearAll() async {
        do {
            let count = try await repository.clearAll()
            AppLogger.clipboard.info("[ClipboardListViewModel] 已清空 \(count) 条记录")
            await loadEntries()
        } catch {
            AppLogger.clipboard.error("[ClipboardListViewModel] 清空失败: \(error)")
        }
    }

    /// 点击条目 - 复制回剪贴板并粘贴
    func selectAndPaste(_ entry: ClipboardEntry) {
        guard isSupportedEntry(entry) else { return }

        selectedEntry = entry

        let coordinator = pasteCoordinatorFactory(
            { [weak self] entry in self?.writeToPasteboard(entry) },
            { [self] app in
                // 浮窗关闭会释放视图；保留模型直到延迟激活与粘贴结束。
                await activateAndPasteAsync(into: app)
            }
        )
        coordinator.paste(entry) { [repository] entry in
            var resolved = entry
            if entry.contentTypeEnum != .text || entry.plainText?.isEmpty != false {
                resolved.data = await repository.resolveData(for: entry)
                guard !resolved.data.isEmpty else { return nil }
            }
            return resolved
        }
    }

    // MARK: - 粘贴

    func copy(_ entry: ClipboardEntry) { writeToPasteboard(entry) }

    /// 将条目内容写入剪贴板（不执行粘贴操作）
    private func writeToPasteboard(_ entry: ClipboardEntry) {

        guard let contentType = entry.contentTypeEnum else {
            AppLogger.clipboard.warning("[ViewModel] ⚠️ 无法解析 contentType: \(entry.contentType)")
            return
        }

        let pasteboard = NSPasteboard.general
        let hasText = contentType == .text && entry.plainText?.isEmpty == false
        let resolvedData = hasText ? Data() : repository.resolveDataSync(for: entry)
        guard hasText || !resolvedData.isEmpty else { return }
        pasteboard.clearContents()

        switch contentType {
        case .text:
            let writeText: String
            if let text = entry.plainText, !text.isEmpty {
                writeText = text
            } else if let decoded = String(data: resolvedData, encoding: .utf8), !decoded.isEmpty {
                writeText = decoded
            } else {
                AppLogger.clipboard.warning("[ViewModel] ⚠️ 文本条目无内容可写入 (plainText为空, data无法解码)")
                return
            }
            pasteboard.setString(writeText, forType: NSPasteboard.PasteboardType.string)
        case .rtf:
            pasteboard.setData(resolvedData, forType: NSPasteboard.PasteboardType.rtf)
            // 同时写入纯文本，确保文本编辑器也能粘贴
            if let plainText = entry.plainText, !plainText.isEmpty {
                pasteboard.setString(plainText, forType: NSPasteboard.PasteboardType.string)
            }
            AppLogger.clipboard.info("[ViewModel] ✅ 已写入剪贴板(RTF+text): \(resolvedData.count) bytes")
        case .html:
            pasteboard.setData(resolvedData, forType: NSPasteboard.PasteboardType.html)
            // 同时写入纯文本，确保文本编辑器也能粘贴
            if let plainText = entry.plainText, !plainText.isEmpty {
                pasteboard.setString(plainText, forType: NSPasteboard.PasteboardType.string)
            }
            AppLogger.clipboard.info("[ViewModel] ✅ 已写入剪贴板(HTML+text): \(resolvedData.count) bytes")
        case .image:
            // 采集端保留原始 PNG 或 TIFF 数据，声明类型必须与字节一致。
            let type: NSPasteboard.PasteboardType = resolvedData.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? .png : .tiff
            pasteboard.setData(resolvedData, forType: type)
            AppLogger.clipboard.info("[ViewModel] ✅ 已写入剪贴板(图片): \(resolvedData.count) bytes")
        case .fileURL:
            if let rawString = String(data: resolvedData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawString.isEmpty {
                // 兼容两种存储格式：直接路径 vs URL 字符串（旧数据）
                let url: URL
                if rawString.hasPrefix("file://") || rawString.hasPrefix("/.file/") {
                    // URL 字符串（含文件引用），尝试解析并标准化
                    if let parsed = URL(string: rawString) {
                        url = parsed.standardizedFileURL
                    } else {
                        url = URL(fileURLWithPath: rawString)
                    }
                } else {
                    // 直接文件路径
                    url = URL(fileURLWithPath: rawString)
                }
                // 写入多种格式以确保兼容性
                pasteboard.setString(url.path, forType: NSPasteboard.PasteboardType.string)  // 文件路径文本
                pasteboard.setString(url.absoluteString, forType: NSPasteboard.PasteboardType.fileURL)  // file:// URL
                // 写入实际文件引用（NSURL 对象，Finder 可识别）
                pasteboard.writeObjects([url as NSURL])
                AppLogger.clipboard.info("[ViewModel] ✅ 已写入剪贴板(文件): \(url.path)")
            } else {
                AppLogger.clipboard.error("[ViewModel] ⚠️ 文件路径解析失败")
            }
        }
    }

    private func isSupportedEntry(_ entry: ClipboardEntry) -> Bool {
        guard entry.contentTypeEnum == .fileURL else { return true }
        guard let rawString = String(data: entry.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawString.isEmpty else {
            return false
        }
        let url: URL
        if rawString.hasPrefix("file://"), let parsed = URL(string: rawString) {
            url = parsed.standardizedFileURL
        } else {
            url = URL(fileURLWithPath: rawString)
        }
        return PasteboardTypeMapper.isSupportedFileURL(url)
    }

    /// 模拟 Cmd+V 按键（需要辅助功能权限）
    private func activateAndPasteAsync(into app: NSRunningApplication?) async {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        guard let app, !app.isTerminated, NSPasteboard.general.types?.isEmpty == false else { return }
        guard PermissionManager.shared.hasAccessibilityPermission else {
            PermissionManager.shared.promptAccessibilityPermission()
            return
        }
        let change = NSPasteboard.general.changeCount
        let pid = app.processIdentifier
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           front != pid && front != ownPID { return }
        if !app.isActive { app.activate() }

        // 等焦点连续稳定且触发快捷键已松开。超时或切换到第三个应用时停止，避免误粘贴。
        var stable = 0
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(35))
            guard !Task.isCancelled, !app.isTerminated, NSPasteboard.general.changeCount == change else { return }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if let front, front != ownPID && front != pid { return }
            let held = NSEvent.modifierFlags.intersection([.option, .command, .control, .shift])
            stable = app.isActive && front == pid && held.isEmpty ? stable + 1 : 0
            guard stable >= 3 else { continue }
            let source = CGEventSource(stateID: .combinedSessionState)
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false) else { return }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.postToPid(pid)
            up.postToPid(pid)
            return
        }
        AppLogger.clipboard.warning("等待粘贴目标就绪超时")
        #endif
    }
}

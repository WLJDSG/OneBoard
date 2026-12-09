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
        coordinator.paste(entry)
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
        pasteboard.clearContents()

        let resolvedData = repository.resolveDataSync(for: entry)

        switch contentType {
        case .text:
            let writeText: String
            if let text = entry.plainText, !text.isEmpty {
                writeText = text
            } else if let decoded = String(data: resolvedData, encoding: .utf8), !decoded.isEmpty {
                AppLogger.clipboard.info("[ViewModel] plainText 为空，从 data 解码: \(decoded.prefix(50))...")
                writeText = decoded
            } else {
                AppLogger.clipboard.warning("[ViewModel] ⚠️ 文本条目无内容可写入 (plainText为空, data无法解码)")
                return
            }
            pasteboard.setString(writeText, forType: NSPasteboard.PasteboardType.string)
            // 验证写入成功
            if let written = pasteboard.string(forType: .string) {
                AppLogger.clipboard.info("[ViewModel] ✅ 已写入剪贴板(\(written.count)字符): \(written.prefix(80))")
            } else {
                AppLogger.clipboard.error("[ViewModel] ⚠️ 写入剪贴板后读回失败!")
            }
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
            pasteboard.setData(resolvedData, forType: NSPasteboard.PasteboardType.png)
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
        await withCheckedContinuation { continuation in
            activateAndPaste(into: app) {
                continuation.resume()
            }
        }
    }

    private func activateAndPaste(into app: NSRunningApplication?, completion: @escaping () -> Void) {
        guard let app else {
            AppLogger.clipboard.warning("[ViewModel] ⚠️ 找不到目标应用，已只写入剪贴板")
            completion()
            return
        }

        app.activate()
        waitForActivation(app, remainingAttempts: 8, completion: completion)
    }

    private func waitForActivation(_ app: NSRunningApplication, remainingAttempts: Int, completion: @escaping () -> Void) {
        guard remainingAttempts > 0 else {
            AppLogger.clipboard.warning("[ViewModel] ⚠️ 目标应用未及时激活，尝试发送粘贴快捷键")
            simulatePaste(completion: completion)
            return
        }

        if app.isActive {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self else {
                    completion()
                    return
                }
                self.simulatePaste(completion: completion)
            }
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self else {
                completion()
                return
            }
            self.waitForActivation(app, remainingAttempts: remainingAttempts - 1, completion: completion)
        }
    }

    private func simulatePaste(completion: @escaping () -> Void) {
        // 检查辅助功能权限
        guard PermissionManager.shared.hasAccessibilityPermission else {
            AppLogger.clipboard.warning("[ViewModel] ⚠️ 缺少辅助功能权限，无法自动粘贴")
            PermissionManager.shared.promptAccessibilityPermission()
            completion()
            return
        }

        let source = CGEventSource(stateID: CGEventSourceStateID.combinedSessionState)

        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true)  // V key
        keyDown?.flags = CGEventFlags.maskCommand
        keyDown?.post(tap: CGEventTapLocation.cghidEventTap)

        // 短暂延迟后发送 keyUp
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false)
            keyUp?.flags = CGEventFlags.maskCommand
            keyUp?.post(tap: CGEventTapLocation.cghidEventTap)
            completion()
        }
    }

    }

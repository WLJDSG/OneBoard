import AppKit
import QuickLookUI
import QuickLookThumbnailing
import UniformTypeIdentifiers

@MainActor
enum FPText {
    static let date: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()
    static func tr(_ text: String) -> String {
        let lang = Locale.preferredLanguages.first ?? "zh"
        if lang.hasPrefix("en") {
            return ["返回": "Back", "显示隐藏文件": "Show hidden files", "刷新": "Refresh", "列表": "List", "图标": "Icons", "显示方式": "View", "名称": "Name", "大小": "Size", "修改时间": "Modified", "文件夹内容": "Folder contents", "读取中…": "Loading…", "此文件夹为空": "This folder is empty", "%d 个项目": "%d items", "文件夹": "Folder", "无法读取此文件夹": "Cannot read this folder", "没有访问权限": "Permission denied", "文件已不存在或磁盘已断开": "The item or volume is no longer available", "此项目无法预览": "Preview unavailable", "尚未下载": "Not downloaded", "链接": "Link", "预览": "Preview", "源码": "Source", "计算中…": "Calculating…", "继续计算": "Continue", "总计 %@": "Total %@", "行": "lines", "列": "cols", "空表格": "Empty table", "文件较大，已截取前 512 KB 预览": "Large file truncated to first 512 KB"][text] ?? text
        }
        if lang.hasPrefix("zh-Hant") || lang.contains("TW") || lang.contains("HK") {
            return ["返回": "返回", "显示隐藏文件": "顯示隱藏檔案", "刷新": "重新整理", "列表": "列表", "图标": "圖示", "显示方式": "顯示方式", "名称": "名稱", "大小": "大小", "修改时间": "修改時間", "文件夹内容": "資料夾內容", "读取中…": "讀取中…", "此文件夹为空": "此資料夾為空", "%d 个项目": "%d 個項目", "文件夹": "資料夾", "无法读取此文件夹": "無法讀取此資料夾", "没有访问权限": "沒有存取權限", "文件已不存在或磁盘已断开": "檔案已不存在或磁碟已中斷連線", "此项目无法預覽": "此項目無法預覽", "尚未下载": "尚未下載", "链接": "連結", "预览": "預覽", "源码": "原始碼", "计算中…": "計算中…", "继续计算": "繼續計算", "总计 %@": "總計 %@", "行": "行", "列": "欄", "空表格": "空表格", "文件较大，已截取前 512 KB 预览": "檔案較大，已截取前 512 KB 預覽"][text] ?? text
        }
        return text
    }
    static func size(_ entry: FolderEntry, directorySize: FolderSizeResult? = nil) -> String {
        if entry.isDirectory {
            guard entry.canEnter, let directorySize else { return "—" }
            if directorySize.isComputing { return "…" }
            let formatted = ByteCountFormatter.string(fromByteCount: max(0, directorySize.bytes), countStyle: .file)
            return directorySize.isPartial ? "> \(formatted)" : formatted
        }
        guard let size = entry.size else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
    static func error(_ error: Error) -> String {
        let value = error as NSError
        if value.domain == NSCocoaErrorDomain {
            switch value.code {
            case NSFileReadNoPermissionError: return tr("没有访问权限")
            case NSFileReadNoSuchFileError: return tr("文件已不存在或磁盘已断开")
            case NSFileReadUnsupportedSchemeError: return tr("此项目无法预览")
            default: break
            }
        }
        return tr("无法读取此文件夹")
    }
}

@MainActor
enum FolderGridNavigation {
    static func columnCount(width: CGFloat, layout: NSCollectionViewFlowLayout) -> Int {
        let available = max(0, width - layout.sectionInset.left - layout.sectionInset.right)
        let stride = max(1, layout.itemSize.width + layout.minimumInteritemSpacing)
        return max(1, Int((available + layout.minimumInteritemSpacing) / stride))
    }
}

@MainActor
enum FolderScrollPosition {
    static func capture(in scroll: NSScrollView) -> CGFloat {
        let clip = scroll.contentView
        return max(0, clip.bounds.minY + clip.contentInsets.top)
    }

    static func restore(_ offset: CGFloat, in scroll: NSScrollView) {
        scroll.layoutSubtreeIfNeeded()
        let clip = scroll.contentView
        var bounds = clip.bounds
        // AppKit includes floating table headers in the clip view's top inset.
        bounds.origin = NSPoint(x: 0, y: max(0, offset) - clip.contentInsets.top)
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        scroll.reflectScrolledClipView(clip)
    }
}

@MainActor
final class FilePreviewController {
    let view = NSView()
    private let preview = QLPreviewView(frame: .zero, style: .normal)!
    private let formattedPreview = FormattedDocumentPreviewView()
    private let summary = NSTextField(labelWithString: "")
    private let symbol = NSImageView()
    private var selected: URL?

    init() {
        summary.textColor = .secondaryLabelColor
        summary.alignment = .center
        summary.maximumNumberOfLines = 4
        summary.lineBreakMode = .byTruncatingMiddle
        symbol.image = NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
        symbol.contentTintColor = .tertiaryLabelColor
        for child in [preview, formattedPreview, summary, symbol] { view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8), preview.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8), preview.topAnchor.constraint(equalTo: view.topAnchor, constant: 8), preview.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),
            formattedPreview.leadingAnchor.constraint(equalTo: view.leadingAnchor), formattedPreview.trailingAnchor.constraint(equalTo: view.trailingAnchor), formattedPreview.topAnchor.constraint(equalTo: view.topAnchor), formattedPreview.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            symbol.centerXAnchor.constraint(equalTo: view.centerXAnchor), symbol.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -30), symbol.widthAnchor.constraint(equalToConstant: 42), symbol.heightAnchor.constraint(equalToConstant: 42),
            summary.topAnchor.constraint(equalTo: symbol.bottomAnchor, constant: 14), summary.centerXAnchor.constraint(equalTo: view.centerXAnchor), summary.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -32)
        ])
        show(nil)
    }
    func refresh() {
        if preview.previewItem != nil { preview.refreshPreviewItem() }
    }
    func show(_ entry: FolderEntry?, directorySize: FolderSizeResult? = nil) {
        if selected == entry?.url, entry != nil, entry?.isDirectory != true { return }
        selected = entry?.url
        preview.previewItem = nil
        guard let entry else {
            preview.isHidden = true
            formattedPreview.isHidden = true
            formattedPreview.clear()
            summary.isHidden = false
            symbol.isHidden = false
            summary.stringValue = ""
            return
        }
        if entry.canPreview {
            if let kind = FormattedDocumentKind.detect(url: entry.url) {
                preview.isHidden = true
                formattedPreview.isHidden = false
                summary.isHidden = true
                symbol.isHidden = true
                formattedPreview.load(url: entry.url, kind: kind)
            } else {
                formattedPreview.isHidden = true
                formattedPreview.clear()
                preview.isHidden = false
                summary.isHidden = true
                symbol.isHidden = true
                preview.previewItem = entry.url as NSURL
            }
        } else {
            preview.isHidden = true
            formattedPreview.isHidden = true
            formattedPreview.clear()
            summary.isHidden = false
            symbol.isHidden = false
            symbol.image = FolderThumbnailProvider.icon(entry)
            summary.stringValue = [entry.name, FPText.tr(entry.isLink ? "链接" : entry.isDirectory ? "文件夹" : "此项目无法预览"), FPText.size(entry, directorySize: directorySize)].joined(separator: "\n")
        }
    }
}

@MainActor
final class FolderThumbnailProvider {
    typealias Generate = (QLThumbnailGenerator.Request, @escaping (NSImage?) -> Void) -> Void
    typealias Cancel = (QLThumbnailGenerator.Request) -> Void
    private struct Job {
        let id: UUID
        let url: URL
        let request: QLThumbnailGenerator.Request
        let completion: (NSImage?) -> Void
    }
    private struct CachedImage {
        let image: NSImage
        let cost: Int
        var lastUse: UInt64
    }
    private var cache: [URL: CachedImage] = [:]
    private let cacheLimit: Int
    private var clock: UInt64 = 0
    private(set) var cachedBytes = 0
    private let generate: Generate
    private let cancelRequest: Cancel
    private var queued: [Job] = []
    private var active: [UUID: Job] = [:]
    init(cacheLimit: Int = 64 * 1024 * 1024,
         generate: @escaping Generate = { request, completion in
             QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                 completion(representation?.nsImage)
             }
         }, cancel: @escaping Cancel = { QLThumbnailGenerator.shared.cancel($0) }) {
        self.cacheLimit = max(0, min(cacheLimit, 64 * 1024 * 1024))
        self.generate = generate
        self.cancelRequest = cancel
    }
    static func icon(_ entry: FolderEntry) -> NSImage {
        let type: UTType = entry.isDirectory ? (entry.isPackage ? .package : .folder) : UTType(filenameExtension: entry.url.pathExtension) ?? .data
        return NSWorkspace.shared.icon(for: type)
    }
    func request(_ entry: FolderEntry, completion: @escaping (NSImage?) -> Void) -> UUID? {
        guard entry.canPreview, entry.isLocal else { return nil }
        if var cached = cache[entry.url] {
            clock &+= 1
            cached.lastUse = clock
            cache[entry.url] = cached
            completion(cached.image)
            return nil
        }
        let id = UUID()
        let request = QLThumbnailGenerator.Request(fileAt: entry.url, size: NSSize(width: 80, height: 80), scale: 2, representationTypes: .thumbnail)
        queued.append(Job(id: id, url: entry.url, request: request, completion: completion))
        pump()
        return id
    }
    func cancel(_ id: UUID?) {
        guard let id else { return }
        queued.removeAll { $0.id == id }
        if let job = active.removeValue(forKey: id) { cancelRequest(job.request) }
        pump()
    }
    func cancelAll() {
        queued.removeAll()
        let jobs = Array(active.values)
        active.removeAll()
        for job in jobs { cancelRequest(job.request) }
        cache.removeAll()
        cachedBytes = 0
    }
    private func pump() {
        while active.count < 4, !queued.isEmpty {
            let job = queued.removeFirst()
            active[job.id] = job
            generate(job.request) { [weak self] image in
                Task { @MainActor in
                    guard let self, let job = self.active.removeValue(forKey: job.id) else { return }
                    if let image {
                        self.cacheImage(image, at: job.url)
                    }
                    job.completion(image)
                    self.pump()
                }
            }
        }
    }
    private func cacheImage(_ image: NSImage, at url: URL) {
        let cost = image.representations.reduce(0) { $0 + max(1, $1.pixelsWide) * max(1, $1.pixelsHigh) * 4 }
        guard cost > 0, cost <= cacheLimit else { return }
        if let old = cache.removeValue(forKey: url) { cachedBytes -= old.cost }
        // NSCache's totalCostLimit is advisory. Evict explicitly to bound retained pixel storage.
        while cachedBytes + cost > cacheLimit, let oldest = cache.min(by: { $0.value.lastUse < $1.value.lastUse }) {
            cachedBytes -= oldest.value.cost
            cache.removeValue(forKey: oldest.key)
        }
        clock &+= 1
        cache[url] = CachedImage(image: image, cost: cost, lastUse: clock)
        cachedBytes += cost
    }
    deinit { for job in active.values { cancelRequest(job.request) } }
}

@MainActor
final class FolderIconItem: NSCollectionViewItem {
    private weak var provider: FolderThumbnailProvider?
    private var request: UUID?
    private var representedURL: URL?
    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.cornerRadius = 8
        let image = NSImageView()
        image.imageScaling = .scaleProportionallyUpOrDown
        let label = NSTextField(labelWithString: "")
        label.alignment = .center
        label.maximumNumberOfLines = 2
        label.lineBreakMode = .byTruncatingMiddle
        label.font = .systemFont(ofSize: 12)
        for child in [image, label] { view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([image.topAnchor.constraint(equalTo: view.topAnchor, constant: 8), image.centerXAnchor.constraint(equalTo: view.centerXAnchor), image.widthAnchor.constraint(equalToConstant: 64), image.heightAnchor.constraint(equalToConstant: 64), label.topAnchor.constraint(equalTo: image.bottomAnchor, constant: 8), label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4), label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4)])
        imageView = image
        textField = label
    }
    override var isSelected: Bool { didSet { view.layer?.backgroundColor = (isSelected ? NSColor.selectedContentBackgroundColor.withAlphaComponent(0.16) : NSColor.clear).cgColor } }
    func configure(_ entry: FolderEntry, thumbnails: FolderThumbnailProvider) {
        _ = view
        provider?.cancel(request)
        provider = thumbnails
        representedURL = entry.url
        textField?.stringValue = entry.name
        imageView?.image = FolderThumbnailProvider.icon(entry)
        view.setAccessibilityLabel(entry.name)
        request = thumbnails.request(entry) { [weak self] image in
            guard let self, self.representedURL == entry.url, let image else { return }
            self.imageView?.image = image
        }
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        provider?.cancel(request)
        request = nil
        representedURL = nil
    }
}

import AppKit
import SwiftUI
import OSLog

// MARK: - 批处理产物

/// 快压、抽音频、打包等操作的结果。独立于“拖入暂存”的文件列表，
/// 存在期间可直接拖到 Finder 或另存，方便在独立窗口里连续处理。
struct StagedProcessingOutput: Identifiable, Equatable, Sendable {
    let id: UUID
    let url: URL
    let title: String
    let byteCount: Int64
    let createdAt: Date

    init(id: UUID = UUID(), url: URL, title: String, byteCount: Int64, createdAt: Date = Date()) {
        self.id = id
        self.url = url
        self.title = title
        self.byteCount = byteCount
        self.createdAt = createdAt
    }
}

typealias SettingsPalette = PluginPalette
typealias SettingsActionStyle = PluginActionStyle
enum AppLogger {
    static let files = Logger(subsystem: "com.oneboard.plugin.file-processing", category: "files")
}
enum L10n {
    static func tr(_ key: String) -> String { PluginHostBridge.localize(key) }
    static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: tr(key), arguments: args)
    }
}

@objc(OneBoardFileProcessingPluginEntry)
public final class OneBoardFileProcessingPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    public override init() { super.init() }
    @MainActor public func configure(host: OneBoardPluginHostContext) { PluginHostBridge.context = host }
    @MainActor public func activate() {}
    @MainActor public func deactivate() {
        FileProcessingModel.shared.cancel()
        FileProcessingModel.shared.sheet = nil
        FileProcessingWindowManager.shared.close()
    }
    @MainActor public func performAction(_ action: String, payloadJSON: String?) -> String? {
        if action == "toggleFromShortcut" {
            FileProcessingWindowManager.shared.toggleFromShortcut()
            return "{\"ok\":true}"
        }
        guard action == "openFileProcessing" else { return nil }
        struct Input: Decodable {
            let paths: [String]
            let operation: ArchiveSelection.Operation?
        }
        let input = payloadJSON.flatMap { try? JSONDecoder().decode(Input.self, from: Data($0.utf8)) }
        if let input, !input.paths.isEmpty, input.operation == .zip || input.operation == .extract {
            FileProcessingModel.shared.quickArchive(input.paths.map { URL(fileURLWithPath: $0, isDirectory: false) },
                                                    extract: input.operation == .extract)
            return "{\"ok\":true}"
        }
        FileProcessingWindowManager.shared.show()
        if let input, !input.paths.isEmpty {
            FileProcessingModel.shared.add(input.paths.map { URL(fileURLWithPath: $0, isDirectory: false) },
                                           replace: true, operation: input.operation)
        }
        return "{\"ok\":true}"
    }
}

struct ProcessingInput: Identifiable, Sendable {
    let url: URL
    let size: Int64
    var id: URL { url }
    /// Only materialize explicitly requested files, never enumerate a cloud directory on selection.
    static func prepareCloudFile(_ url: URL) async throws {
        guard !url.hasDirectoryPath else { return }
        func isRemote() throws -> Bool {
            var file = url
            file.removeAllCachedResourceValues()
            return try file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
                .ubiquitousItemDownloadingStatus == .notDownloaded
        }
        guard try isRemote() else { return }
        try FileManager.default.startDownloadingUbiquitousItem(at: url)
        let deadline = ContinuousClock.now + .seconds(90)
        while try isRemote() {
            guard ContinuousClock.now < deadline else {
                throw FileToolError(L10n.tr("iCloud 下载超时，请在访达中下载后重试"))
            }
            try await Task.sleep(for: .milliseconds(400))
        }
    }

    init(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey,.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey])
        guard url.isFileURL, url.path != "/", values.isSymbolicLink != true,
              values.isDirectory == true || values.isRegularFile == true else {
            throw StagedBatchError.fileUnreadable(url.lastPathComponent)
        }
        self.url = URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: values.isDirectory == true)
        size = Int64(values.fileSize ?? 0)
    }
}

enum FileJob: Sendable {
    case pack(ArchiveOptions), extract(ArchiveOptions), rename([String])
    case compress(StagedCompressionPreset), audio, convert(StagedImageFormat), merge, pdf(MediaTools.PDFAction)
    case video(MediaTools.VideoAction), privacy

    func execute(_ urls: [URL], in dir: URL) async throws -> ([URL],String?) {
        typealias Batch = StagedFileBatchProcessor
        let result: StagedBatchResult
        switch self {
        case .pack(let options): return (try FileEngine.archive(urls, options: options, in: dir),nil)
        case .extract(let options): return (try FileEngine.extract(urls, options: options, in: dir),nil)
        case .rename(let names): return (try FileEngine.renameCopies(urls, names, in: dir),nil)
        case .compress(let preset): result = try await Batch.compressMixedFiles(from: urls, preset: preset, destinationDir: dir)
        case .audio: result = try await Batch.extractAudioToM4A(from: urls, destinationDir: dir)
        case .convert(let format): result = try Batch.convertImages(from: urls, format: format, destinationDir: dir)
        case .merge: result = try Batch.mergeToPDF(from: urls, destinationDir: dir)
        case .pdf, .video, .privacy:
            var files = [URL]()
            for url in urls {
                try Task.checkCancellation()
                let folder = try FileEngine.makeJob(in: dir)
                switch self {
                case .pdf(let action): files += try MediaTools.pdf(url, action: action, in: folder)
                case .video(let action): files.append(try await MediaTools.video(url, action: action, in: folder))
                case .privacy:
                    if Batch.isSupportedImageURL(url) {
                        files += try Batch.stripImageMetadata(from: [url], destinationDir: folder).outputURLs
                    } else if Batch.isSupportedPDFURL(url) {
                        files += try MediaTools.pdf(url, action: .clean, in: folder)
                    } else if Batch.isSupportedVideoURL(url) {
                        files.append(try await MediaTools.video(url, action: .clean, in: folder))
                    }
                default: break
                }
            }
            return (files,nil)
        }
        return (result.outputURLs,result.summaryText)
    }
}

@MainActor
final class FileProcessingModel: ObservableObject {
    static let shared = FileProcessingModel()
    @Published var inputs = [ProcessingInput]()
    @Published var selection = Set<URL>()
    @Published var processingOutputs = [StagedProcessingOutput]()
    @Published var sheet: ProcessingSheet?
    @Published var stagingError: String?
    @Published var batchStatusText: String?
    @Published var isBatchProcessing = false
    @Published var preview = [String]()
    @Published var sheetError: String?
    private var finderDestination: URL?
    private var current: Task<Void,Never>?
    private var owned = Set<URL>()
    private let resources = ResourceManager(taskScheduler: .init(capacity: 1))
    var urls: [URL] { inputs.map(\.url).filter(selection.contains) }
    var archives: [URL] { urls.filter(ArchiveSelection.isArchive) }

    var savesBesideSource: Bool { finderDestination != nil }
    func cancel() { current?.cancel() }
    func finishPendingPreview() async { await current?.value }

    // Keep the workbench selection and unsaved outputs intact during Finder actions.
    func quickArchive(_ sources: [URL], extract: Bool) {
        guard !sources.isEmpty, sources.count <= 512, !isBatchProcessing, sheet == nil else {
            FileProcessingWindowManager.shared.show()
            stagingError = L10n.tr("请等待当前任务完成")
            return
        }
        run({
            let files = try sources.map { try ProcessingInput($0).url }
            let targets = extract ? files.filter(ArchiveSelection.isArchive) : files
            guard let first = targets.first else { throw StagedBatchError.noSupportedFiles }
            for url in targets { try await ProcessingInput.prepareCloudFile(url) }
            let dir = try FileEngine.makeJob()
            defer { try? FileManager.default.removeItem(at: dir) }
            let job: FileJob = extract ? .extract(.init()) : .pack(.init())
            let (results, _) = try await job.execute(targets, in: dir)
            try Task.checkCancellation()
            guard !results.isEmpty else { throw StagedBatchError.noSupportedFiles }
            let name = !extract && targets.count == 1 && ArchiveSelection.isArchive(first)
                ? first.lastPathComponent + ".zip" : nil
            return try FileEngine.save(results, in: first.deletingLastPathComponent(), singleName: name)
        }, failure: { [weak self] error in
            FileProcessingWindowManager.shared.show()
            if extract, error is FileToolError {
                self?.add(sources, replace: true, operation: .extract, passwordError: error.localizedDescription)
            } else { self?.stagingError = error.localizedDescription }
        }) { [weak self] files in
            self?.batchStatusText = L10n.format("已生成 %@ 项", String(files.count))
        }
    }

    private func run<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T,
                                  failure: ((Error) -> Void)? = nil,
                                  complete: @escaping (T) -> Void) {
        guard !isBatchProcessing, resources.taskScheduler.tryEnqueue(taskId: "file-processing") else {
            stagingError = L10n.tr("请等待当前任务完成")
            return
        }
        isBatchProcessing = true
        batchStatusText = nil
        sheetError = nil
        let task = Task.detached(priority: .utility) { try await operation() }
        current = Task {
            let result = await withTaskCancellationHandler(operation: { await task.result }, onCancel: { task.cancel() })
            isBatchProcessing = false
            _ = resources.taskScheduler.dequeue()
            current = nil
            switch result {
            case .success(let value): complete(value)
            case .failure(let error):
                if Task.isCancelled || error is CancellationError { return }
                if let failure { failure(error); return }
                if sheet != nil { sheetError = error.localizedDescription }
                else { stagingError = error.localizedDescription }
            }
        }
    }

    func add(_ sources: [URL], replace: Bool = false, operation: ArchiveSelection.Operation? = nil, passwordError: String? = nil) {
        guard sheet == nil else { return }
        let existing = replace ? [] : inputs
        guard !sources.isEmpty, sources.count + existing.count <= 512 else {
            stagingError = L10n.tr("一次最多处理 512 项")
            return
        }
        run({
            try sources.map { try ProcessingInput($0) }
        }) { [self] files in
            var seen = Set<URL>()
            inputs = (existing + files).filter { seen.insert($0.url).inserted }
            if replace { selection.removeAll() }
            selection.formUnion(files.map(\.url))
            finderDestination = operation == nil ? nil : urls.first?.deletingLastPathComponent()
            switch operation {
            case .zip: process(.pack(.init()), urls)
            case .pack: present(.pack)
            case .extract:
                if let passwordError { present(.extract); sheetError = passwordError }
                else if !archives.isEmpty { process(.extract(.init()), archives, retryPassword: true) }
                else { present(.pack) }
            case .preview: present(.preview)
            case nil: break
            }
        }
    }

    func present(_ kind: ProcessingSheet) {
        preview = []
        sheetError = nil
        sheet = kind
    }

    func dismiss() {
        sheet = nil
        preview = []
        sheetError = nil
        finderDestination = nil
    }

    func inspect(_ url: URL, password: String) {
        preview = []
        run({
            try await ProcessingInput.prepareCloudFile(url)
            return try FileEngine.contents(url, password: password)
        }) { self.preview = $0 }
    }

    func renamePreview(_ options: RenameOptions) {
        let sources = urls
        preview = []
        run({ try FileEngine.names(sources, options) }) { self.preview = $0 }
    }

    func process(_ job: FileJob, _ sources: [URL], retryPassword: Bool = false, send: Bool = false) {
        guard !sources.isEmpty else { return }
        guard owned.count < 24 || finderDestination != nil else {
            dismiss()
            stagingError = L10n.tr("请先保存需要的结果并清空列表，再继续处理")
            return
        }
        let destination = finderDestination
        let active = Set(owned.map(\.lastPathComponent))
        dismiss()
        run({
            FileEngine.expireJobs(except: active)
            let dir = try FileEngine.makeJob()
            do {
                for url in sources where url.hasDirectoryPath {
                    let source = url.resolvingSymlinksInPath().standardizedFileURL.path
                    guard !dir.resolvingSymlinksInPath().path.hasPrefix(source + "/") else {
                        throw FileToolError(L10n.tr("请选择其他输出位置"))
                    }
                }
                for url in sources {
                    try Task.checkCancellation()
                    try await ProcessingInput.prepareCloudFile(url)
                }
                let (files, summary) = try await job.execute(sources, in: dir)
                try Task.checkCancellation()
                guard !files.isEmpty else { throw StagedBatchError.noSupportedFiles }
                let saved: [URL]
                if let destination {
                    saved = try FileEngine.save(files, in: destination)
                    try? FileManager.default.removeItem(at: dir)
                } else { saved = files }
                let outputs = saved.map { file in
                    let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    return StagedProcessingOutput(url: file, title: file.lastPathComponent, byteCount: Int64(bytes))
                }
                return (outputs,summary,dir,false)
            } catch {
                try? FileManager.default.removeItem(at: dir)
                if retryPassword, !Task.isCancelled, error is FileToolError {
                    return ([StagedProcessingOutput](), Optional(error.localizedDescription),dir,true)
                }
                throw error
            }
        }) { [self] (value: ([StagedProcessingOutput],String?,URL,Bool)) in
            let (outputs,summary,dir,retry) = value
            if retry {
                finderDestination = destination
                present(.extract)
                sheetError = summary
                return
            }
            if destination == nil { owned.insert(dir) }
            processingOutputs = Array((outputs + processingOutputs).prefix(10000))
            batchStatusText = summary ?? L10n.format("已生成 %@ 项",String(outputs.count))
            if send { transfer(outputs.map(\.url)) }

        }
    }

    func save(_ files: [URL], to dir: URL, name: String? = nil) {
        run({ try FileEngine.save(files, in: dir, singleName: name) }) { saved in
            self.batchStatusText = L10n.format("已保存 %@ 个文件到「%@」", String(saved.count), dir.lastPathComponent)
        }
    }

    func transfer(_ files: [URL]) {
        guard let payload = try? JSONEncoder().encode(["files": files.map(\.path)]),
              PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.file-staging",
                  action: "openLanDrop", payloadJSON: String(decoding: payload, as: UTF8.self)) != nil else {
            stagingError = L10n.tr("请启用文件暂存插件")
            return
        }
    }

    func clearProcessingOutputs() {
        let jobs = owned
        run({ for dir in jobs { try? FileManager.default.removeItem(at: dir) } }) { [self] _ in
            processingOutputs.removeAll()
            owned.removeAll()
            batchStatusText = nil
        }
    }
}

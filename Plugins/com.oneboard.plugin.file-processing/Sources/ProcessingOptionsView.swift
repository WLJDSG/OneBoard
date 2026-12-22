import SwiftUI
import AVFoundation

@MainActor
struct ProcessingOptionsView: View {
    @ObservedObject var model: FileProcessingModel
    let kind: ProcessingSheet
    @State private var draft = FileToolDraft()
    @State private var prepared: FileToolDraft?
    @State private var duration = 0.0

    private var sources: [URL] {
        switch kind {
        case .extract, .preview: return model.archives
        case .trim: return Array(model.urls.filter(StagedFileBatchProcessor.isSupportedVideoURL).prefix(1))
        case .pack, .rename: return model.urls
        }
    }

    var body: some View {
        let files = sources
        let changed = kind == .rename && prepared != draft
        FileToolPanel(kind: kind, archiveURL: kind == .preview && files.indices.contains(draft.index) ? files[draft.index] : nil, names: files.map(\.lastPathComponent), draft: $draft,
                      rows: changed ? [] : model.preview, busy: model.isBatchProcessing,
                      error: changed ? nil : model.sheetError, duration: duration,
                      besideSource: model.savesBesideSource, read: inspect, submit: submit) {
            model.cancel()
            model.dismiss()
        }
        .interactiveDismissDisabled(model.isBatchProcessing)
        .onAppear { if kind == .preview { inspect() } }
        .onChange(of: draft.password) { _, _ in
            if kind == .preview { model.preview = []; draft.member = "" }
        }
        .task(id: draft) {
            guard kind == .rename else { return }
            let input = draft
            guard input.start >= 0, !input.template.isEmpty,
                  input.rule != 1 || !input.find.isEmpty else { return }
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            await model.finishPendingPreview()
            guard !Task.isCancelled, model.sheet == .rename, input == draft else { return }
            let useReplace = input.rule != 0
            model.renamePreview(.init(pattern: input.template, find: useReplace ? input.find : "",
                replacement: input.replacement, regex: useReplace && input.regex, start: input.start))
            prepared = input
        }
        .task {
            guard kind == .trim, let file = files.first else { return }
            do {
                let seconds = try await AVURLAsset(url: file).load(.duration).seconds
                guard !Task.isCancelled, seconds.isFinite, seconds > 0 else { return }
                duration = seconds
                draft.end = seconds
            } catch {
                if !Task.isCancelled { model.sheetError = error.localizedDescription }
            }
        }
    }

    private func inspect() {
        guard sources.indices.contains(draft.index) else { return }
        draft.member = ""
        model.inspect(sources[draft.index], password: draft.password)
    }

    private func submit() {
        let files = sources
        guard !files.isEmpty, !model.isBatchProcessing else { return }
        switch kind {
        case .pack:
            let options = ArchiveOptions(format: draft.format,
                password: draft.encrypted && draft.supportsEncryption ? draft.password : "",
                volume: draft.split && draft.supportsEncryption ? draft.volume : 0)
            model.process(.pack(options), files)
        case .extract:
            model.process(.extract(.init(password: draft.password)), files, retryPassword: true)
        case .preview:
            guard files.indices.contains(draft.index), !model.preview.isEmpty else { return }
            model.process(.extract(.init(password: draft.password, member: draft.member)), [files[draft.index]])
        case .rename:
            guard prepared == draft, model.preview.count == files.count else { return }
            model.process(.rename(model.preview), files)
        case .trim:
            let range = RecordingTrimRange(startSeconds: draft.begin, endSeconds: draft.end)
            guard range.isValid(forTotalDuration: duration) else { return }
            model.process(.video(.trim(range)), files)
        }
    }
}

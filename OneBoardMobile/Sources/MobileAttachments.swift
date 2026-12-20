import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// PhotosPicker grants temporary read access for the duration of import only.
private final class MobilePhoto: Transferable, @unchecked Sendable {
    let file: URL
    private init(file: URL) { self.file = file }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { source in
            try Task.checkCancellation()
            let metadata = try source.file.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
            ])
            guard metadata.isRegularFile == true, metadata.isSymbolicLink == false,
                  let bytes = metadata.fileSize, bytes > 0,
                  ob_remote_file_region_v1(UInt64(bytes), 0, 0, 1, 128) == 1
            else { throw CocoaError(.fileReadTooLarge) }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let file = directory.appendingPathComponent(source.file.lastPathComponent)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let item = MobilePhoto(file: file)
            try FileManager.default.copyItem(at: source.file, to: item.file)
            try Task.checkCancellation()
            return item
        }
    }

    deinit {
        let directory = file.deletingLastPathComponent()
        DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: directory) }
    }
}

@MainActor
final class MobileAttachments: ObservableObject {
    @Published private(set) var pending: URL?
    @Published fileprivate var message: LocalizedStringKey?
    @Published fileprivate var loading = false
    private var pendingPhoto: MobilePhoto?
    private var sentPhoto: MobilePhoto?

    fileprivate func stage(_ file: URL, photo: MobilePhoto? = nil) {
        pendingPhoto = photo
        pending = file
        message = nil
    }

    fileprivate func send(using session: RemoteSession) {
        guard session.connected, let pending, !loading else { return }
        if let pendingPhoto { sentPhoto = pendingPhoto }
        session.sendFile(pending)
        reset()
    }

    fileprivate func reset() {
        pendingPhoto = nil
        pending = nil
        message = nil
    }

    func clear() {
        reset()
        sentPhoto = nil
    }
}

@MainActor
struct AttachmentPicker: View {
    @ObservedObject var session: RemoteSession
    @ObservedObject var attachments: MobileAttachments
    @State private var photo: PhotosPickerItem?
    @State private var choosing = false
    @State private var photos = false

    var body: some View {
        Menu {
            #if ONEBOARD_REMOTE_UI_TESTS
            Button("测试文稿") {
                Task {
                    let file = try? await Task.detached(priority: .utility) {
                        let url = FileManager.default.temporaryDirectory.appendingPathComponent("OneBoardFixture.txt")
                        try Data(repeating: 0x5a, count: 40960).write(to: url, options: .atomic)
                        return url
                    }.value
                    if let file { attachments.stage(file) }
                }
            }
            if let file = Bundle.main.url(forResource: "AppIcon60x60@2x", withExtension: "png") {
                Button("测试图片") { attachments.stage(file) }
            }
            #endif
            Button {
                session.releaseAll()
                choosing = true
            } label: { Label("选择文件", systemImage: "folder") }
            Button {
                session.releaseAll()
                photos = true
            } label: { Label("选择照片", systemImage: "photo") }
        } label: {
            Group {
                if attachments.loading { ProgressView() }
                else { Image(systemName: "plus.circle.fill").font(.title2) }
            }.frame(width: 44, height: 44)
        }
        .accessibilityLabel("添加附件")
        .disabled(attachments.loading)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): attachments.stage(url)
            case .failure: attachments.message = "文件不可用，请重新选择"
            }
        }
        .photosPicker(isPresented: $photos, selection: $photo, matching: .images)
        .task(id: photo) {
            guard let photo else { return }
            attachments.loading = true
            defer {
                attachments.loading = false
                self.photo = nil
            }
            do {
                guard let item = try await photo.loadTransferable(type: MobilePhoto.self) else {
                    throw CocoaError(.fileReadUnsupportedScheme)
                }
                try Task.checkCancellation()
                guard session.connected else { return }
                attachments.stage(item.file, photo: item)
            } catch {
                if !Task.isCancelled { attachments.message = "无法读取照片，请检查文件大小或重新选择" }
            }
        }
    }
}

@MainActor
struct StagedAttachment: View {
    @ObservedObject var session: RemoteSession
    @ObservedObject var attachments: MobileAttachments

    var body: some View {
        if let message = attachments.message {
            Text(message).font(.footnote).foregroundStyle(.secondary)
        }
        if let file = attachments.pending {
            HStack {
                Label(file.lastPathComponent, systemImage: "doc")
                    .font(.subheadline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button { attachments.reset() } label: {
                    Image(systemName: "xmark.circle").frame(width: 44, height: 44)
                }.accessibilityLabel("移除附件")
                Button("发送") { attachments.send(using: session) }
                    .buttonStyle(.borderedProminent).disabled(attachments.loading)
            }
        }
    }
}

@MainActor
struct MobileFilePanel: View {
    @ObservedObject var session: RemoteSession
    @ObservedObject var attachments: MobileAttachments

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("发送到 Mac").font(.headline)
                    Spacer()
                    AttachmentPicker(session: session, attachments: attachments)
                }
                StagedAttachment(session: session, attachments: attachments)
                if !session.transferStatus.isEmpty {
                    Text(session.transferStatus).font(.callout)
                }
                Text("每次发送一个文件，接收权限由 Mac 设置。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.scrollBounceBehavior(.basedOnSize)
    }
}

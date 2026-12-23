import AppKit
import SwiftUI

enum OneBoardFolderAccess: String, CaseIterable, Identifiable {
    case desktop, iCloud
    var id: String { rawValue }
    var title: String { self == .desktop ? "桌面文件夹" : "iCloud Drive" }
    var purpose: String { self == .desktop ? "截图与桌面新建" : "iCloud 配置备份" }
    var expectedURL: URL {
        if self == .iCloud { return ICloudBackupStore.driveRoot }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first!
    }
    var bookmarkKey: String { "local.folderAccess." + rawValue }
}

final class AuthorizedFolder {
    let url: URL
    private let scoped: Bool
    init(url: URL) { self.url = url; scoped = url.startAccessingSecurityScopedResource() }
    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}

/// 本机书签不参与云备份；启动仅检查本地记录，不探测未授权的用户目录。
struct FolderAccessStore {
    var defaults: UserDefaults = .standard
    func hasRecord(_ kind: OneBoardFolderAccess) -> Bool { defaults.data(forKey: kind.bookmarkKey) != nil }
    func savedURL(_ kind: OneBoardFolderAccess) -> URL? { try? resolve(kind).url }
    func resolve(_ kind: OneBoardFolderAccess) throws -> AuthorizedFolder {
        guard let data = defaults.data(forKey: kind.bookmarkKey) else { throw FolderAccessError.required(kind.title) }
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
        let access = AuthorizedFolder(url: url)
        if stale { try save(url, for: kind) }
        return access
    }
    static func matchesDirectory(_ url: URL, expected: URL) -> Bool {
        url.resolvingSymlinksInPath().standardizedFileURL.path == expected.resolvingSymlinksInPath().standardizedFileURL.path
    }
    func save(_ url: URL, for kind: OneBoardFolderAccess) throws {
        let access = AuthorizedFolder(url: url)
        defer { withExtendedLifetime(access) {} }
        let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(data, forKey: kind.bookmarkKey)
    }
    func remove(_ kind: OneBoardFolderAccess) { defaults.removeObject(forKey: kind.bookmarkKey) }
}

enum FolderAccessError: LocalizedError {
    case required(String)
    var errorDescription: String? {
        switch self { case .required(let title): return L10n.tr("请连接") + " " + L10n.tr(title) }
    }
}

@MainActor
enum FolderAuthorization {
    static func choose(_ kind: OneBoardFolderAccess, completion: @escaping (Result<Bool, Error>) -> Void) {
        let panel = NSOpenPanel()
        panel.title = L10n.tr("连接") + " " + L10n.tr(kind.title)
        panel.message = L10n.tr(kind.purpose)
        panel.prompt = L10n.tr("允许访问")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = FolderAccessStore().savedURL(kind) ?? kind.expectedURL
        WindowSessionCoordinator.shared.beginPermissionFlow()
        panel.begin { response in
            Task { @MainActor in
                defer { WindowSessionCoordinator.shared.completePermissionFlow(restoreOrigin: true) }
                guard response == .OK, let url = panel.url else { completion(.success(false)); return }
                do {
                    if kind == .desktop && !FolderAccessStore.matchesDirectory(url, expected: kind.expectedURL) {
                        throw NSError(domain: "FolderAccessStore", code: -1, userInfo: [NSLocalizedDescriptionKey: "请选择" + kind.title])
                    }
                    try FolderAccessStore().save(url, for: kind)
                    NotificationCenter.default.post(name: .folderAuthorizationChanged, object: nil)
                    completion(.success(true))
                } catch { completion(.failure(error)) }
            }
        }
    }
}

extension Notification.Name {
    static let folderAuthorizationChanged = Notification.Name("OneBoardFolderAuthorizationChanged")
}

struct FolderAuthorizationView: View {
    var kinds = OneBoardFolderAccess.allCases
    @State private var saved: Set<OneBoardFolderAccess> = []
    @State private var messages: [OneBoardFolderAccess: String] = [:]
    var body: some View {
        ForEach(kinds) { kind in
            VStack(alignment: .leading, spacing: 4) {
                AuthorizationRow(title: kind.title, icon: kind == .iCloud ? "icloud" : "folder", detail: "",
                                 status: saved.contains(kind) ? "已连接" : "未连接", connected: saved.contains(kind)) {
                    Button(L10n.tr(saved.contains(kind) ? "更改" : "连接")) { choose(kind) }
                    if saved.contains(kind) {
                        Button(L10n.tr("断开")) {
                            FolderAccessStore().remove(kind)
                            saved.remove(kind)
                            messages[kind] = nil
                            if kind == .iCloud { CloudSyncViewModel.shared.setEnabled(false) }
                            NotificationCenter.default.post(name: .folderAuthorizationChanged, object: nil)
                        }.help(L10n.tr("停止目录访问，保留已有文件"))
                    }
                }
                if let message = messages[kind] { Text(message).font(.caption).foregroundStyle(.red) }
            }
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .folderAuthorizationChanged)) { _ in refresh() }
    }
    private func refresh() { saved = Set(kinds.filter { FolderAccessStore().hasRecord($0) }) }
    private func choose(_ kind: OneBoardFolderAccess) {
        FolderAuthorization.choose(kind) { result in
            switch result {
            case .success(let connected):
                if connected {
                    refresh(); messages[kind] = nil
                    if kind == .iCloud { CloudSyncViewModel.shared.folderAuthorizationDidChange() }
                }
            case .failure(let error): messages[kind] = error.localizedDescription
            }
        }
    }
}

import AppKit

@MainActor
enum DesktopFileCreation {
    static func create(kind: FinderFileKind) {
        do {
            let access = FolderAccessStore().hasRecord(.desktop) ? try FolderAccessStore().resolve(.desktop) : nil
            defer { withExtendedLifetime(access) {} }
            let desktop = try access?.url ?? FileManager.default.url(for: .desktopDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: false)
            let file = try FinderFileCreator.create(kind: kind, in: desktop.resolvingSymlinksInPath())
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } catch {
            let alert = NSAlert()
            alert.messageText = "无法在桌面新建文件"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}

extension FinderFileCreationRequest {
    /// The desktop already displays the new file. Only reveal files created in other folders.
    func createFileForReveal(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        desktop: URL? = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
    ) throws -> URL? {
        let directory = try creationDirectory()
        let file = try FinderFileCreator.create(kind: kind, in: directory)
        let local = home.appendingPathComponent("Desktop", isDirectory: true)
        let cloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Desktop", isDirectory: true)
        let target = directory.resolvingSymlinksInPath().standardizedFileURL.path
        let onDesktop = [desktop ?? local, local, cloud].contains {
            $0.resolvingSymlinksInPath().standardizedFileURL.path == target
        }
        return onDesktop ? nil : file
    }
}

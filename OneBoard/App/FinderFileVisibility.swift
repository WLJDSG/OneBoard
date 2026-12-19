import AppKit
import Darwin
import OneBoardCore

/// Modify the BSD hidden flag on the selected item only. Never rename dotfiles or follow a symlink.
enum FinderFileVisibility {
    static func setHidden(_ hidden: Bool, at url: URL) throws {
        guard url.isFileURL, !url.lastPathComponent.hasPrefix("."), url.path != "/" else { throw CocoaError(.fileWriteNoPermission) }
        try url.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw CocoaError(.fileWriteInvalidFileName) }
            var info = stat()
            guard lstat(path, &info) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let mode = info.st_mode & Darwin.S_IFMT
            guard mode == Darwin.S_IFREG || mode == Darwin.S_IFDIR else { throw CocoaError(.fileWriteUnsupportedScheme) }
            let flags = hidden ? info.st_flags | UInt32(UF_HIDDEN) : info.st_flags & ~UInt32(UF_HIDDEN)
            guard flags != info.st_flags else { return }
            guard lchflags(path, flags) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            (url as NSURL).removeCachedResourceValue(forKey: .isHiddenKey)
        }
    }
}

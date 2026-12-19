import Darwin
import Foundation
import OneBoardCore

/// WidgetKit 的扩展不一定出现在 NSRunningApplication 列表中。覆盖安装后只处理仍映射旧文件的进程。
enum WidgetExtensionRecovery {
    struct FileIdentity: Equatable {
        let path: String
        let device: UInt64
        let inode: UInt64

        func supersedes(_ running: Self) -> Bool {
            path == running.path && device == running.device && inode != 0 && running.inode != 0
                && inode != running.inode
        }
    }

    static func executableMapping(pid: pid_t) -> FileIdentity? {
        guard pid > 1 else { return nil }
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return nil }
        let executable = String(cString: path)
        var region = proc_regionwithpathinfo()
        let size = Int32(MemoryLayout.size(ofValue: region))
        // 只接受主程序自身的首段映射，不将动态库、同名程序或无法读取的进程视为过期。
        guard proc_pidinfo(pid, PROC_PIDREGIONPATHINFO, 0, &region, size) == size else { return nil }
        let mapped = withUnsafeBytes(of: &region.prp_vip.vip_path) {
            String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        guard mapped == executable else { return nil }
        let info = region.prp_vip.vip_vi.vi_stat
        return FileIdentity(path: mapped, device: UInt64(truncatingIfNeeded: info.vst_dev), inode: info.vst_ino)
    }

    @concurrent
    static func retireOutdatedExtension(in bundle: URL) async {
        let path = bundle.appendingPathComponent("Contents/PlugIns/OneBoardWidgets.appex/Contents/MacOS/OneBoardWidgets",
                                                  isDirectory: false).path
        var file = stat()
        guard lstat(path, &file) == 0, file.st_mode & S_IFMT == S_IFREG else { return }
        let installed = FileIdentity(path: path, device: UInt64(truncatingIfNeeded: file.st_dev), inode: file.st_ino)
        let result = ProcessRunner.run(executablePath: "/usr/bin/pgrep",
                                       arguments: ["-x", "-U", String(getuid()), "OneBoardWidgets"], timeout: 2)
        guard !result.timedOut, result.exitCode == 0 else { return }
        for candidate in result.stdoutString.split(whereSeparator: \.isNewline) {
            guard !Task.isCancelled, let pid = pid_t(candidate), let running = executableMapping(pid: pid),
                  installed.supersedes(running) else { continue }
            // 再核对磁盘和进程，避免更新期间路径再次被替换，或 PID 已被新实例复用。
            guard lstat(path, &file) == 0, file.st_ino == installed.inode,
                  executableMapping(pid: pid) == running else { continue }
            guard kill(pid, SIGTERM) == 0 else {
                AppLogger.app.warning("[Widgets] 过期小组件扩展退出请求失败")
                continue
            }
            for _ in 0..<10 {
                if kill(pid, 0) != 0 || Task.isCancelled { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            if executableMapping(pid: pid) == running {
                AppLogger.app.warning("[Widgets] 过期小组件扩展尚未退出")
            } else {
                AppLogger.app.notice("[Widgets] 旧版小组件扩展已退出")
            }
        }
    }
}

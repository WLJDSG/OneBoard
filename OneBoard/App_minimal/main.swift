import AppKit
import Darwin
import OneBoardKit

if CommandLine.arguments.contains("--import-cc-switch") {
    do {
        print(try OneBoardCommandLine.importExternalProvider())
        exit(EXIT_SUCCESS)
    } catch {
        fputs("CC Switch import failed: \(error.localizedDescription)\n", stderr)
        exit(EXIT_FAILURE)
    }
}

// 模块隔离架构：NSStatusItem 必须在入口模块创建，确保 macOS 26 兼容性
// 业务代码全部在 OneBoardKit 独立模块中
if MainActor.assumeIsolated({ BasicInteractionRuntime.runIfRequested() }) { exit(EXIT_SUCCESS) }
guard let instanceLock = SingleInstanceLock.acquire() else {
    exit(EXIT_SUCCESS)
}
// 仅对 OneBoard 自身进程启用覆盖式滚动条，避免外接鼠标或系统「始终显示滚动条」时
// 让 SwiftUI 的 .scrollIndicators(.hidden) 失效并露出白色传统滚动条轨道。
UserDefaults.standard.set("WhenScrolling", forKey: "AppleShowScrollBars")
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
let calendarItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
let macItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
statusItem.autosaveName = "OneBoard.Main"
calendarItem.autosaveName = "OneBoard.Calendar"
macItem.autosaveName = "OneBoard.MacStatus"
MainActor.assumeIsolated {
    MenuBarManager.shared.configure(statusItem: statusItem, calendarItem: calendarItem, macItem: macItem)
}

let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate

withExtendedLifetime((instanceLock, delegate)) { app.run() }

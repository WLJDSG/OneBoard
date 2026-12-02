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

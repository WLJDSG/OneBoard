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
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
MainActor.assumeIsolated { MenuBarOrganizerHost.prepareForLaunch() }

let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
let calendarItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
let macItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
statusItem.autosaveName = "OneBoard.Main"
calendarItem.autosaveName = "OneBoard.Calendar"
macItem.autosaveName = "OneBoard.MacStatus"
// 菜单栏引擎先完成自己的偏好预初始化，再通过入口模块创建分隔项。
// 保留 macOS 26 的入口模块创建约束，同时严格沿用上游创建时序。
@MainActor
final class OrganizerStatusItemFactory: NSObject {
    private var items: [String: NSStatusItem] = [:]
    @objc func createStatusItem(_ name: NSString) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: 0)
        items[name as String] = item
        return item
    }
}
let organizerFactory = MainActor.assumeIsolated { OrganizerStatusItemFactory() }
MainActor.assumeIsolated {
    MenuBarManager.shared.configure(statusItem: statusItem, calendarItem: calendarItem, macItem: macItem)
    MenuBarOrganizerHost.shared.configure(main: statusItem, factory: organizerFactory)
}

let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate

withExtendedLifetime(delegate) { app.run() }

import AppKit
import OneBoardCore
import SwiftUI

struct SettingsTab {
    var title: String
    var systemImage: String
    var iconColor: Color? = nil
}

@main
@MainActor
struct OneBoardPrototypeApp {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--check-access") {
            do {
                try ToolAccessPreview.checkExamples()
                print("AI 工具访问交互检查通过")
                return
            } catch {
                fputs("\(error)\n", stderr)
                exit(1)
            }
        }
        if args.contains("--list") {
            print("Surfaces:")
            for s in PrototypeSurface.allCases {
                print("  \(s.rawValue)\t\(s.shortTitle)")
            }
            print("Settings Tabs:")
            for t in ProtoSettingsTab.allCases where t != .iCloud {
                print("  \(t.rawValue)\t\(t.title)")
            }
            exit(0)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(args.contains("--render") && args.contains("--workspace") ? .accessory : .regular)
        let state = PrototypeState()

        state.darkMode = args.contains("--dark")
        if args.contains("--sidebar-editing") {
            state.sidebarEditing = true
        }
        if args.contains("--figma-canvas") {
            state.figmaCanvasActive = true
        }
        if args.contains("--figma-css") {
            state.figmaShowCSSDrawer = true
        }
        if args.contains("--figma-dock-zones") {
            state.figmaShowDockZones = true
        }
        if let idx = args.firstIndex(of: "--figma-select"), args.count > idx + 1 {
            state.figmaSelectedNode = args[idx + 1]
        }
        if let idx = args.firstIndex(of: "--theme"), args.count > idx + 1 {
            state.selectedThemeID = args[idx + 1]
        }
        if args.contains("--highlight-iterating") {
            state.highlightIteratingOnly = true
        }
        if args.contains("--files-focus-bottom") {
            state.filesFocusBottom = true
        }
        if let idx = args.firstIndex(of: "--overlay"), args.count > idx + 1 {
            state.showcaseOverlay = args[idx + 1]
        }
        if let idx = args.firstIndex(of: "--toast"), args.count > idx + 1 {
            state.pluginToastMessage = args[idx + 1]
        }
        if let idx = args.firstIndex(of: "--surface"), args.count > idx + 1,
           let parsed = PrototypeSurface(rawValue: args[idx + 1]) {
            state.surface = parsed
        }
        if let idx = args.firstIndex(of: "--tab"), args.count > idx + 1,
           let tab = ProtoSettingsTab(rawValue: args[idx + 1]) {
            state.selectedSettingsTab = tab
        }
        if let idx = args.firstIndex(of: "--plugin-tab"), args.count > idx + 1 {
            let map: [String: ProtoPluginSectionTab] = [
                "installed": .installed, "market": .market, "developer": .developer,
            ]
            if let parsed = map[args[idx + 1]] ?? ProtoPluginSectionTab(rawValue: args[idx + 1]) {
                state.pluginSectionTab = parsed
            }
        }
        if let idx = args.firstIndex(of: "--installed-query"), args.count > idx + 1 {
            state.installedPluginQuery = args[idx + 1]
        }
        if let idx = args.firstIndex(of: "--installed-filter"), args.count > idx + 1,
           ["全部", "官方", "三方"].contains(args[idx + 1]) {
            state.pluginInstalledFilter = args[idx + 1]
        }
        if let idx = args.firstIndex(of: "--market-source"), args.count > idx + 1 {
            state.selectedMarketplaceSourceID = args[idx + 1]
            if args[idx + 1] == "community" {
                state.selectedMarketPluginID = "com.community.json-query"
            }
        }
        if let idx = args.firstIndex(of: "--kb-tab"), args.count > idx + 1 {
            state.kbActiveTab = args[idx + 1]
        }
        if let idx = args.firstIndex(of: "--tool"), args.count > idx + 1 {
            let key = args[idx + 1]
            let english: [String: ProtoTextTool] = [
                "polish": .polish, "summarize": .summarize, "explainError": .explainError,
                "jwt": .jwt, "json": .json, "timestamp": .timestamp, "crypto": .crypto,
                "diff": .diff, "regex": .regex, "cron": .cron, "uuidUlid": .uuidUlid,
                "sanitizeAndTable": .sanitizeAndTable,
                "qrGen": .qrGen, "qrScan": .qrScan, "ip": .ip,
            ]
            if let tool = english[key] ?? ProtoTextTool.allCases.first(where: { $0.rawValue == key }) {
                state.selectedTextTool = tool
            }
        }
        if let idx = args.firstIndex(of: "--tools-layout"), args.count > idx + 1 {
            state.toolsLayout = args[idx + 1]
        }
        if let idx = args.firstIndex(of: "--capture-layout"), args.count > idx + 1 {
            state.captureLayout = args[idx + 1]
        }
        if let idx = args.firstIndex(of: "--palette-query"), args.count > idx + 1 {
            state.paletteQuery = args[idx + 1]
        }

        let isRendering = args.contains("--render")
        let workspace = args.contains("--workspace")
        let standalone = workspace && isRendering && args.contains("--panel")
        if workspace {
            state.workspace = true
            // Show all official tools in the initial layout. Installation is simulated in memory.
            for i in state.pluginItems.indices where state.pluginItems[i].isOfficial {
                state.pluginItems[i].isInstalled = true
                state.pluginItems[i].isEnabled = true
            }
            state.sidebarGroups = PrototypeState.workspaceGroups
            if !args.contains("--tab") { state.selectedSettingsTab = .history }
            if let index = args.firstIndex(of: "--access") {
                let name = args.indices.contains(index + 1) ? args[index + 1] : "off"
                do {
                    state.toolAccess = try ToolAccessPreview.example(name)
                } catch {
                    fputs("\(error)\n", stderr)
                    exit(1)
                }
                state.selectedSettingsTab = .authorization
                state.accessSection = .tools
            }
            if args.contains("--file-tools") { state.filePane = "文件工具" }
            if args.contains("--trash") { state.finderScene = "废纸篓项目" }
        }
        let desk = isRendering && state.surface == .remoteDesktop && state.showcaseOverlay.hasPrefix("desk-")
        var width: CGFloat = workspace ? 1100 : 1280
        var height: CGFloat = workspace ? 860 : 820
        let rootView = Group {
            if standalone {
                WorkspacePanel(state: state) { state.selectedSettingsTab = .menuLayout }
                    .fixedSize().padding(16).background(SettingsPalette.surface)
                    .environment(\.colorScheme, state.darkMode ? .dark : .light)
            } else if workspace {
                SettingsWindowPrototypeView(state: state)
                    .tint(SettingsPalette.accent).buttonStyle(SettingsActionStyle())
            } else if desk {
                RemoteDeviceCenter(overlay: state.showcaseOverlay)
                    .fixedSize().padding(18).background(SettingsPalette.surface)
                    .environment(\.colorScheme, state.darkMode ? .dark : .light)
            } else if isRendering && state.surface == .remoteDesktop {
                RemoteDesktopPrototypeView(state: state)
            } else if state.surface == .launcherAndMenu && state.showcaseOverlay.hasPrefix("launchpad") {
                LauncherAndMenuBarPrototypeView(state: state)
            } else {
                PrototypeShellView(state: state)
            }
        }
        .frame(width: isRendering && !desk && !standalone ? width : nil, height: isRendering && !desk && !standalone ? height : nil)
        let hosting = NSHostingView(rootView: rootView)
        if desk || standalone {
            let fit = hosting.fittingSize
            width = ceil(fit.width)
            height = ceil(fit.height)
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "OneBoard v\(state.appVersion) · 全模块高保真原型样板间"
        window.contentView = hosting
        window.setContentSize(NSSize(width: width, height: height))
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
        window.minSize = desk || standalone ? .zero : NSSize(width: 1040, height: 700)
        window.center()
        window.appearance = NSAppearance(named: state.darkMode ? .darkAqua : .aqua)

        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出样板间", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let editItem = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)
        app.mainMenu = mainMenu

        if workspace && isRendering {
            window.setFrameOrigin(NSPoint(x: -12000, y: -12000))
            window.orderBack(nil)
        } else if args.contains("--background") {
            window.orderBack(nil)
        } else {
            window.makeKeyAndOrderFront(nil)
        }
        if let index = args.firstIndex(of: "--render"), args.count > index + 1 {
            let output = args[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                hosting.layoutSubtreeIfNeeded()
                guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { exit(2) }
                hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(3) }
                do {
                    try png.write(to: URL(fileURLWithPath: output))
                    app.terminate(nil)
                } catch {
                    fputs("\(error)\n", stderr)
                    exit(4)
                }
            }
        } else {
            if !args.contains("--background") { app.activate(ignoringOtherApps: true) }
        }
        app.run()
        _ = window
    }
}

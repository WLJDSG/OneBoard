import AppKit
import SwiftUI

enum L10n {
    static let language = "zh-Hans"
    static func tr(_ value: String) -> String { value }
}

struct SettingsTab {
    var title: String
    var systemImage: String
    var iconColor: Color? = nil
}

@main
@MainActor
struct OneBoardPrototypeApp {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = PrototypeState()
        let args = CommandLine.arguments

        state.darkMode = args.contains("--dark")
        if args.contains("--no-highlight") {
            state.highlightNewFeatures = false
        }
        if let idx = args.firstIndex(of: "--surface"), args.count > idx + 1,
           let parsed = PrototypeSurface(rawValue: args[idx + 1]) {
            state.surface = parsed
        }
        if let idx = args.firstIndex(of: "--tab"), args.count > idx + 1,
           let tab = ProtoSettingsTab(rawValue: args[idx + 1]) {
            state.selectedSettingsTab = tab
        }
        if let idx = args.firstIndex(of: "--tool"), args.count > idx + 1 {
            let key = args[idx + 1]
            let english: [String: ProtoTextTool] = [
                "polish": .polish, "summarize": .summarize, "explainError": .explainError,
                "jwt": .jwt, "json": .json, "timestamp": .timestamp, "crypto": .crypto,
                "diff": .diff, "regex": .regex, "cron": .cron, "uuidUlid": .uuidUlid,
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

        let isRendering = args.contains("--render")
        let width: CGFloat = 1280
        let height: CGFloat = 820
        let rootView = PrototypeShellView(state: state)
            .frame(width: isRendering ? width : nil, height: isRendering ? height : nil)
        let hosting = NSHostingView(rootView: rootView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "OneBoard · 全模块高保真原型样板间"
        window.contentView = hosting
        window.setContentSize(NSSize(width: width, height: height))
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
        window.minSize = NSSize(width: 1040, height: 700)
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

        window.makeKeyAndOrderFront(nil)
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
            app.activate(ignoringOtherApps: true)
        }
        app.run()
        _ = window
    }
}

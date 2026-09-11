import AppKit
import SwiftUI

// 仅为编译仓库现有主题提供最小预览桩；迁入 OneBoardKit 时不要复制本文件。
enum L10n {
    static let language = "zh-Hans"
    static func tr(_ value: String) -> String { value }
}
struct SettingsTab {
    var title: String
    var systemImage: String
}

@main
@MainActor
struct CaptureDesignPreview {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let model = CaptureDesignModel()
        let args = CommandLine.arguments
        model.darkMode = args.contains("--dark")
        if args.contains("--code") { model.analysisTab = "代码" }
        if args.contains("--handoff") { model.deliveryMode = "技术方案" }
        if args.contains("--implement") { model.deliveryMode = "项目实现" }
        let isRendering = args.contains("--render")
        let view = CaptureWorkbenchView(model: model)
        let screen = args.firstIndex(of: "--screen").flatMap { args.count > $0 + 1 ? args[$0 + 1] : nil } ?? "workbench"
        if screen == "replay" { model.prepareReplay() }
        let width: CGFloat = args.contains("--compact") ? 1060 : 1340
        let height: CGFloat = args.contains("--compact") ? 740 : 860
        let hosting = NSHostingView(rootView: view.designScreen(screen)
            .frame(width: screen == "workbench" && isRendering ? width : nil,
                   height: screen == "workbench" && isRendering ? height : nil))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "OneBoard · 网络抓包页面设计"
        window.contentView = hosting
        window.setContentSize(NSSize(width: width, height: height))
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
        window.minSize = NSSize(width: 1040, height: 730)
        window.center()
        window.appearance = NSAppearance(named: model.darkMode ? .darkAqua : .aqua)
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出原型", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let editItem = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu; mainMenu.addItem(editItem); app.mainMenu = mainMenu
        window.makeKeyAndOrderFront(nil)
        if let index = args.firstIndex(of: "--render"), args.count > index + 1 {
            let output = args[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                hosting.layoutSubtreeIfNeeded()
                guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { exit(2) }
                hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(3) }
                do { try png.write(to: URL(fileURLWithPath: output)); app.terminate(nil) }
                catch { fputs("\(error)\n", stderr); exit(4) }
            }
        } else {
            app.activate(ignoringOtherApps: true)
        }
        app.run()
        _ = window
    }
}

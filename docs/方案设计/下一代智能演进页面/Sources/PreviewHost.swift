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
    var iconColor: Color? = nil
}

@main
@MainActor
struct NextGenDesignPreview {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let model = NextGenDesignModel()
        let args = CommandLine.arguments
        model.darkMode = args.contains("--dark")
        if let idx = args.firstIndex(of: "--screen"), args.count > idx + 1,
           let parsed = NextGenScreen(rawValue: args[idx + 1]) {
            model.screen = parsed
        }
        let isRendering = args.contains("--render")
        let width: CGFloat = 1220
        let height: CGFloat = model.screen == .localIntelligence ? 860 : 760
        let rootView = NextGenWorkbenchView(model: model)
            .frame(width: isRendering ? width : nil, height: isRendering ? height : nil)
        let hosting = NSHostingView(rootView: rootView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "OneBoard v1.1 · 下一代智能与效率原型"
        window.contentView = hosting
        window.setContentSize(NSSize(width: width, height: height))
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
        window.minSize = NSSize(width: 980, height: 660)
        window.center()
        window.appearance = NSAppearance(named: model.darkMode ? .darkAqua : .aqua)

        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出原型", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        app.mainMenu = mainMenu

        window.makeKeyAndOrderFront(nil)
        if let index = args.firstIndex(of: "--render"), args.count > index + 1 {
            let output = args[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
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

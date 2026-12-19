import AppKit
import SwiftUI

/// 与暂存插件及 SDK 一同编译。使用真实横向滚动容器，确保移除按钮不会抢走相邻卡片的事件。
@main
struct FileStagingDragRegression {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let plugin = OneBoardFileStagingPluginEntry()
        let island = DynamicIslandStateStore.shared
        island.updateRecordingState(isRecording: true, elapsed: "00:12")
        for count in [0, 1, 123] {
            _ = plugin.performAction("updateStepGuideStatus", payloadJSON: "{\"count\":\(count)}")
            precondition(island.contextMode == .stepGuide(count))
        }
        _ = plugin.performAction("updateStepGuideStatus", payloadJSON: "{}")
        precondition(island.contextMode == .recording)
        island.updateRecordingState(isRecording: false, elapsed: "00:00")
        precondition(island.contextMode == .idle)
        let urls = ["示例 文件.txt", "second.txt"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        let root = ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(urls, id: \.self) { url in
                    Text(url.lastPathComponent).frame(width: 100, height: 36)
                        .overlay(FileDragSource(url: url))
                    Color.clear.frame(width: 18, height: 24)
                        .overlay(FirstMouseClickTarget {})
                }
            }
        }.frame(width: 300, height: 40)
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 300, height: 40),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let host = FileShelfHostingView(rootView: root)
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        var checked = Set<URL>()
        var buttons = 0
        func check(_ view: NSView) {
            if view is FirstMouseClickTarget.Receiver || view is FileDragSource.Source {
                let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: host.superview)
                precondition(host.hitTest(point) === view, "拖出和移除必须命中各自的区域")
                if let source = view as? FileDragSource.Source, let url = source.url {
                    let item = FileDragSource.Source.draggingItem(url: url, at: .zero)
                    let board = NSPasteboard.withUniqueName()
                    defer { board.releaseGlobally() }
                    precondition(board.writeObjects([item.item as! NSURL]))
                    precondition(FileDropTarget.Destination.urls(board) == [url])
                    checked.insert(url)
                } else {
                    buttons += 1
                }
            }
            for child in view.subviews { check(child) }
        }
        check(host)
        precondition(checked == Set(urls) && buttons == urls.count)
        print("PASS: file card hits, remove buttons and file URLs")
    }
}

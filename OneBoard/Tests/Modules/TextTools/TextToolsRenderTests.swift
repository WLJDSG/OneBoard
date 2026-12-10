@testable import OneBoardTextTools
import AppKit
import SwiftUI
import XCTest
@testable import OneBoardKit

final class TextToolsRenderTests: XCTestCase {
    @MainActor
    func testRenderToolsWhenRequested() throws {
        guard let directory = ProcessInfo.processInfo.environment["ONEBOARD_TOOLS_RENDER"] else { throw XCTSkip("按需运行工具箱视觉检查") }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        for dark in [false, true] {
            for tool in TextTool.allCases {
                let model = TextToolsViewModel(tool: tool, input: #"{"message":"你好","count":12345678901234567890}"#)
                if tool == .json { model.input = "" }
                if tool == .explainError, let fixture = ProcessInfo.processInfo.environment["ONEBOARD_TOOLS_IMAGE"] {
                    model.images = [try AIImageAttachment.load(url: URL(fileURLWithPath: fixture))]
                    model.input = "请解释截图中的报错"
                }
                model.output = "## 错误原因\n\n**连接失败**，请检查以下配置。\n\n- 检查服务地址\n- 确认端口可用\n\n```sh\ncurl https://example.com\n```"
                if tool == .json { model.output = try TextToolService.formatJSON(#"{"items":[{"name":"示例","count":12345678901234567890}],"enabled":true}"#) }
                model.addresses = [LocalIPAddress(interface: "en0", address: "192.168.1.10", isIPv6: false)]
                let window = TextToolsWindowManager.makeWindow(model: model)
                defer { window.close() }
                let hosting = NSHostingView(rootView: TextToolsView(model: model).environment(\.colorScheme, dark ? .dark : .light))
                hosting.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                hosting.frame = NSRect(x: 0, y: 0, width: 1160, height: 760)
                window.contentView = hosting
                window.appearance = hosting.appearance
                window.orderFront(nil)
                hosting.layoutSubtreeIfNeeded()
                let frame = try XCTUnwrap(window.contentView?.superview)
                frame.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
                frame.cacheDisplay(in: frame.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(tool.rawValue)-\(dark).png"))
            }
        }
    }
}

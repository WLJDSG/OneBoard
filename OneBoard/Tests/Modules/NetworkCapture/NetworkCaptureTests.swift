@testable import OneBoardNetworkCapture
import XCTest
import GRDB
import SwiftUI
import AppKit
@testable import OneBoardKit
@testable import OneBoardTextTools

final class NetworkCaptureTests: XCTestCase {
    @MainActor func testRequestSelectionKeepsHeaderViewportAndAcceptsFirstWheel() async throws {
        var first = CaptureFlow()
        first.responseHeaders = (0..<80).map { .init(name: "Header-\($0)", value: "Value-\($0)") }
        first.responseBody = Data("{\"data\":[1,2,3]}".utf8)
        var second = first; second.id = UUID().uuidString
        second.responseHeaders[0] = .init(name: "Changed", value: "new request")
        let model = CaptureViewModel(); model.flows = [first, second]; model.selectRows([first.id])
        let host = NSHostingView(rootView: CaptureWorkbenchView(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 850), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        func inspectors(_ view: NSView) -> [CaptureMessageInspectorView] {
            (view as? CaptureMessageInspectorView).map { [$0] } ?? view.subviews.flatMap(inspectors)
        }
        let inspector = try XCTUnwrap(inspectors(host).first)
        inspector.selectSection(1)
        let viewport = inspector.headersViewport
        for index in 0..<10 {
            model.selectRows([index.isMultiple(of: 2) ? second.id : first.id])
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            XCTAssertTrue(inspectors(host).first === inspector, "切换请求不能重建详情容器")
            XCTAssertFalse(viewport.isHidden, "选中的响应头页应保留，不能先重建正文预览")
            viewport.contentView.scroll(to: .zero); viewport.tile()
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -30, wheel2: 0, wheel3: 0))
            viewport.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
            // AppKit may apply the clip offset on its next display pass, after
            // scrollWheel returns. No additional wheel event may be needed.
            let deadline = ProcessInfo.processInfo.systemUptime + 0.05
            while viewport.contentView.bounds.minY == 0 && ProcessInfo.processInfo.systemUptime < deadline {
                try await Task.sleep(for: .milliseconds(1))
            }
            XCTAssertGreaterThan(viewport.contentView.bounds.minY, 0, "切换后的第一个原生滚轮事件必须立即移动内容")
        }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(viewport.isHidden, "过期的异步正文结果不能盖住当前响应头")
    }

    @MainActor func testJSONAccessibilityDoesNotMaterializeOffscreenViews() throws {
        let document = FoldableJSONDocument(formattedText: "[\n" + (0..<4000).map { "  \($0)," }.joined(separator: "\n") + "\n]")
        let host = NSHostingView(rootView: CaptureJSONTable(document: document, documentID: UUID(), collapsed: [], contentWidth: 800, toggle: { _ in }))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderFront(nil)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        func tables(_ view: NSView) -> [NSTableView] {
            (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables)
        }
        let table = try XCTUnwrap(tables(host).first)
        let rows = try XCTUnwrap(table.accessibilityAttributeValue(.rows) as? [NSObject])
        let cells = try XCTUnwrap(rows[3000].accessibilityAttributeValue(.children) as? [NSObject])
        for cell in cells {
            for name in cell.accessibilityAttributeNames() { _ = cell.accessibilityAttributeValue(name) }
        }
        XCTAssertNil(table.rowView(atRow: 3000, makeIfNecessary: false), "辅助功能查询不能实例化离屏 JSON 行的按钮、文字视图和布局")
    }

    @MainActor func testRequestTableInspectionDoesNotBlockFollowingInput() async throws {
        _ = NSApplication.shared
        let model = CaptureViewModel()
        model.flows = (0..<138).map { index in
            var flow = CaptureFlow()
            flow.url = "https://api.example.com/request/\(index)?populate=parent"
            flow.method = index.isMultiple(of: 2) ? "GET" : "POST"
            flow.status = 200; flow.duration = Double(index); flow.responseBytes = index * 1024
            return flow
        }
        model.selectRows([model.flows[0].id])
        let host = NSHostingView(rootView: CaptureWorkbenchView(model: model))
        host.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 830),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        func tables(_ view: NSView) -> [NSTableView] {
            (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables)
        }
        let table = try XCTUnwrap(tables(host).first)
        XCTAssertEqual(table.numberOfRows, 138)
        // AppKit's accessibility cell descriptions request views even for offscreen rows.
        // Reproduce that exact row-materialization path, not just scroll(to:).
        let start = ProcessInfo.processInfo.systemUptime
        let accessibleRows = try XCTUnwrap(table.accessibilityAttributeValue(.rows) as? [NSObject])
        XCTAssertEqual(accessibleRows.count, 138)
        for row in 0..<table.numberOfRows {
            let children = try XCTUnwrap(accessibleRows[row].accessibilityAttributeValue(.children) as? [NSObject])
            XCTAssertEqual(children.count, table.numberOfColumns)
            for column in 0..<table.numberOfColumns {
                let cell = children[column]
                for attribute in cell.accessibilityAttributeNames() {
                    _ = cell.accessibilityAttributeValue(attribute)
                }
                _ = cell.accessibilityAttributeValue(.description)
                _ = cell.accessibilityAttributeValue(.value)
            }
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print("Capture request accessibility materialization: \(elapsed) seconds")
        XCTAssertNil(table.rowView(atRow: 100, makeIfNecessary: false),
                     "离屏请求的辅助功能读取不能创建整行 SwiftUI 视图")
        XCTAssertLessThan(elapsed, 0.4, "读取请求列表的辅助功能内容不能长时间阻塞后续滚轮输入")
        let statusCell = try XCTUnwrap(table.preparedCell(atColumn: 1, row: 1) as? CaptureRequestTable.RequestCell)
        let firstIcon = try XCTUnwrap(statusCell.icon)
        let repeatedCell = try XCTUnwrap(table.preparedCell(atColumn: 1, row: 2) as? CaptureRequestTable.RequestCell)
        XCTAssertTrue(firstIcon === repeatedCell.icon, "辅助功能准备同状态单元格时必须复用图标，不能重新解析系统矢量图形")
        if let directory = ProcessInfo.processInfo.environment["ONEBOARD_CAPTURE_RENDER"] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            for dark in [false, true] {
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                try await Task.sleep(for: .milliseconds(200))
                host.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: directory).appendingPathComponent("requests-\(dark).png"))
            }
        }
    }

    @MainActor func testNativeRequestTablePreservesSelectionSortingAndContextActions() throws {
        _ = NSApplication.shared
        var first = CaptureFlow(); first.url = "https://a.example.com/a"; first.duration = 10
        var second = CaptureFlow(); second.url = "https://b.example.com/b"; second.duration = 20
        var order = [KeyPathComparator(\CaptureFlow.timestamp)]
        var selection: Set<String> = []
        var invoked: Set<String> = []
        func view(_ selected: Set<String>, _ flows: [CaptureFlow]) -> CaptureRequestTable {
            CaptureRequestTable(flows: flows, selectedIDs: selected, favoriteIDs: [],
                                sortOrder: Binding(get: { order }, set: { order = $0 }), select: { selection = $0 }) { ids in
                [.init(title: "操作", action: { invoked = ids })]
            }
        }
        let host = NSHostingView(rootView: view([first.id], [first, second]))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 240),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderFront(nil)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        func tables(_ view: NSView) -> [CaptureRequestTable.RequestTable] {
            (view as? CaptureRequestTable.RequestTable).map { [$0] } ?? view.subviews.flatMap(tables)
        }
        let table = try XCTUnwrap(tables(host).first)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 0))
        XCTAssertTrue(selection.isEmpty, "同步已选行不能再次触发选择回调")
        table.selectRowIndexes(IndexSet(integersIn: 0..<2), byExtendingSelection: false)
        XCTAssertEqual(selection, [first.id, second.id])
        table.sortDescriptors = [NSSortDescriptor(key: "duration", ascending: false)]
        XCTAssertEqual(order, [KeyPathComparator(\CaptureFlow.duration, order: .reverse)])
        host.rootView = view([first.id], [second, first]); host.layoutSubtreeIfNeeded()
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 1), "排序后按请求身份保留选择")
        let menu = try XCTUnwrap(table.actions?([second.id]))
        menu.performActionForItem(at: 0)
        XCTAssertEqual(invoked, [second.id])
        let accessibleRows = try XCTUnwrap(table.accessibilityAttributeValue(.rows) as? [NSObject])
        let children = try XCTUnwrap(accessibleRows[1].accessibilityAttributeValue(.children) as? [NSObject])
        let cell = children[2]
        XCTAssertEqual(cell.accessibilityAttributeValue(.value) as? String, "/a")
    }

    @MainActor func testLargeBodyHasIndependentScrollableNativeViewport() throws {
        let scroll = CapturePreviewTextView.makeScrollView()
        scroll.frame = NSRect(x: 0, y: 0, width: 640, height: 320)
        let view = try XCTUnwrap(scroll.documentView as? NSTextView)
        view.string = (0..<12000).map { "\($0): response payload with multilingual text 中文" }.joined(separator: "\n")
        view.layoutManager?.ensureLayout(for: view.textContainer!)
        scroll.tile()
        XCTAssertTrue(scroll.hasVerticalScroller)
        XCTAssertTrue(scroll.hasHorizontalScroller)
        XCTAssertFalse(view.isEditable)
        XCTAssertTrue(view.isSelectable)
        XCTAssertGreaterThan(view.frame.height, scroll.contentSize.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 1000))
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertGreaterThan(scroll.contentView.bounds.origin.y, 0)
        XCTAssertTrue(view.string.hasSuffix("11999: response payload with multilingual text 中文"))
    }

    @MainActor func testInspectorLargeJSONUsesSingleViewport() async throws {
        _ = NSApplication.shared
        var flow = CaptureFlow()
        flow.url = "https://api.example.com/language/translate/list"
        flow.status = 200
        flow.responseHeaders = [.init(name: "Content-Type", value: "application/json")]
        let item = #"{"language":"한국어","title":"商品介绍 · Product details","description":"支持多语言内容阅读，保留完整请求与响应。","items":[1,2,3]}"#
        flow.responseBody = Data(("{\"data\":[" + Array(repeating: item, count: 1200).joined(separator: ",") + "]}").utf8)
        let model = CaptureViewModel()
        model.flows = [flow]; model.focusID = flow.id; model.detailTab = "响应"
        let hosting = NSHostingView(rootView: CaptureWorkbenchView(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 830),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.setContentSize(NSSize(width: 1320, height: 830))
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .seconds(1))
        hosting.layoutSubtreeIfNeeded()
        func scrollViews(_ view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
        }
        let scrolls = scrollViews(hosting)
        XCTAssertFalse(scrolls.isEmpty)
        // The JSON reader must retain visible content below its fixed controls.
        let bodyScroll = try XCTUnwrap(scrolls.last)
        XCTAssertGreaterThan(bodyScroll.bounds.height, 100)
        for scroll in scrolls {
            let nested = scroll.subviews.flatMap(scrollViews)
            XCTAssertTrue(nested.isEmpty, "详情和正文不能嵌套滚动容器")
        }
        if let directory = ProcessInfo.processInfo.environment["ONEBOARD_CAPTURE_RENDER"] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            for dark in [false, true] {
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                try await Task.sleep(for: .milliseconds(200))
                hosting.layoutSubtreeIfNeeded()
                hosting.displayIfNeeded()
                let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
                hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: directory).appendingPathComponent("inspector-\(dark).png"))
            }
        }
    }

    func testRedactionNestedJSONURLAndHeaders() throws {
        var f = CaptureFlow(); f.url = "https://user:password@example.com/api?access_token=secret&page=2"
        f.requestHeaders = [.init(name: "Authorization", value: "Bearer private"), .init(name: "Content-Type", value: "application/json")]
        f.requestBody = Data(#"{"items":[{"api_key":"hidden","name":"keep"}],"password":"secret"}"#.utf8)
        f.responseHeaders = [.init(name: "Set-Cookie", value: "session=private")]
        let result = CaptureRedaction.material([f], includeBody: true)
        for secret in ["Bearer private", "session=private", "hidden", "user:password", "=secret", "\"secret\""] { XCTAssertFalse(result.contains(secret), secret) }
        XCTAssertTrue(result.contains("keep")); XCTAssertTrue(result.contains("page=2"))
    }
    func testNonStructuredBodiesNotSilentlySent() {
        let data = Data("password: real-secret".utf8)
        XCTAssertFalse(CaptureRedaction.body(data, headers: []).contains("real-secret"))
    }
    func testFormRedaction() {
        let result = CaptureRedaction.body(Data("token=hidden&keyword=keyboard".utf8), headers: [.init(name: "Content-Type", value: "application/x-www-form-urlencoded")])
        XCTAssertFalse(result.contains("hidden")); XCTAssertTrue(result.contains("keyboard"))
    }
    func testFavoriteSurvivesSourceDeletion() async throws {
        let queue = try DatabaseQueue(); try await queue.write { try CaptureRepository.migrate($0) }
        let repo = CaptureRepository(queueProvider: { queue })
        let session = CaptureSession(name: "Test"); try await repo.saveSession(session)
        var f = CaptureFlow(); f.sessionID = session.id; f.url = "https://example.com/"; f.responseBody = Data("original".utf8)
        try await repo.save([f]); try await repo.favorite(f, enabled: true); try await repo.deleteSession(session.id)
        let favorites = try await repo.favorites(); let flows = try await repo.flows(session: session.id)
        XCTAssertEqual(favorites.first?.responseBody, f.responseBody); XCTAssertTrue(flows.isEmpty)
    }
    @MainActor func testSelectionFocusAndSnapshotAreIndependent() throws {
        let model = CaptureViewModel()
        var a = CaptureFlow(); a.url = "https://example.com/a"
        var b = CaptureFlow(); b.url = "https://example.com/b"
        model.flows = [a, b]
        XCTAssertTrue(model.selected.isEmpty)
        model.selectRows([a.id])
        XCTAssertEqual(model.focusID, a.id)
        model.prepareSend(); model.flows.append(CaptureFlow())
        XCTAssertEqual(model.sendSnapshot.map(\.id), [a.id])
        XCTAssertEqual(model.selected.map(\.id), [a.id])
        model.query = "/b"
        XCTAssertTrue(model.selected.isEmpty)
        XCTAssertNil(model.focusID)
        XCTAssertEqual(model.hiddenSelected, 0)
        model.selectVisible(); XCTAssertEqual(model.selected.map(\.id), [b.id])
        XCTAssertEqual(model.focusID, b.id)
        model.changeScope("我的收藏")
        XCTAssertFalse(model.hasFilters); XCTAssertTrue(model.selected.isEmpty)
    }
    @MainActor func testFailureAndSlowFiltersAndReset() {
        let model = CaptureViewModel()
        var pending = CaptureFlow(); pending.completed = false
        var failed = CaptureFlow(); failed.completed = true; failed.status = 0
        var slow = CaptureFlow(); slow.status = 200; slow.duration = 1200
        model.flows = [pending, failed, slow]
        model.filter = "异常"; XCTAssertEqual(model.visible.map(\.id), [failed.id])
        model.filter = "慢请求"; XCTAssertEqual(model.visible.map(\.id), [slow.id])
        model.resetFilters(); XCTAssertEqual(model.visible.count, 3)
        XCTAssertFalse(model.hasFilters)
    }
    func testComparisonNormalizesJSONButPreservesDuplicateHeadersAndBinary() {
        var a = CaptureFlow(), b = CaptureFlow()
        a.responseBody = Data(#"{"a":1,"b":2}"#.utf8)
        b.responseBody = Data("{ \"b\":2, \"a\":1 }".utf8)
        XCTAssertEqual(CaptureComparison.body(a.responseBody), CaptureComparison.body(b.responseBody))
        a.responseHeaders = [.init(name: "X-Test", value: "one"), .init(name: "X-Test", value: "two")]
        b.responseHeaders = [.init(name: "x-test", value: "two"), .init(name: "x-test", value: "one")]
        let fields = CaptureComparison.fields(a, b)
        let header = fields.first { $0.name == "响应头" }!
        XCTAssertNotEqual(header.left, header.right)
        XCTAssertNotEqual(CaptureComparison.body(Data([0xff, 1])), CaptureComparison.body(Data([0xff, 2])))
    }
    func testConfigurationAllowsAllDomainsAndRejectsInvalidOptions() throws {
        var c = CaptureConfiguration()
        XCTAssertTrue(try c.arguments(directory: URL(fileURLWithPath: "/tmp"), addon: URL(fileURLWithPath: "/tmp/a")).contains("allow_hosts="))
        c.domains = "https://example.com/path"
        XCTAssertThrowsError(try c.arguments(directory: URL(fileURLWithPath: "/tmp"), addon: URL(fileURLWithPath: "/tmp/a")))
        c.domains = "api.example.com"; c.port = 80
        XCTAssertThrowsError(try c.arguments(directory: URL(fileURLWithPath: "/tmp"), addon: URL(fileURLWithPath: "/tmp/a")))
        c.port = 8899; c.mode = "local"; c.target = "!curl"
        XCTAssertThrowsError(try c.arguments(directory: URL(fileURLWithPath: "/tmp"), addon: URL(fileURLWithPath: "/tmp/a")))
        c.target = "curl"
        let args = try c.arguments(directory: URL(fileURLWithPath: "/tmp"), addon: URL(fileURLWithPath: "/tmp/a"))
        XCTAssertTrue(args.contains("local:curl"))
        let option = try XCTUnwrap(args.first { $0.hasPrefix("allow_hosts=") })
        let regex = try NSRegularExpression(pattern: String(option.dropFirst("allow_hosts=".count)))
        func matches(_ host: String) -> Bool { regex.firstMatch(in: host, range: NSRange(host.startIndex..., in: host)) != nil }
        XCTAssertTrue(matches("API.EXAMPLE.COM:443")); XCTAssertFalse(matches("api.example.com.attacker.test:443"))
    }
    @MainActor func testStartWithUntrustedCertificateShowsOnlyAuthorizationAndCancelDoesNotResume() async throws {
        let queue = try DatabaseQueue(); try await queue.write { try CaptureRepository.migrate($0) }
        let model = CaptureViewModel(repository: CaptureRepository(queueProvider: { queue }), certificateReader: { _ in
            .init(exists: true, trusted: false, fingerprint: "TEST-FINGERPRINT")
        })
        model.configuration = CaptureConfiguration()
        model.start()
        for _ in 0..<50 where !model.showCertificate { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(model.showCertificate); XCTAssertFalse(model.showSetup)
        XCTAssertEqual(model.state, .certificate); XCTAssertFalse(model.runtime.isRunning)
        let sessions = try await queue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM capture_sessions") }
        XCTAssertEqual(sessions, 0)
        model.stop(); await model.resumeAfterCertificate()
        XCTAssertFalse(model.showCertificate); XCTAssertEqual(model.state, .idle); XCTAssertFalse(model.runtime.isRunning)
    }
    func testCertificateInstallationOnlyTargetsPublicCertificateAndSSLUserTrust() {
        let directory = URL(fileURLWithPath: "/tmp/capture certs")
        let args = CaptureCertificate.installationArguments(directory: directory)
        XCTAssertEqual(args.last, "/tmp/capture certs/mitmproxy-ca-cert.cer")
        XCTAssertFalse(args.contains("-d")); XCTAssertTrue(args.contains("ssl"))
        XCTAssertFalse(args.contains { $0.hasSuffix("mitmproxy-ca.pem") })
    }
    func testDecoderFragmentationAndOversize() {
        let decoder = CaptureEventDecoder()
        XCTAssertTrue(decoder.append(Data("{\"a\":".utf8)).isEmpty)
        XCTAssertEqual(decoder.append(Data("1}\n{\"b\":2}\n".utf8)).count, 2)
        XCTAssertTrue(decoder.append(Data(repeating: 65, count: 3 * 1024 * 1024)).isEmpty)
        XCTAssertEqual(decoder.append(Data("{}\n".utf8)).count, 1)
    }
    func testHARPreservesBinaryAndDuplicateHeaders() throws {
        var flow = CaptureFlow(); flow.url = "https://example.com/api"; flow.method = "POST"
        flow.requestBody = Data([0, 255, 10]); flow.responseBody = Data([0, 128, 255])
        flow.requestHeaders = [.init(name: "X-Test", value: "1"), .init(name: "X-Test", value: "2")]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".har")
        defer { try? FileManager.default.removeItem(at: url) }
        try CaptureTransfer.har([flow]).write(to: url)
        let loaded = try XCTUnwrap(CaptureTransfer.read(url).first)
        XCTAssertEqual(loaded.requestBody, flow.requestBody); XCTAssertEqual(loaded.responseBody, flow.responseBody)
        XCTAssertEqual(loaded.requestHeaders, flow.requestHeaders); XCTAssertNotEqual(loaded.id, flow.id)
    }
    func testImportRejectsOutOfRangeTimingBeforeRendering() throws {
        var flow = CaptureFlow(); flow.url = "https://example.com/"; flow.duration = 1e100
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try JSONEncoder().encode([flow]).write(to: url)
        XCTAssertThrowsError(try CaptureTransfer.read(url))
        try CaptureSessionPackage(flows: [flow], rules: [], streams: [:]).encoded().write(to: url)
        XCTAssertThrowsError(try CaptureSessionPackage.read(url))
    }
    func testShellQuotingAndCurlMasksSecrets() {
        var flow = CaptureFlow(); flow.url = "https://example.com/?token=secret&q=it's"
        flow.requestHeaders = [.init(name: "Cookie", value: "s=private")]
        let curl = CaptureTransfer.curl(flow)
        XCTAssertFalse(curl.contains("secret")); XCTAssertFalse(curl.contains("s=private"))
        XCTAssertEqual(CaptureTransfer.quote("a'b"), "'a'\\''b'")
    }
    func testCurlImportParsesOnlyAndRejectsFileOrShellCommands() throws {
        let flow = try CaptureCurlParser.parse("curl 'https://example.com/api' -X POST -H 'Content-Type: application/json' --data-raw '{\"name\":\"hello\"}'")
        XCTAssertEqual(flow.method, "POST"); XCTAssertEqual(flow.requestText, #"{"name":"hello"}"#)
        XCTAssertThrowsError(try CaptureCurlParser.parse("curl https://example.com/ | sh"))
        XCTAssertThrowsError(try CaptureCurlParser.parse("curl https://example.com/ --data @/etc/passwd"))
        XCTAssertThrowsError(try CaptureCurlParser.parse("curl https://example.com/ --config settings"))
    }
    func testProjectCommandRejectsOversizedOutputInsteadOfTruncatingReview() throws {
        XCTAssertThrowsError(try CaptureCodingAgent.command("/usr/bin/head", ["-c", "2200000", "/dev/zero"], at: FileManager.default.temporaryDirectory))
    }
    func testModelDraftRequiresUniqueNonExecutingCurl() throws {
        let result = "示例\n```bash\ncurl 'https://example.com/data?page=1'\n```"
        XCTAssertEqual(try CaptureCurlParser.fromModelResult(result).url, "https://example.com/data?page=1")
        XCTAssertThrowsError(try CaptureCurlParser.fromModelResult(result + result))
        XCTAssertThrowsError(try CaptureCurlParser.fromModelResult("```bash\ncurl https://example.com | sh\n```"))
    }
    func testVariableExtractionEscapesJSONAndURL() throws {
        XCTAssertEqual(try CaptureReplayVariables.extract("data.items.0.id", from: Data(#"{"data":{"items":[{"id":42}]}}"#.utf8)), "42")
        var flow = CaptureFlow(); flow.url = "https://example.com/api?q=${value}"; flow.requestBody = Data(#"{"name":"${value}"}"#.utf8)
        let result = try CaptureReplayVariables.apply(["value": "a\"&b"], to: flow)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: result.requestBody) as? [String: String])
        XCTAssertEqual(json["name"], "a\"&b"); XCTAssertTrue(result.url.contains("%26"))
        XCTAssertThrowsError(try CaptureReplayVariables.apply([:], to: flow))
        XCTAssertThrowsError(try CaptureReplayVariables.extract("missing", from: Data("{}".utf8)))
    }
    func testPackageIntegrityAndIDMapping() throws {
        var first = CaptureFlow(); first.url = "https://example.com/"
        var second = first; second.id = UUID().uuidString; second.replayOf = first.id
        let package = CaptureSessionPackage(flows: [first, second], rules: [CaptureRule()], streams: [first.id: ["hello"]])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try package.encoded().write(to: file)
        let loaded = try XCTUnwrap(CaptureSessionPackage.read(file))
        XCTAssertEqual(loaded.flows[1].replayOf, loaded.flows[0].id)
        XCTAssertEqual(loaded.streams[loaded.flows[0].id], ["hello"]); XCTAssertFalse(loaded.rules[0].enabled)
        var envelope = try JSONDecoder().decode(CaptureSessionPackage.Envelope.self, from: Data(contentsOf: file)); envelope.sha256 = "invalid"
        try JSONEncoder().encode(envelope).write(to: file)
        XCTAssertThrowsError(try CaptureSessionPackage.read(file))
    }
    func testStreamPersistenceAndDeletion() async throws {
        let queue = try DatabaseQueue(); try await queue.write { try CaptureRepository.migrate($0) }
        let repo = CaptureRepository(queueProvider: { queue })
        try await repo.saveStreams(["flow": ["one", "two"]], session: "session")
        let messages = try await repo.streams(session: "session"); XCTAssertEqual(messages["flow"], ["one", "two"])
        try await repo.deleteSession("session")
        let remaining = try await repo.streams(session: "session"); XCTAssertTrue(remaining.isEmpty)
    }
    @MainActor func testCaptureBurstPublishesOnceAndKeepsLatestResponse() async throws {
        let queue = try DatabaseQueue()
        try await queue.write { try CaptureRepository.migrate($0) }
        let repository = CaptureRepository(queueProvider: { queue })
        let model = CaptureViewModel(repository: repository)
        try await repository.saveSession(model.session)
        let requests = (0..<1000).map { index -> CaptureFlow in
            var flow = CaptureFlow(); flow.id = "fixture-\(index)"
            flow.url = "https://fixture.test/\(index)"; flow.completed = false
            return flow
        }
        var publications = 0
        let subscription = model.$flows.dropFirst().sink { _ in publications += 1 }
        model.receiveCapturedFlows(requests)
        XCTAssertEqual(publications, 1)
        XCTAssertEqual(model.flows.count, 1000)
        model.selectRows([requests[500].id])
        var response = requests[500]; response.completed = true; response.status = 200
        response.responseBody = Data("response".utf8)
        model.receiveCapturedFlows([response])
        XCTAssertEqual(publications, 2)
        XCTAssertEqual(model.focused?.responseBody, response.responseBody)
        XCTAssertEqual(model.selectedIDs, [response.id])
        model.receiveCapturedFlows([CaptureFlow()])
        XCTAssertEqual(model.flows.count, 1000)
        XCTAssertEqual(model.state, .paused)
        await model.shutdown()
        let saved = try await repository.flows(session: model.session.id)
        XCTAssertEqual(saved.count, 1000)
        XCTAssertEqual(saved.first { $0.id == response.id }?.responseBody, response.responseBody)
        withExtendedLifetime(subscription) {}
    }

    @MainActor func testRequestSortCacheInvalidatesForDataFiltersAndScope() {
        let model = CaptureViewModel()
        var a = CaptureFlow(); a.url = "https://a.test/z"; a.status = 200
        var b = CaptureFlow(); b.url = "https://b.test/a"; b.status = 500
        model.flows = [a, b]
        let order = [KeyPathComparator(\CaptureFlow.path)]
        XCTAssertEqual(model.sortedVisible(using: order).map(\.id), [b.id, a.id])
        model.detailTab = "请求"
        XCTAssertEqual(model.sortedVisible(using: order).map(\.id), [b.id, a.id])
        model.query = "a.test"
        XCTAssertEqual(model.sortedVisible(using: order).map(\.id), [a.id])
        model.query = ""; model.filter = "异常"
        XCTAssertEqual(model.sortedVisible(using: order).map(\.id), [b.id])
        model.flows[1].status = 200
        XCTAssertTrue(model.sortedVisible(using: order).isEmpty)
        model.filter = "全部"; model.favorites = [a]; model.scope = "我的收藏"
        XCTAssertEqual(model.sortedVisible(using: order).map(\.id), [a.id])
        model.favorites = [b]
        XCTAssertEqual(model.sortedVisible(using: order).map(\.id), [b.id])
    }

    @MainActor func testLargeJSONReusesRowsAndPreservesFoldingAndReplacement() throws {
        _ = NSApplication.shared
        let text = "{\n" + (0..<12000).map { "  \"key\($0)\": \"value\($0)\"," }.joined(separator: "\n") + "\n}"
        let document = FoldableJSONDocument(formattedText: text)
        let identity = UUID()
        let hosting = NSHostingView(rootView: CaptureJSONTable(document: document, documentID: identity, collapsed: [], contentWidth: 800, toggle: { _ in }))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 320), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = hosting; window.orderFront(nil)
        defer { window.close() }
        hosting.layoutSubtreeIfNeeded()
        func tables(_ view: NSView) -> [NSTableView] {
            (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables)
        }
        let table = try XCTUnwrap(tables(hosting).first)
        XCTAssertEqual(table.numberOfRows, 12002)
        XCTAssertLessThan(table.rows(in: table.visibleRect).length, 100)
        table.scrollRowToVisible(12000)
        XCTAssertGreaterThan(table.enclosingScrollView!.contentView.bounds.origin.y, 1000)
        let last = try XCTUnwrap(table.preparedCell(atColumn: 2, row: 12000) as? NSTextFieldCell)
        XCTAssertTrue(last.stringValue.contains("value11999"))
        hosting.rootView = CaptureJSONTable(document: document, documentID: identity, collapsed: [0], contentWidth: 800, toggle: { _ in })
        hosting.layoutSubtreeIfNeeded()
        XCTAssertEqual(table.numberOfRows, 1)
        let replacement = FoldableJSONDocument(formattedText: text.replacingOccurrences(of: "value", with: "other"))
        hosting.rootView = CaptureJSONTable(document: replacement, documentID: UUID(), collapsed: [], contentWidth: 800, toggle: { _ in })
        hosting.layoutSubtreeIfNeeded()
        let changed = try XCTUnwrap(table.preparedCell(atColumn: 2, row: 1) as? NSTextFieldCell)
        XCTAssertTrue(changed.stringValue.contains("other0"))
    }

    func testLargeEventDeliveryBenchmark() throws {
        var flow = CaptureFlow(); flow.responseBody = Data(repeating: 65, count: 256 * 1024)
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(flow))
        let line = try JSONSerialization.data(withJSONObject: ["event": "flow", "flow": object])
        let start = Date()
        for _ in 0..<32 {
            let event = try XCTUnwrap(JSONSerialization.jsonObject(with: line) as? [String: Any])
            let payload = try JSONSerialization.data(withJSONObject: event["flow"]!)
            _ = try JSONDecoder().decode(CaptureFlow.self, from: payload)
        }
        let legacy = Date().timeIntervalSince(start)
        let inbox = CaptureEventInbox()
        var deliveryTime = 0.0
        for _ in 0..<32 {
            inbox.append(line + Data([10]))
            let deliveryStart = Date()
            let decoded = inbox.drain().0
            deliveryTime += Date().timeIntervalSince(deliveryStart)
            XCTAssertEqual((decoded.first?["flow"] as? CaptureFlow)?.responseBody, flow.responseBody)
        }
        print("CAPTURE_PERF 32 x 256KiB: legacy UI decode=\(legacy)s; decoded inbox UI drain=\(deliveryTime)s (excludes background decode)")
    }

    func testInboxDecodesBodyBeforeMainActorDelivery() throws {
        var flow = CaptureFlow()
        flow.responseBody = Data(repeating: 65, count: 256 * 1024)
        let encoded = try JSONEncoder().encode(flow)
        var event = Data("{\"event\":\"flow\",\"flow\":".utf8)
        event.append(encoded); event.append(contentsOf: [125, 10])
        let inbox = CaptureEventInbox()
        inbox.append(event)
        let delivered: Any = try XCTUnwrap(inbox.drain().0.first)
        let value = try XCTUnwrap(delivered as? [String: Any], "UI delivery must already be decoded")
        XCTAssertEqual((value["flow"] as? CaptureFlow)?.responseBody, flow.responseBody)
    }

    func testInboxBoundsUIBacklog() {
        let inbox = CaptureEventInbox()
        for _ in 0..<200 { inbox.append(Data("{}\n".utf8)) }
        let (messages, dropped) = inbox.drain()
        XCTAssertEqual(messages.count, 128); XCTAssertEqual(dropped, 72); XCTAssertTrue(inbox.drain().0.isEmpty)
    }
    func testResponseTruncationDoesNotPreventCompleteRequestReplay() {
        var flow = CaptureFlow(); flow.url = "https://example.com/large"; flow.truncated = true; flow.requestTruncated = false
        XCTAssertTrue(flow.canReplay)
        flow.requestTruncated = true; XCTAssertFalse(flow.canReplay)
    }
    @MainActor func testRenderWhenRequested() throws {
        guard let directory = ProcessInfo.processInfo.environment["ONEBOARD_CAPTURE_RENDER"] else { throw XCTSkip("按需渲染抓包工作台") }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let previousAppearance = NSApplication.shared.appearance
        defer { NSApplication.shared.appearance = previousAppearance }
        for dark in [false, true] {
            NSApplication.shared.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let model = CaptureViewModel()
            var f = CaptureFlow(); f.url = "https://api.example.com/products?page=1"; f.status = 200; f.duration = 123
            f.responseHeaders = [.init(name: "Content-Type", value: "application/json")]; f.responseBody = Data(#"{"items":[{"name":"Keyboard","price":399}]}"#.utf8)
            model.flows = [f]; model.focusID = f.id; model.goal = "获取商品名称和价格，保存为 CSV"
            let view = NSHostingView(rootView: CaptureWorkbenchView(model: model).environment(\.colorScheme, dark ? .dark : .light))
            view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            view.frame = NSRect(x: 0, y: 0, width: 1320, height: 830); view.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds)); view.cacheDisplay(in: view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent("capture-\(dark).png"))
        }
    }
}

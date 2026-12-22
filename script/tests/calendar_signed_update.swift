import AppKit
import Foundation
import ObjectiveC

// This executable loads the shipped bundle, without linking Calendar source or the SDK.
private final class AnnualFixture: URLProtocol {
    static let lock = NSLock()
    static var pending: [AnnualFixture] = []
    static var year = 0
    static var requests: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.absoluteString.hasPrefix("https://raw.githubusercontent.com/WLJDSG/OneBoard/main/calendar-holidays/cn/v1/"))
        Self.lock.withLock {
            Self.requests.append(url.lastPathComponent)
            Self.pending.append(self)
        }
    }

    static func respond(_ phase: String) throws {
        let waiting = lock.withLock { defer { pending.removeAll() }; return pending }
        for item in waiting {
            let url = item.request.url!
            let current = url.lastPathComponent == "\(year).json"
            if current && phase != "update" {
                precondition(item.request.value(forHTTPHeaderField: "If-None-Match") == "\"round-trip\"")
            }
            let code = current ? (phase == "unchanged" ? 304 : 200) : 404
            let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil,
                                           headerFields: ["ETag": "\"round-trip\""])!
            item.client?.urlProtocol(item, didReceive: response, cacheStoragePolicy: .notAllowed)
            if code == 200 {
                let month = Calendar.current.component(.month, from: Date())
                var days = [String: [String: String]]()
                for day in 1...28 {
                    days[String(format: "%04d-%02d-%02d", year, month, day)] =
                        ["name": "测试", "type": day.isMultiple(of: 2) ? "dayOff" : "makeupWorkday"]
                }
                if phase == "corrected" {
                    days = [String(format: "%04d-%02d-01", year, month): ["name": "测试", "type": "dayOff"]]
                }
                let json: [String: Any] = ["year": year, "calendar": "CN", "schemaVersion": 1,
                    "revision": phase == "corrected" ? 100000 : 99999, "days": days, "sources": ["https://www.gov.cn/test"]]
                item.client?.urlProtocol(item, didLoad: try JSONSerialization.data(withJSONObject: json))
            }
            item.client?.urlProtocolDidFinishLoading(item)
        }
    }
}

// Hooks are confined to the short-lived fixture host. Never display a window or contact the origin.
extension URLSessionConfiguration {
    @objc dynamic class func fixtureSession() -> URLSessionConfiguration {
        let config = fixtureSession()
        config.protocolClasses = [AnnualFixture.self]
        return config
    }
}

extension NSWindow {
    @MainActor static var captured: NSWindow?
    @objc dynamic func retainOffscreen(_ sender: Any?) {
        NSWindow.captured = self
    }
}

@main
struct SignedCalendarUpdate {
    @MainActor static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let bundle = Bundle(url: root.appendingPathComponent("Calendar.bundle"))!
        let phase = CommandLine.arguments[2]
        let cache = URL.applicationSupportDirectory.appendingPathComponent("OneBoard/Calendar/Holidays/cn/v1")
        precondition(cache.path.hasPrefix(root.path + "/"))
        NSApplication.shared.setActivationPolicy(.prohibited)
        AnnualFixture.year = Calendar.current.component(.year, from: Date())
        method_exchangeImplementations(class_getClassMethod(URLSessionConfiguration.self, #selector(getter: URLSessionConfiguration.ephemeral))!,
                                       class_getClassMethod(URLSessionConfiguration.self, #selector(URLSessionConfiguration.fixtureSession))!)
        let method = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.retainOffscreen(_:)))!
        method_setImplementation(class_getInstanceMethod(NSWindow.self, #selector(NSWindow.makeKeyAndOrderFront(_:)))!,
                                 method_getImplementation(method))
        try bundle.loadAndReturnError()
        let entry = (bundle.principalClass as! NSObject.Type).init()
        let action = NSSelectorFromString("performAction:payloadJSON:")
        _ = entry.perform(action, with: "show", with: nil)
        guard let panel = NSWindow.captured, !panel.isVisible, let view = panel.contentView else { exit(4) }
        func render() -> (Int,Int) {
            view.layoutSubtreeIfNeeded()
            let area = NSRect(x: 0, y: 105, width: 580, height: 400)
            let image = view.bitmapImageRepForCachingDisplay(in: area)!
            view.cacheDisplay(in: area, to: image)
            var green = 0, orange = 0
            for y in stride(from: 0, to: image.pixelsHigh, by: 2) {
                for x in stride(from: 0, to: image.pixelsWide, by: 2) {
                    guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    let (r,g,b) = (color.redComponent,color.greenComponent,color.blueComponent)
                    if g > r + 0.3 && g > b + 0.2 { green += 1 }
                    if r > g + 0.25 && g > b + 0.25 { orange += 1 }
                }
            }
            return (green,orange)
        }
        _ = render()
        try await Task.sleep(for: .milliseconds(900))
        let before = render()
        let calls = AnnualFixture.lock.withLock { AnnualFixture.requests.sorted() }
        print("offscreen", panel.frame.size, "before", before, "requests", calls)
        let sample = root.appendingPathComponent("updated-colors.plist")
        if phase != "update" {
            let colors = try await Task.detached {
                try PropertyListDecoder().decode([Int].self, from: Data(contentsOf: sample))
            }.value
            guard colors == [before.0, before.1] else { exit(11) }
        }
        if phase == "offline" {
            guard calls.isEmpty, before.0 > 50, before.1 > 50 else { exit(5) }
            print("PASS cached badges after relaunch")
        } else {
            guard calls.contains("\(AnnualFixture.year).json"), calls.contains("\(AnnualFixture.year + 1).json"),
                  Set(calls).count == calls.count else { exit(6) }
            try AnnualFixture.respond(phase)
            try await Task.sleep(for: .milliseconds(950))
            let after = render()
            print("after", after)
            guard panel === NSWindow.captured, !panel.isVisible else { exit(7) }
            switch phase {
            case "unchanged":
                guard before == after else { exit(8) }
            case "corrected":
                guard before.0 > after.0 + 50, before.1 > after.1 + 50 else { exit(9) }
            default:
                guard after.0 > before.0 + 50, after.1 > before.1 + 50 else { exit(10) }
                try await Task.detached {
                    try PropertyListEncoder().encode([after.0, after.1]).write(to: sample)
                }.value
            }
            print("PASS same signed Calendar panel", phase)
        }
        _ = entry.perform(action, with: "close", with: nil)
    }
}

import SwiftUI
import Foundation

private final class Fixture: URLProtocol {
    static let lock = NSLock()
    private static var body = Data()
    private static var code = 0
    private static var requests: [URLRequest] = []

    static func serve(_ status: Int, _ data: Data = Data()) {
        lock.withLock { code = status; body = data }
    }
    static func calls(_ year: Int) -> [URLRequest] {
        lock.withLock { requests.filter { $0.url?.lastPathComponent == "\(year).json" } }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.scheme == "https" && url.host == "raw.githubusercontent.com")
        let (status, data) = Self.lock.withLock {
            Self.requests.append(request)
            return (Self.code, Self.body)
        }
        if status == 0 {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["ETag": "\"fixture\""])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main
struct CalendarHolidayTests {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let builtIn = URL(fileURLWithPath: CommandLine.arguments[1])
        let root = URL(fileURLWithPath: CommandLine.arguments[2])
        let original = try await Task.detached {
            try Data(contentsOf: builtIn.appendingPathComponent("2027.json"))
        }.value
        let base = HolidayYear.decode(original, year: 2027)!
        precondition(base.days.count == 34 && base.days.values.filter(\.work).count == 5)
        precondition(HolidayYear.decode(original, year: 2026) == nil)
        let json = String(decoding: original, as: UTF8.self)
        for (from, to) in [("2027-01-01","2027-01-02"),("2027-01-01","2027-02-29"),("2027-01-01","2026-12-31"),
                           ("dayOff","unknown"),("https://","http://"),("\"CN\"","\"ZZ\""),("schemaVersion\": 1","schemaVersion\": 2")] {
            let damaged = json.replacingOccurrences(of: from, with: to)
            precondition(damaged != json && HolidayYear.decode(Data(damaged.utf8), year: 2027) == nil)
        }
        var cal = Calendar(identifier: .gregorian)
        func info(_ day: Int, year: Int = 2027) -> ChineseCalendarInfo {
            let date = cal.date(from: DateComponents(year: year, month: 1, day: day, hour: 12))!
            return .cached(for: date, calendar: cal)
        }
        for zone in ["Pacific/Kiritimati", "America/Los_Angeles", "Asia/Shanghai"] {
            cal.timeZone = TimeZone(identifier: zone)!
            precondition(info(1).display(using: [2027:base]).work == false)
            precondition(info(31).display(using: [2027:base]).work == true)
            precondition(info(4).display(using: [2027:base]).work == nil)
            precondition(info(4, year: 2026).display(using: [:]).work == true)
            precondition(info(4, year: 2026).display(using: [2026: .init(revision: 1, days: [:])]).work == nil)
        }

        func repository(_ directory: String, bundle: URL? = nil) -> HolidayRepository {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [Fixture.self]
            return HolidayRepository(directory: root.appendingPathComponent(directory), bundled: bundle ?? builtIn,
                                     configuration: config)
        }
        let now = Date()
        let store = HolidayStore(repository: repository("panel"))
        let month = cal.date(from: DateComponents(year: 2027, month: 1, day: 15))!
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 590), styleMask: .borderless,
                              backing: .buffered, defer: false)
        let view = NSHostingView(rootView: CalendarPanelView(month: month, holidays: store).frame(width: 960, height: 590))
        window.contentView = view
        func render() -> Data {
            view.layoutSubtreeIfNeeded()
            let area = NSRect(x: 0, y: 120, width: 585, height: 345)
            let bitmap = view.bitmapImageRepForCachingDisplay(in: area)!
            view.cacheDisplay(in: area, to: bitmap)
            return bitmap.representation(using: .png, properties: [:])!
        }
        func settle(_ revision: UInt32) async throws {
            for _ in 0..<100 {
                if store.years[2027]?.revision == revision { break }
                try await Task.sleep(for: .milliseconds(30))
            }
            try await Task.sleep(for: .milliseconds(400))
            precondition(store.years[2027]?.revision == revision)
        }
        _ = render()
        for _ in 0..<10 { store.refresh(month: month, calendar: cal, now: now) }
        try await settle(base.revision)
        let before = render()
        precondition(Fixture.calls(2027).count == 1)
        precondition(info(31).display(using: store.years).work == true)
        var revised = try JSONSerialization.jsonObject(with: original) as! [String: Any]
        var days = revised["days"] as! [String: Any]
        days["2027-01-31"] = nil
        days["2027-01-04"] = ["name":"元旦","type":"makeupWorkday"]
        days["2027-01-12"] = ["name":"春节","type":"dayOff"]
        revised["days"] = days
        revised["revision"] = base.revision + 1
        let update = try JSONSerialization.data(withJSONObject: revised)
        Fixture.serve(200, update)
        store.refresh(month: month, calendar: cal, now: now.addingTimeInterval(3600))
        try await Task.sleep(for: .milliseconds(200))
        precondition(Fixture.calls(2027).count == 1)
        store.refresh(month: month, calendar: cal, now: now.addingTimeInterval(86500))
        try await settle(base.revision + 1)
        precondition(info(31).display(using: store.years).work == nil)
        precondition(info(4).display(using: store.years).work == true)
        precondition(info(12).display(using: store.years).work == false)
        let after = render()
        precondition(before != after && before.count > 2000 && after.count > 2000)
        print("PASS same open panel, changed only annual HTTP fixture, January 4 work / 12 rest / 31 removed", before.count, after.count)
        store.stop()

        var clock = now.addingTimeInterval(86500)
        for (code, data) in [(304,Data()), (404,Data()), (200, Data("bad".utf8)), (200,original),
                             (200,Data(repeating: 32, count: 65537)), (0,Data())] {
            clock.addTimeInterval(86500)
            Fixture.serve(code,data)
            var values: [UInt32] = []
            await repository("panel").refresh(2027, now: clock) { values.append($0.revision) }
            precondition(values == [base.revision+1])
            precondition(Fixture.calls(2027).last?.value(forHTTPHeaderField: "If-None-Match") == "\"fixture\"")
        }
        let newer = root.appendingPathComponent("bundled")
        var high = revised
        high["revision"] = base.revision + 2
        let newerData = try JSONSerialization.data(withJSONObject: high)
        try await Task.detached {
            try FileManager.default.createDirectory(at: newer, withIntermediateDirectories: true)
            try newerData.write(to: newer.appendingPathComponent("2027.json"))
        }.value
        var latest: UInt32 = 0
        await repository("panel", bundle: newer).refresh(2027, now: clock) { latest = $0.revision }
        precondition(latest == base.revision+2)
        print("PASS validation, time zones, offline, deduplication, TTL, 304/404, ETag, corruption, size, revision precedence")
    }
}

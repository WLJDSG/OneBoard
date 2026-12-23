#!/usr/bin/env python3
"""Isolated automated test suite for Calendar WeatherAutomationService (13 scenarios)."""
import json
import platform
import subprocess as sp
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CALENDAR = ROOT / "Plugins/com.oneboard.plugin.calendar"
SDK = ROOT / "Plugins/_SDK/OneBoardPluginSDK.swift"
RESOURCES = ROOT / "OneBoard/Core/Resources/ResourceManager.swift"

HARNESS = r'''
import CoreLocation
import Foundation

@main
struct WeatherMCPTestMain {
    static func runJSON(_ service: WeatherAutomationService, _ obj: [String: Any]) async -> [String: Any] {
        let data = try! JSONSerialization.data(withJSONObject: obj)
        let str = String(decoding: data, as: UTF8.self)
        do {
            let reply = try await service.perform(str)
            return try! JSONSerialization.jsonObject(with: Data(reply.utf8)) as! [String: Any]
        } catch let err as PluginAutomationError {
            return ["error": err.rawValue]
        } catch {
            return ["error": "OTHER:\(error)"]
        }
    }

    static func req(action: String, subject: UUID, domain: UUID, args: [String: Any]) -> [String: Any] {
        [
            "actionID": action,
            "contractVersion": 1,
            "subject": subject.uuidString,
            "domain": domain.uuidString,
            "digest": String(repeating: "a", count: 64),
            "arguments": args,
        ]
    }

    static func day(date: String, low: Int, high: Int, rain: Int? = 70, amount: Double? = 1.3, condition: String = "ice") -> WeatherDay {
        WeatherDay(date: date, condition: condition, high: high, low: low,
                   rain: rain, humidity: 65, wind: 2, direction: 1, uv: 2, amount: amount,
                   sunrise: "07:00", sunset: "17:00",
                   hours: [WeatherHour(time: "09:00", condition: condition, night: false, temperature: low + 1, rain: rain)])
    }

    static func expect(_ cond: Bool, _ msg: String) {
        if !cond {
            fputs("FAIL: \(msg)\n", stderr)
            exit(1)
        }
    }

    static func main() async {
        let subjectA = UUID()
        let subjectB = UUID()
        let domain = UUID()
        let fmt = ISO8601DateFormatter()
        let evening = fmt.date(from: "2026-12-23T20:00:00+08:00")!
        let cityA = WeatherCity(id: "1001", name: "示例市", region: "浙江", country: "CN",
                                latitude: 30.29, longitude: 120.16, zone: "Asia/Shanghai")
        let cityB = WeatherCity(id: "1002", name: "Springfield", region: "Illinois", country: "US",
                                latitude: 39.78, longitude: -89.65, zone: "America/Chicago")
        let cityC = WeatherCity(id: "1003", name: "Springfield", region: "Texas", country: "US",
                                latitude: 35.10, longitude: -101.83, zone: "America/Chicago")

        actor Counter {
            var fetches = 0
            var locates = 0
            var failFetch = false
            func incFetch() { fetches += 1 }
            func incLocate() { locates += 1 }
            func setFail(_ v: Bool) { failFetch = v }
            func getFetches() -> Int { fetches }
            func getLocates() -> Int { locates }
            func isFailing() -> Bool { failFetch }
        }
        let counter = Counter()

        let deps = WeatherAutomationService.Dependencies(
            now: { evening },
            searchPlaces: { query, region, limit, _ in
                [cityA, cityB, cityC].filter {
                    $0.name.localizedCaseInsensitiveContains(query)
                        && (region == nil || ($0.region?.localizedCaseInsensitiveContains(region!) == true))
                }.prefix(limit).map { $0 }
            },
            nearestCity: { _, _, _ in cityA },
            fetchForecast: { city in
                await counter.incFetch()
                try? await Task.sleep(for: .milliseconds(30))
                if await counter.isFailing() { throw URLError(.notConnectedToInternet) }
                return (0..<7).map { i in
                    let cal = city.localCalendar
                    let d = cal.date(byAdding: .day, value: i, to: cal.startOfDay(for: evening))!
                    let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"; df.timeZone = cal.timeZone; df.locale = Locale(identifier: "en_US_POSIX")
                    let key = df.string(from: d)
                    if i == 1 { return day(date: key, low: -2, high: 4, rain: 70, amount: 1.3, condition: "ice") }
                    if i == 2 { return day(date: key, low: -10, high: 0, rain: 0, amount: 0.0, condition: "clear") }
                    if i == 3 { return day(date: key, low: -5, high: 2, rain: nil, amount: nil, condition: "cloud") }
                    return day(date: key, low: 0, high: 5, rain: 10, amount: 0.2, condition: "partly")
                }
            },
            locate: { _ in
                await counter.incLocate()
                throw WeatherLocationError.denied
            },
            savedSelection: { (nil, false) },
            preferChinese: { true }
        )

        let service = WeatherAutomationService(dependencies: deps)

        // 1 & 3: places search disambiguation + zero coordinates
        let placesRes = await runJSON(service, req(action: "weather.places", subject: subjectA, domain: domain,
                                                   args: ["query": "Springfield", "limit": 5]))
        let places = (placesRes["result"] as? [String: Any])?["places"] as? [[String: Any]] ?? []
        expect(places.count == 2, "Expected 2 Springfield candidates")
        let placesRaw = String(decoding: try! JSONSerialization.data(withJSONObject: placesRes), as: UTF8.self)
        expect(!placesRaw.contains("39.78") && !placesRaw.contains("-89.65") && !placesRaw.contains("latitude"),
               "places must not leak coordinates")

        // 2: empty saved city -> INVALID_INPUT
        let emptyCity = await runJSON(service, req(action: "weather.forecast", subject: subjectA, domain: domain,
                                                   args: ["day": "tomorrow", "days": 1, "hourly": false, "allowLocation": false, "allowStale": false, "cacheOnly": false]))
        expect(emptyCity["error"] as? String == "INVALID_INPUT", "Expected INVALID_INPUT for empty saved city")

        // Cross-subject cityRef denied
        let cityRef = places[0]["cityRef"] as! String
        let crossSubj = await runJSON(service, req(action: "weather.forecast", subject: subjectB, domain: domain,
                                                   args: ["cityRef": cityRef, "day": "tomorrow", "days": 1, "hourly": false, "allowLocation": false, "allowStale": false, "cacheOnly": false]))
        expect(crossSubj["error"] as? String == "DENIED", "Expected DENIED for cross-subject cityRef")

        // 1: Fixture tomorrow forecast + 13: concurrent coalescing
        let examplePlaces = await runJSON(service, req(action: "weather.places", subject: subjectA, domain: domain,
                                                       args: ["query": "示例", "limit": 5]))
        let exampleRef = ((examplePlaces["result"] as! [String: Any])["places"] as! [[String: Any]])[0]["cityRef"] as! String
        async let r1 = runJSON(service, req(action: "weather.forecast", subject: subjectA, domain: domain,
                                            args: ["cityRef": exampleRef, "day": "tomorrow", "days": 1, "hourly": false, "allowLocation": false, "allowStale": false, "cacheOnly": false]))
        async let r2 = runJSON(service, req(action: "weather.forecast", subject: subjectA, domain: domain,
                                            args: ["cityRef": exampleRef, "day": "tomorrow", "days": 1, "hourly": false, "allowLocation": false, "allowStale": false, "cacheOnly": false]))
        let (f1, f2) = await (r1, r2)
        let fetchesAfterCoalesce = await counter.getFetches()
        expect(fetchesAfterCoalesce == 1, "Expected concurrent requests to coalesce into 1 fetch, got \(fetchesAfterCoalesce)")
        let dayArr = ((f1["result"] as? [String: Any])?["days"] as? [[String: Any]]) ?? []
        expect(dayArr.count == 1, "Expected 1 day forecast")
        expect(dayArr[0]["date"] as? String == "2026-12-24", "Expected 2026-12-24, got \(String(describing: dayArr[0]["date"]))")
        expect(dayArr[0]["lowC"] as? Int == -2 && dayArr[0]["highC"] as? Int == 4, "Expected -2..4 C")
        expect(dayArr[0]["precipProbabilityMaxPct"] as? Int == 70, "Expected 70% precip")
        expect(dayArr[0]["precipTenthsMm"] as? Int == 13, "Expected 13 tenths mm")
        expect(dayArr[0]["condition"] as? String == "雨夹雪", "Expected 雨夹雪")
        let fRaw = String(decoding: try! JSONSerialization.data(withJSONObject: f1), as: UTF8.self)
        expect(!fRaw.contains("30.29") && !fRaw.contains("120.16"), "forecast must not leak coordinates")
        expect(f2["result"] != nil, "Second coalesced call must succeed")

        // 5: offline fresh cache -> stale=false, no new fetch
        await counter.setFail(true)
        let cached = await runJSON(service, req(action: "weather.forecast", subject: subjectA, domain: domain,
                                                args: ["cityRef": exampleRef, "day": "tomorrow", "days": 1, "hourly": false, "allowLocation": false, "allowStale": false, "cacheOnly": true]))
        expect((cached["result"] as? [String: Any])?["stale"] as? Bool == false, "Fresh cache must report stale=false")
        expect(await counter.getFetches() == 1, "cacheOnly fresh hit must not fetch")

        // 8 & 9: zero vs missing precip + negative temp
        let multi = await runJSON(service, req(action: "weather.forecast", subject: subjectA, domain: domain,
                                               args: ["cityRef": exampleRef, "start": "2026-12-25", "days": 2, "hourly": false, "allowLocation": false, "allowStale": false, "cacheOnly": true]))
        let mDays = ((multi["result"] as? [String: Any])?["days"] as? [[String: Any]]) ?? []
        expect(mDays.count == 2, "Expected 2 days")
        expect(mDays[0]["lowC"] as? Int == -10 && mDays[0]["precipProbabilityMaxPct"] as? Int == 0, "Expected 0% kept as 0")
        expect(mDays[1]["precipProbabilityMaxPct"] == nil && mDays[1]["precipMissing"] as? Bool == true, "Expected missing precip omitted + flagged")

        // 12: out-of-range (>7 days) -> INVALID_INPUT
        let oob = await runJSON(service, req(action: "weather.forecast", subject: subjectA, domain: domain,
                                             args: ["cityRef": exampleRef, "start": "2027-01-10", "days": 1, "hourly": false, "allowLocation": false, "allowStale": false, "cacheOnly": false]))
        expect(oob["error"] as? String == "INVALID_INPUT", "Expected INVALID_INPUT for >7 days")

        // day + start mutually exclusive
        let mutual = await runJSON(service, req(action: "weather.forecast", subject: subjectA, domain: domain,
                                                args: ["cityRef": exampleRef, "day": "tomorrow", "start": "2026-12-24", "days": 1, "hourly": false, "allowLocation": false, "allowStale": false, "cacheOnly": false]))
        expect(mutual["error"] as? String == "INVALID_INPUT", "day and start must be mutually exclusive")

        // 7: cacheOnly miss -> PERMISSION_REQUIRED
        let miss = await runJSON(service, req(action: "weather.forecast", subject: subjectA, domain: domain,
                                              args: ["cityRef": cityRef, "day": "tomorrow", "days": 1, "hourly": false, "allowLocation": false, "allowStale": false, "cacheOnly": true]))
        expect(miss["error"] as? String == "PERMISSION_REQUIRED", "cacheOnly miss must return PERMISSION_REQUIRED")

        // 4: denied location (automatic selection, allowLocation=false) -> ZERO locate() calls
        var locDeps = deps
        locDeps.savedSelection = { (nil, true) }
        let locService = WeatherAutomationService(dependencies: locDeps)
        let deniedLoc = await runJSON(locService, req(action: "weather.forecast", subject: subjectA, domain: domain,
                                                      args: ["day": "tomorrow", "days": 1, "hourly": false, "allowLocation": false, "allowStale": false, "cacheOnly": false]))
        expect(deniedLoc["error"] as? String == "PERMISSION_REQUIRED", "Expected PERMISSION_REQUIRED when allowLocation=false")
        expect(await counter.getLocates() == 0, "Denied location must perform zero locate() calls")

        // 11: Year rollover (2026-12-31 -> 2027-01-01)
        let nye = fmt.date(from: "2026-12-31T23:30:00+08:00")!
        var nyeDeps = deps
        nyeDeps.now = { nye }
        nyeDeps.fetchForecast = { city in
            [day(date: "2026-12-31", low: -1, high: 3), day(date: "2027-01-01", low: -3, high: 2)]
        }
        let nyeService = WeatherAutomationService(dependencies: nyeDeps)
        let np = await runJSON(nyeService, req(action: "weather.places", subject: subjectA, domain: domain, args: ["query": "示例", "limit": 1]))
        let nRef = ((np["result"] as! [String: Any])["places"] as! [[String: Any]])[0]["cityRef"] as! String
        let nr = await runJSON(nyeService, req(action: "weather.forecast", subject: subjectA, domain: domain,
                                               args: ["cityRef": nRef, "day": "tomorrow", "days": 1, "hourly": false, "allowLocation": false, "allowStale": false, "cacheOnly": false]))
        let nDays = ((nr["result"] as? [String: Any])?["days"] as? [[String: Any]]) ?? []
        expect(nDays.first?["date"] as? String == "2027-01-01", "Year rollover must produce 2027-01-01")

        // 10: DST transition (America/New_York 2026-03-07 23:00 EST -> tomorrow 2026-03-08)
        let dst = fmt.date(from: "2026-03-07T23:00:00-05:00")!
        var dstDeps = deps
        dstDeps.now = { dst }
        dstDeps.fetchForecast = { _ in
            [day(date: "2026-03-07", low: 2, high: 10), day(date: "2026-03-08", low: 3, high: 12)]
        }
        let dstService = WeatherAutomationService(dependencies: dstDeps)
        let dp = await runJSON(dstService, req(action: "weather.places", subject: subjectA, domain: domain, args: ["query": "Springfield", "limit": 1]))
        let dRef = ((dp["result"] as! [String: Any])["places"] as! [[String: Any]])[0]["cityRef"] as! String
        let dr = await runJSON(dstService, req(action: "weather.forecast", subject: subjectA, domain: domain,
                                               args: ["cityRef": dRef, "day": "tomorrow", "days": 1, "hourly": false, "allowLocation": false, "allowStale": false, "cacheOnly": false]))
        let dDays = ((dr["result"] as? [String: Any])?["days"] as? [[String: Any]]) ?? []
        expect(dDays.first?["date"] as? String == "2026-03-08", "DST rollover must use localCalendar tomorrow 2026-03-08")

        // 6: Stale cache (allowStale true vs false)
        final class ClockBox: @unchecked Sendable {
            var now: Date
            init(_ d: Date) { self.now = d }
        }
        let clock = ClockBox(evening)
        var staleDeps = deps
        staleDeps.now = { clock.now }
        staleDeps.fetchForecast = { _ in [day(date: "2026-12-24", low: -2, high: 4)] }
        let staleService = WeatherAutomationService(dependencies: staleDeps)
        let sp1 = await runJSON(staleService, req(action: "weather.places", subject: subjectA, domain: domain, args: ["query": "示例", "limit": 1]))
        let sRef1 = ((sp1["result"] as! [String: Any])["places"] as! [[String: Any]])[0]["cityRef"] as! String
        _ = await runJSON(staleService, req(action: "weather.forecast", subject: subjectA, domain: domain,
                                            args: ["cityRef": sRef1, "day": "tomorrow", "days": 1, "hourly": false, "allowLocation": false, "allowStale": false, "cacheOnly": false]))
        clock.now = evening.addingTimeInterval(1900) // forecast cache expired (>30min)
        let expiredRef = await runJSON(staleService, req(action: "weather.forecast", subject: subjectA, domain: domain,
                                                         args: ["cityRef": sRef1, "day": "tomorrow", "days": 1, "hourly": false, "allowLocation": false, "allowStale": true, "cacheOnly": true]))
        expect(expiredRef["error"] as? String == "DENIED", "Expired cityRef must be rejected")
        let sp2 = await runJSON(staleService, req(action: "weather.places", subject: subjectA, domain: domain, args: ["query": "示例", "limit": 1]))
        let sRef2 = ((sp2["result"] as! [String: Any])["places"] as! [[String: Any]])[0]["cityRef"] as! String
        let staleAllowed = await runJSON(staleService, req(action: "weather.forecast", subject: subjectA, domain: domain,
                                                           args: ["cityRef": sRef2, "day": "tomorrow", "days": 1, "hourly": false, "allowLocation": false, "allowStale": true, "cacheOnly": true]))
        expect((staleAllowed["result"] as? [String: Any])?["stale"] as? Bool == true, "Expired cache with allowStale=true must report stale=true")
        let staleDenied = await runJSON(staleService, req(action: "weather.forecast", subject: subjectA, domain: domain,
                                                          args: ["cityRef": sRef2, "day": "tomorrow", "days": 1, "hourly": false, "allowLocation": false, "allowStale": false, "cacheOnly": true]))
        expect(staleDenied["error"] as? String == "PERMISSION_REQUIRED", "Expired cache with allowStale=false must fail")

        print("PASS weather_mcp: 13 scenarios verified")
    }
}
'''


def main():
    sdk = sp.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
    arch = platform.machine()
    with tempfile.TemporaryDirectory(prefix="ob-weather-mcp-") as tmp:
        tmp = Path(tmp)
        weather_lib = tmp / "liboneboard_weather.a"
        sp.run(["bash", str(CALENDAR / "weather-cargo.sh"), "build", str(weather_lib)], check=True)
        driver = tmp / "main.swift"
        driver.write_text(HARNESS)
        binary = tmp / "weather_mcp_test"
        sp.run([
            "nice", "-n", "10", "xcrun", "swiftc",
            "-sdk", sdk, "-j", "4", "-swift-version", "5", "-parse-as-library",
            "-target", f"{arch}-apple-macosx15.0",
            "-framework", "AppKit", "-framework", "CoreLocation", "-framework", "Foundation", "-framework", "SwiftUI",
            str(weather_lib),
            str(RESOURCES),
            str(SDK),
            str(CALENDAR / "Sources/CalendarWeatherLocation.swift"),
            str(CALENDAR / "Sources/CalendarWeather.swift"),
            str(CALENDAR / "Sources/WeatherAutomationService.swift"),
            str(driver),
            "-o", str(binary),
        ], check=True)
        sp.run([str(binary)], check=True)


if __name__ == "__main__":
    main()

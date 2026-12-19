import Foundation
import CoreLocation

private final class Offline: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

// Run in a separate executable. The suite and all coordinates used here are synthetic test inputs.
@main
struct CalendarWeatherTests {
    static func checkOfflineDirectory() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let data = try await WeatherDirectory.shared.index()
        try data.write(to: file)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Offline.self]
        let directory = WeatherDirectory(file: file, session: URLSession(configuration: config))
        for days in [0, 8, 91] {
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-Double(days) * 86400)],
                                                  ofItemAtPath: file.path)
            do {
                let cached = try await directory.index()
                precondition(days < 90 && cached == data)
            } catch {
                guard days == 91 else { throw error }
            }
        }
    }

    @MainActor
    static func main() async throws {
        let suite = "weather.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let regions: [[String]] = try await CalendarWeatherAPI.places(.init(action: "regions", zh: true))
        precondition(regions.contains(["CN", "浙江省"]) && regions.count > 1000)
        try await checkOfflineDirectory()
        let values: [WeatherCity] = try await CalendarWeatherAPI.places(.init(action: "cities", zh: true, country: "CN", region: "浙江省"))
        let city: WeatherCity = try await CalendarWeatherAPI.places(.init(action: "nearest", zh: true, latitude: 30.29, longitude: 120.16))
        precondition(values.contains(city) && city.name == "杭州")
        let other = values.first { $0.name == "宁波" }!
        var old = city
        old.id = nil
        defaults.set(try JSONEncoder().encode(old), forKey: "calendar.weather.city")
        let weather = CalendarWeather(defaults: defaults)
        precondition(weather.city == old && weather.saved == [old])
        let grid = Calendar(identifier: .gregorian)
        let today = grid.date(from: DateComponents(year: 2026, month: 12, day: 30))!
        let now = city.localCalendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12))!
        for offset in -1...7 {
            let date = grid.date(byAdding: .day, value: offset, to: today)!
            precondition(weather.showsPlaceholder(on: date, now: now) == (0..<7).contains(offset))
        }
        weather.select(city)
        weather.select(other)
        weather.select(city)
        precondition(weather.city == old && weather.saved == [old, other])
        weather.useCurrent()
        let automatic = CalendarWeather(defaults: defaults)
        precondition(automatic.automatic && automatic.city == nil && automatic.saved.count == 2)
        weather.select(other)
        let restored = CalendarWeather(defaults: defaults)
        precondition(!restored.automatic && restored.city == other)
        restored.remove(other)
        precondition(restored.city == old)
        restored.select(nil)
        precondition(CalendarWeather(defaults: defaults).city == nil && restored.saved.count == 1)
        precondition(!restored.showsPlaceholder(on: today, now: now))
        restored.remove(old)
        precondition(CalendarWeather(defaults: defaults).saved.isEmpty)
        print("City catalog, location matching, migration, deduplication, persistence and removal passed")
        weather.select(city)
        let task = Task { await weather.refreshWhileVisible() }
        defer { task.cancel() }
        for _ in 0..<250 where weather.days.isEmpty && !weather.failed {
            try await Task.sleep(for: .milliseconds(100))
        }
        let hours = weather.days.values.flatMap(\.hours).count
        precondition(weather.days.count == 7 && hours == 168)
        precondition(weather.days.values.allSatisfy { $0.sunrise != nil && $0.high >= $0.low })
        let reopened = CalendarWeather(defaults: defaults)
        precondition(reopened.days.count == 7 && !reopened.showsPlaceholder(on: Date()))
        weather.select(other)
        precondition(weather.days.isEmpty)
        weather.select(city)
        precondition(weather.days.count == 7)
        print("Seven-day forecast and instant cache switching passed:", hours, "hours")
    }
}

import Foundation
import Combine
import CoreLocation

@_silgen_name("ob_weather_places")
private func lookupPlaces(_ data: UnsafePointer<UInt8>, _ length: Int,
                          _ index: UnsafeRawPointer?, _ count: Int) -> UnsafeMutablePointer<CChar>?

@_silgen_name("ob_weather_parse")
private func parseWeather(_ data: UnsafePointer<UInt8>, _ length: Int, _ search: Bool) -> UnsafeMutablePointer<CChar>?
@_silgen_name("ob_weather_free")
private func freeWeather(_ result: UnsafeMutablePointer<CChar>)

struct WeatherCity: Codable, Equatable, Sendable {
    var id: String? = nil
    let name: String
    var key: String { id ?? "\(latitude),\(longitude)" }
    let region, country: String?
    let latitude, longitude: Double
    let zone: String

    var localCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone) ?? .current
        return calendar
    }
}

struct WeatherHour: Decodable, Sendable {
    let time, condition: String
    let night: Bool
    let temperature: Int
    let rain: Int?
}

struct WeatherDay: Decodable, Sendable {
    let date, condition: String
    let high, low: Int
    let rain, humidity, wind, direction, uv: Int?
    let amount: Double?
    let sunrise, sunset: String?
    let hours: [WeatherHour]
}

@_silgen_name("ob_weather_index")
private func buildIndex(_ zip: UnsafeRawPointer?, _ length: Int,
                        _ admin: UnsafeRawPointer?, _ count: Int) -> UnsafeMutablePointer<CChar>?

// A single replaceable disk cache. Only the public data files are requested from GeoNames.
actor WeatherDirectory {
    static let shared = WeatherDirectory()
    private let file: URL
    private let session: URLSession
    private var refreshing = false

    init(file: URL = URL.cachesDirectory.appending(path: "OneBoard/CalendarWeather/cities-v1.tsv"),
         session: URLSession? = nil) {
        self.file = file
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 45
        config.timeoutIntervalForRequest = 20
        config.urlCache = nil
        self.session = session ?? URLSession(configuration: config)
    }

    func index() async throws -> Data {
        // A picker can open while automatic location is downloading the same directory.
        // The scheduler bounds concurrent callers. Wait for the atomic replacement.
        while refreshing { try await Task.sleep(for: .milliseconds(150)) }
        try Task.checkCancellation()
        var file = self.file
        file.removeAllCachedResourceValues()
        let meta = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let age = -(meta?.contentModificationDate?.timeIntervalSinceNow ?? -.infinity)
        var fallback: Data?
        if (0..<7_776_000).contains(age), (500_000...6_000_000).contains(meta?.fileSize ?? 0),
           let data = try? Data(contentsOf: file, options: .mappedIfSafe), data.last == 10 {
            if age < 7 * 86400 { return data }
            fallback = data
        }
        refreshing = true
        defer { refreshing = false }
        do {
            let admin = try await download("admin1CodesASCII.txt", limit: 1_000_000)
            let archive = try await download("cities15000.zip", limit: 8_000_000)
            try Task.checkCancellation()
            let parsed = archive.withUnsafeBytes { zip in
                admin.withUnsafeBytes { regions in
                    buildIndex(zip.baseAddress, zip.count, regions.baseAddress, regions.count)
                }
            }
            guard let parsed else { throw URLError(.cannotParseResponse) }
            let data = Data(bytesNoCopy: parsed, count: strlen(parsed), deallocator: .custom { p, _ in
                freeWeather(p.assumingMemoryBound(to: CChar.self))
            })
            try Task.checkCancellation()
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
            return data
        } catch {
            try Task.checkCancellation()
            if let fallback { return fallback }
            throw error
        }
    }

    private func download(_ name: String, limit: Int) async throws -> Data {
        let url = URL(string: "https://download.geonames.org/export/dump/")!.appendingPathComponent(name)
        let (temp, response) = try await session.download(from: url)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let size = try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize, (1...limit).contains(size)
        else { throw URLError(.badServerResponse) }
        return try Data(contentsOf: temp, options: .mappedIfSafe)
    }
}

enum CalendarWeatherAPI {
    private static let resources = ResourceManager(taskScheduler: .init(capacity: 2))
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        return URLSession(configuration: config)
    }()

    struct Lookup: Encodable, Sendable {
        let action: String
        let zh: Bool
        var country: String?
        var region: String?
        var query: String?
        var limit: Int?
        var latitude: Double?
        var longitude: Double?
    }

    static func places<T: Decodable & Sendable>(_ query: Lookup) async throws -> T {
        try Task.checkCancellation()
        guard resources.taskScheduler.tryEnqueue(taskId: "places") else { throw URLError(.resourceUnavailable) }
        defer { _ = resources.taskScheduler.dequeue() }
        let index = try await WeatherDirectory.shared.index()
        try Task.checkCancellation()
        let payload = try JSONEncoder().encode(query)
        return try payload.withUnsafeBytes { bytes in
            guard let start = bytes.bindMemory(to: UInt8.self).baseAddress,
                  let parsed = index.withUnsafeBytes({ lookupPlaces(start, bytes.count, $0.baseAddress, $0.count) }) else { throw WeatherLocationError.unavailable }
            defer { freeWeather(parsed) }
            return try JSONDecoder().decode(T.self, from: Data(bytesNoCopy: parsed, count: strlen(parsed), deallocator: .none))
        }
    }

    static func forecast(_ city: WeatherCity) async throws -> [WeatherDay] {
        try await request(fields: [
            "latitude": String(city.latitude), "longitude": String(city.longitude),
            "timezone": city.zone, "forecast_days": "7", "wind_speed_unit": "ms",
            "daily": "temperature_2m_max,temperature_2m_min,weather_code,precipitation_probability_max,precipitation_sum,sunrise,sunset,wind_speed_10m_max,wind_direction_10m_dominant,uv_index_max",
            "hourly": "temperature_2m,weather_code,precipitation_probability,relative_humidity_2m,is_day"
        ])
    }

    private static func request<T: Decodable>(fields: [String: String]) async throws -> T {
        try Task.checkCancellation()
        guard resources.taskScheduler.tryEnqueue(taskId: "forecast") else {
            throw URLError(.resourceUnavailable)
        }
        defer { _ = resources.taskScheduler.dequeue() }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "api.open-meteo.com"
        url.path = "/v1/forecast"
        url.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let endpoint = url.url else { throw URLError(.badURL) }
        let (bytes, response) = try await session.bytes(from: endpoint)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        var payload = Data()
        for try await byte in bytes {
            guard payload.count < 262144 else { throw URLError(.dataLengthExceedsMaximum) }
            payload.append(byte)
        }
        try Task.checkCancellation()
        return try payload.withUnsafeBytes { raw in
            guard let start = raw.bindMemory(to: UInt8.self).baseAddress,
                  let parsed = parseWeather(start, raw.count, false) else { throw URLError(.cannotParseResponse) }
            defer { freeWeather(parsed) }
            return try JSONDecoder().decode(T.self, from: Data(bytesNoCopy: parsed, count: strlen(parsed), deallocator: .none))
        }
    }
}

@MainActor
final class CalendarWeather: ObservableObject {
    private struct Preferences: Codable {
        var saved: [WeatherCity] = []
        var selection: String?
    }
    static let current = "current"
    static let limit = 32
    private static let preference = "calendar.weather.places"
    private static let legacy = "calendar.weather.city"
    private let defaults: UserDefaults
    private let location = CalendarWeatherLocation()
    private var allowPrompt = false
    private struct CacheEntry {
        let key: String
        let days: [String: WeatherDay]
        let expiry: Date
    }
    // Eight most recently viewed cities. Evict on expiry (30 minutes or local midnight).
    private static var cache = [CacheEntry]()
    @Published private var preferences: Preferences
    @Published private(set) var city: WeatherCity?
    @Published private(set) var days = [String: WeatherDay]()
    @Published private(set) var failed = false
    @Published private(set) var locating = false
    @Published private(set) var locationError: WeatherLocationError?
    @Published private(set) var revision = 0
    var saved: [WeatherCity] { preferences.saved }
    var selection: String? { preferences.selection }
    var automatic: Bool { selection == Self.current }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let prefs: Preferences
        if let data = defaults.data(forKey: Self.preference),
           let decoded = try? JSONDecoder().decode(Preferences.self, from: data) {
            prefs = decoded
        } else if let data = defaults.data(forKey: Self.legacy),
                  let old = try? JSONDecoder().decode(WeatherCity.self, from: data) {
            prefs = Preferences(saved: [old], selection: old.key)
            defaults.set(try? JSONEncoder().encode(prefs), forKey: Self.preference)
        } else { prefs = Preferences() }
        preferences = prefs
        city = prefs.saved.first { $0.key == prefs.selection }
        // Seed the very first SwiftUI frame before the visibility task starts.
        days = Self.cachedDays(for: prefs.selection)
        location.revoked = { [weak self] in
            guard let self, self.automatic else { return }
            self.city = nil
            self.days = [:]
            self.locationError = .denied
            self.revision += 1
        }
    }

    func existing(_ value: WeatherCity) -> WeatherCity? {
        saved.first { $0.key == value.key || ($0.latitude == value.latitude && $0.longitude == value.longitude) }
    }

    func select(_ value: WeatherCity?) {
        let match = value.flatMap(existing)
        if let value, match == nil {
            guard saved.count < Self.limit else { return }
            preferences.saved.append(value)
        }
        activate((match ?? value)?.key)
    }

    func remove(_ value: WeatherCity) {
        preferences.saved.removeAll { $0.key == value.key }
        if selection == value.key { activate(saved.first?.key) }
        else { persist() }
        Self.cache.removeAll { $0.key == value.key }
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(preferences), forKey: Self.preference)
    }

    func useCurrent() { activate(Self.current) }
    func retry() { activate(selection) }
    // Invalidate callbacks even when a disappearing panel has no new selection.
    private var session = UUID()
    func stop() {
        session = UUID()
        location.stop()
        locating = false
    }

    private func activate(_ key: String?) {
        stop()
        preferences.selection = key
        allowPrompt = automatic
        city = saved.first { $0.key == key }
        days = Self.cachedDays(for: key)
        failed = false
        locationError = nil
        persist()
        revision += 1
    }

    private static func cachedDays(for key: String?) -> [String: WeatherDay] {
        guard let key, key != current else { return [:] }
        return cache.first { $0.key == key && $0.expiry > Date() }?.days ?? [:]
    }

    func showsPlaceholder(on date: Date, now: Date = Date()) -> Bool {
        guard selection != nil, days.isEmpty, !failed, locationError == nil else { return false }
        // Grid cells represent civil dates. The city's local "today" may differ from the Mac's.
        let grid = Calendar(identifier: .gregorian)
        let local = city?.localCalendar ?? grid
        let components = local.dateComponents([.year, .month, .day], from: now)
        guard let first = grid.date(from: components),
              let offset = grid.dateComponents([.day], from: first, to: grid.startOfDay(for: date)).day
        else { return false }
        return (0..<7).contains(offset)
    }

    func day(_ date: Date) -> WeatherDay? {
        guard !days.isEmpty else { return nil }
        // The date *label* in the grid matches the city's civil date, even across UTC offsets.
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return days[String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)]
    }

    func refreshWhileVisible(fetch: (WeatherCity) async throws -> [WeatherDay] = CalendarWeatherAPI.forecast) async {
        let generation = session
        let prompt = allowPrompt
        allowPrompt = false
        guard selection != nil else { return }
        do {
            var first = true
            while !Task.isCancelled && generation == session {
                if automatic {
                    locating = true
                    let coordinate = try await location.coordinate(allowPrompt: first && prompt)
                    guard generation == session, !Task.isCancelled else { return }
                    locating = false
                    let result: WeatherCity = try await CalendarWeatherAPI.places(.init(
                        action: "nearest", zh: defaults.string(forKey: "app_language") != "en",
                        latitude: coordinate.latitude, longitude: coordinate.longitude))
                    guard generation == session, !Task.isCancelled else { return }
                    if city?.key != result.key { days = [:] }
                    city = result
                    locationError = nil
                }
                first = false
                guard let city else { return }
                Self.cache.removeAll { $0.expiry <= Date() }
                let entry: CacheEntry
                if let index = Self.cache.firstIndex(where: { $0.key == city.key }) {
                    entry = Self.cache.remove(at: index)
                } else {
                    let forecast = try await fetch(city)
                    guard generation == session, !Task.isCancelled else { return }
                    let now = Date()
                    let midnight = city.localCalendar.dateInterval(of: .day, for: now)?.end ?? .distantFuture
                    entry = CacheEntry(key: city.key, days: Dictionary(uniqueKeysWithValues: forecast.map { ($0.date, $0) }),
                                       expiry: min(midnight, now.addingTimeInterval(1800)))
                }
                Self.cache.insert(entry, at: 0)
                if Self.cache.count > 8 { Self.cache.removeLast() }
                days = entry.days
                failed = false
                try await Task.sleep(for: .seconds(max(1, entry.expiry.timeIntervalSinceNow)), tolerance: .seconds(1))
            }
        } catch {
            guard generation == session, !Task.isCancelled, !(error is CancellationError) else { return }
            locating = false
            days = [:]
            if let reason = error as? WeatherLocationError { locationError = reason; city = nil }
            else { failed = true }
        }
    }
}

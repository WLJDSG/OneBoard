import CoreLocation
import Foundation

/// 窗口无关的异步天气自动化服务。
/// 复用 `CalendarWeatherAPI` / `WeatherCity` / `WeatherDay` 与 `oneboard-weather` 索引，
/// 不修改用户城市选择偏好、不在响应或审计中返回坐标，且未获明确许可时绝不调用系统定位。
actor WeatherAutomationService {
    struct PlacesArgs: Decodable, Sendable {
        let query: String
        let region: String?
        let limit: Int
    }

    struct ForecastArgs: Decodable, Sendable {
        let cityRef: String?
        let day: String?
        let start: String?
        let days: Int
        let hourly: Bool
        let allowLocation: Bool
        let allowStale: Bool
        let cacheOnly: Bool
    }

    struct PlaceOutput: Encodable, Sendable {
        let cityRef: String
        let name: String
        let region: String?
        let country: String?
        let zone: String
    }

    struct HourOutput: Encodable, Sendable {
        let time: String
        let condition: String
        let tempC: Int
        let precipProbabilityPct: Int?
        let night: Bool
    }

    struct DayOutput: Encodable, Sendable {
        let date: String
        let condition: String
        let lowC: Int
        let highC: Int
        let precipProbabilityMaxPct: Int?
        let precipTenthsMm: Int?
        let precipMissing: Bool?
        let hours: [HourOutput]?
    }

    struct ForecastOutput: Encodable, Sendable {
        let city: String
        let zone: String
        let source: String
        let fetchedAt: String
        let stale: Bool
        let days: [DayOutput]
    }

    struct RefEntry {
        let subject: UUID
        let domain: UUID
        let city: WeatherCity
        let expiresAt: Date
    }

    struct CacheEntry {
        let days: [String: WeatherDay]
        let fetchedAt: Date
        let expiresAt: Date
        let source: String
    }

    struct Dependencies: Sendable {
        var now: @Sendable () -> Date
        var searchPlaces: @Sendable (String, String?, Int, Bool) async throws -> [WeatherCity]
        var nearestCity: @Sendable (Double, Double, Bool) async throws -> WeatherCity
        var fetchForecast: @Sendable (WeatherCity) async throws -> [WeatherDay]
        var locate: @Sendable (Bool) async throws -> CLLocationCoordinate2D
        var savedSelection: @Sendable () -> (city: WeatherCity?, automatic: Bool)
        var preferChinese: @Sendable () -> Bool

        static var live: Dependencies {
            Dependencies(
                now: { Date() },
                searchPlaces: { query, region, limit, zh in
                    try await CalendarWeatherAPI.places(.init(
                        action: "search", zh: zh, region: region,
                        query: query, limit: limit
                    ))
                },
                nearestCity: { lat, lon, zh in
                    try await CalendarWeatherAPI.places(.init(
                        action: "nearest", zh: zh, latitude: lat, longitude: lon
                    ))
                },
                fetchForecast: { city in
                    try await CalendarWeatherAPI.forecast(city)
                },
                locate: { allowPrompt in
                    try await withCheckedThrowingContinuation { continuation in
                        Task { @MainActor in
                            do {
                                let locator = CalendarWeatherLocation()
                                let coord = try await locator.coordinate(allowPrompt: allowPrompt)
                                continuation.resume(returning: coord)
                            } catch {
                                continuation.resume(throwing: error)
                            }
                        }
                    }
                },
                savedSelection: {
                    let defaults = UserDefaults.standard
                    guard let data = defaults.data(forKey: "calendar.weather.places"),
                          let decoded = try? JSONDecoder().decode(SavedWeatherPrefs.self, from: data) else {
                        return (nil, false)
                    }
                    if decoded.selection == "current" {
                        return (nil, true)
                    }
                    return (decoded.saved.first { $0.key == decoded.selection }, false)
                },
                preferChinese: {
                    UserDefaults.standard.string(forKey: "app_language") != "en"
                }
            )
        }
    }

    private struct SavedWeatherPrefs: Decodable {
        let saved: [WeatherCity]
        let selection: String?
    }

    static let shared = WeatherAutomationService(dependencies: .live)

    private let deps: Dependencies
    private var refs: [String: RefEntry] = [:]
    private var cache: [String: CacheEntry] = [:]
    private var inFlight: [String: Task<CacheEntry, Error>] = [:]
    private let maxRefs = 128
    private let maxCache = 16
    private let refTTL: TimeInterval = 1800

    init(dependencies: Dependencies) {
        self.deps = dependencies
    }

    func perform(_ requestJSON: String) async throws -> String {
        struct Envelope: Decodable {
            let actionID: String
            let subject: UUID
            let domain: UUID
        }
        guard let data = requestJSON.data(using: .utf8),
              let header = try? JSONDecoder().decode(Envelope.self, from: data) else {
            throw PluginAutomationError.invalidInput
        }
        switch header.actionID {
        case "weather.places":
            let req = try PluginAutomationRequest<PlacesArgs>.decode(requestJSON)
            let output = try await searchPlaces(req.arguments, subject: req.subject, domain: req.domain)
            return encodeResult(output)
        case "weather.forecast":
            let req = try PluginAutomationRequest<ForecastArgs>.decode(requestJSON)
            let output = try await forecast(req.arguments, subject: req.subject, domain: req.domain)
            return encodeResult(output)
        default:
            throw PluginAutomationError.denied
        }
    }

    private struct ResultWrapper<U: Encodable>: Encodable { let result: U }

    private func encodeResult<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(ResultWrapper(result: value)) else {
            return PluginAutomationError.unknown.response
        }
        return String(decoding: data, as: UTF8.self)
    }

    func searchPlaces(_ args: PlacesArgs, subject: UUID, domain: UUID) async throws -> [String: [PlaceOutput]] {
        let trimmed = args.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, (1...10).contains(args.limit) else {
            throw PluginAutomationError.invalidInput
        }
        let now = deps.now()
        pruneRefs(now: now)
        let cities = try await deps.searchPlaces(trimmed, args.region, args.limit, deps.preferChinese())
        var out: [PlaceOutput] = []
        for city in cities.prefix(args.limit) {
            let token = issueRef(for: city, subject: subject, domain: domain, now: now)
            out.append(PlaceOutput(
                cityRef: token,
                name: city.name,
                region: city.region,
                country: city.country,
                zone: city.zone
            ))
        }
        return ["places": out]
    }

    func forecast(_ args: ForecastArgs, subject: UUID, domain: UUID) async throws -> ForecastOutput {
        guard (1...7).contains(args.days) else { throw PluginAutomationError.invalidInput }
        if args.day != nil && args.start != nil { throw PluginAutomationError.invalidInput }

        let now = deps.now()
        pruneRefs(now: now)

        let city: WeatherCity
        if let ref = args.cityRef {
            guard let entry = refs[ref], entry.expiresAt > now,
                  entry.subject == subject, entry.domain == domain else {
                throw PluginAutomationError.denied
            }
            city = entry.city
        } else {
            let saved = deps.savedSelection()
            if let savedCity = saved.city {
                city = savedCity
            } else if saved.automatic {
                guard args.allowLocation else {
                    throw PluginAutomationError.permissionRequired
                }
                let coord = try await deps.locate(false)
                try Task.checkCancellation()
                city = try await deps.nearestCity(coord.latitude, coord.longitude, deps.preferChinese())
            } else {
                throw PluginAutomationError.invalidInput
            }
        }

        let localCal = city.localCalendar
        let todayStart = localCal.startOfDay(for: now)
        let startDay: Date
        if let explicit = args.start {
            guard let parsed = parseStrictDate(explicit, calendar: localCal) else {
                throw PluginAutomationError.invalidInput
            }
            startDay = parsed
        } else if args.day == "tomorrow" {
            guard let tomorrow = localCal.date(byAdding: .day, value: 1, to: todayStart) else {
                throw PluginAutomationError.invalidInput
            }
            startDay = tomorrow
        } else {
            startDay = todayStart
        }

        var wantedDates: [String] = []
        for offset in 0..<args.days {
            guard let date = localCal.date(byAdding: .day, value: offset, to: startDay) else {
                throw PluginAutomationError.invalidInput
            }
            let diff = localCal.dateComponents([.day], from: todayStart, to: date).day ?? -1
            guard (0..<7).contains(diff) else {
                throw PluginAutomationError.invalidInput
            }
            wantedDates.append(formatDate(date, calendar: localCal))
        }

        let (entry, isStale) = try await resolveForecast(for: city, now: now,
                                                         allowStale: args.allowStale,
                                                         cacheOnly: args.cacheOnly)

        var daysOut: [DayOutput] = []
        for key in wantedDates {
            guard let day = entry.days[key] else {
                throw PluginAutomationError.unknown
            }
            let precipMissing = day.rain == nil && day.amount == nil
            let hoursOut: [HourOutput]? = args.hourly ? Array(day.hours.prefix(24)).map {
                HourOutput(
                    time: $0.time,
                    condition: Self.conditionLabel($0.condition, zh: deps.preferChinese()),
                    tempC: $0.temperature,
                    precipProbabilityPct: $0.rain,
                    night: $0.night
                )
            } : nil
            daysOut.append(DayOutput(
                date: day.date,
                condition: Self.conditionLabel(day.condition, zh: deps.preferChinese()),
                lowC: day.low,
                highC: day.high,
                precipProbabilityMaxPct: day.rain,
                precipTenthsMm: day.amount.map { Int(($0 * 10.0).rounded()) },
                precipMissing: precipMissing ? true : nil,
                hours: hoursOut
            ))
        }

        let iso = ISO8601DateFormatter()
        iso.timeZone = localCal.timeZone
        return ForecastOutput(
            city: city.name,
            zone: city.zone,
            source: entry.source,
            fetchedAt: iso.string(from: entry.fetchedAt),
            stale: isStale,
            days: daysOut
        )
    }

    private func resolveForecast(
        for city: WeatherCity,
        now: Date,
        allowStale: Bool,
        cacheOnly: Bool
    ) async throws -> (CacheEntry, Bool) {
        if let existing = cache[city.key], existing.expiresAt > now {
            return (existing, false)
        }
        if cacheOnly {
            if let existing = cache[city.key], allowStale {
                return (existing, true)
            }
            throw PluginAutomationError.permissionRequired
        }
        let task: Task<CacheEntry, Error>
        if let running = inFlight[city.key] {
            task = running
        } else {
            let fetch = deps.fetchForecast
            let created = Task<CacheEntry, Error> {
                let days = try await fetch(city)
                let map = Dictionary(uniqueKeysWithValues: days.map { ($0.date, $0) })
                let midnight = city.localCalendar.dateInterval(of: .day, for: now)?.end ?? now.addingTimeInterval(1800)
                return CacheEntry(
                    days: map,
                    fetchedAt: now,
                    expiresAt: min(midnight, now.addingTimeInterval(1800)),
                    source: "open-meteo"
                )
            }
            inFlight[city.key] = created
            task = created
        }
        do {
            let fresh = try await task.value
            inFlight[city.key] = nil
            cache[city.key] = fresh
            if cache.count > maxCache, let oldest = cache.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key {
                cache.removeValue(forKey: oldest)
            }
            return (fresh, false)
        } catch {
            inFlight[city.key] = nil
            if let stale = cache[city.key], allowStale {
                return (stale, true)
            }
            throw error
        }
    }

    private func issueRef(for city: WeatherCity, subject: UUID, domain: UUID, now: Date) -> String {
        let token = "city_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16)
        refs[token] = RefEntry(subject: subject, domain: domain, city: city, expiresAt: now.addingTimeInterval(refTTL))
        if refs.count > maxRefs, let oldest = refs.min(by: { $0.value.expiresAt < $1.value.expiresAt })?.key {
            refs.removeValue(forKey: oldest)
        }
        return token
    }

    private func pruneRefs(now: Date) {
        refs = refs.filter { $0.value.expiresAt > now }
    }

    private func parseStrictDate(_ raw: String, calendar: Calendar) -> Date? {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = calendar.timeZone
        fmt.isLenient = false
        guard let parsed = fmt.date(from: raw), fmt.string(from: parsed) == raw else {
            return nil
        }
        return calendar.startOfDay(for: parsed)
    }

    private func formatDate(_ date: Date, calendar: Calendar) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = calendar.timeZone
        return fmt.string(from: date)
    }

    static func conditionLabel(_ code: String, zh: Bool) -> String {
        guard zh else { return code }
        switch code {
        case "clear": return "晴"
        case "partly": return "多云"
        case "cloud": return "阴"
        case "fog": return "雾"
        case "drizzle": return "小雨"
        case "ice": return "雨夹雪"
        case "rain": return "雨"
        case "snow": return "雪"
        case "storm": return "雷暴"
        default: return "未知"
        }
    }
}

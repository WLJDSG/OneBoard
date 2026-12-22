import Combine
import Foundation

@_silgen_name("ob_calendar_holiday_revision")
private func validatedRevision(_ data: UnsafePointer<UInt8>?, _ size: Int, _ year: UInt16) -> UInt32

struct HolidayYear: Decodable, Sendable {
    struct Day: Decodable, Sendable {
        let type: String
        let name: String
        var work: Bool { type == "makeupWorkday" }
    }
    let revision: UInt32
    let days: [String: Day]

    static func decode(_ data: Data?, year: Int) -> HolidayYear? {
        guard let data, let expected = UInt16(exactly: year) else { return nil }
        let revision = data.withUnsafeBytes { validatedRevision($0.bindMemory(to: UInt8.self).baseAddress, data.count, expected) }
        guard revision > 0, let result = try? JSONDecoder().decode(Self.self, from: data),
              result.revision == revision else { return nil }
        return result
    }

    func day(year: Int, month: Int, day: Int) -> Day? {
        days[String(format: "%04d-%02d-%02d", year, month, day)]
    }
}

private final class HolidayRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

actor HolidayRepository {
    private struct Cache: Codable {
        var checked: Date?
        var etag: String?
        var data: Data?
    }
    private let directory: URL
    private let bundled: URL?
    private let session: URLSession
    private static let base = URL(string: "https://raw.githubusercontent.com/WLJDSG/OneBoard/main/calendar-holidays/cn/v1/")!
    private static let limit = 65_536

    init(directory: URL, bundled: URL?, configuration: URLSessionConfiguration = .ephemeral) {
        self.directory = directory
        self.bundled = bundled
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 15
        session = URLSession(configuration: configuration, delegate: HolidayRedirectPolicy(), delegateQueue: nil)
    }

    private func read(_ url: URL?, limit: Int) -> Data? {
        guard let url, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...limit).contains(size) else { return nil }
        return try? Data(contentsOf: url)
    }

    func refresh(_ year: Int, now: Date, publish: @MainActor @Sendable (HolidayYear) -> Void) async {
        let file = directory.appendingPathComponent("\(year).plist")
        var cache = read(file, limit: Self.limit + 4096).flatMap { try? PropertyListDecoder().decode(Cache.self, from: $0) } ?? Cache()
        let builtIn = HolidayYear.decode(read(bundled?.appendingPathComponent("\(year).json"), limit: Self.limit), year: year)
        let saved = HolidayYear.decode(cache.data, year: year)
        if cache.data != nil && saved == nil { cache = Cache() }
        let local = [builtIn, saved].compactMap { $0 }.max { $0.revision < $1.revision }
        if let local { await publish(local) }
        if let checked = cache.checked, (0..<86400).contains(now.timeIntervalSince(checked)) { return }
        guard !Task.isCancelled else { return }
        cache.checked = now
        func persist() {
            guard !Task.isCancelled else { return }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try PropertyListEncoder().encode(cache).write(to: file, options: .atomic)
            } catch {
                // A read-only cache must not prevent this session from using verified data.
            }
        }
        persist()
        let url = Self.base.appendingPathComponent("\(year).json")
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        if let etag = cache.etag, saved != nil, saved?.revision == local?.revision,
           etag.utf8.count <= 256, !etag.contains(where: { $0.isNewline }) {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse, http.url == url, http.statusCode == 200,
                  http.expectedContentLength <= Self.limit else { return }
            var data = Data()
            for try await byte in bytes {
                guard data.count < Self.limit, !Task.isCancelled else { return }
                data.append(byte)
            }
            guard !Task.isCancelled, let update = HolidayYear.decode(data, year: year),
                  update.revision > (local?.revision ?? 0) else { return }
            cache.data = data
            cache.etag = http.value(forHTTPHeaderField: "ETag").flatMap { $0.utf8.count <= 256 ? $0 : nil }
            persist()
            await publish(update)
        } catch {
            // Offline, timeout or cancellation. Keep the last verified year.
        }
    }
}

@MainActor
final class HolidayStore: NSObject, ObservableObject {
    static let shared = HolidayStore(repository: HolidayRepository(
        directory: URL.applicationSupportDirectory.appendingPathComponent("OneBoard/Calendar/Holidays/cn/v1"),
        bundled: Bundle(for: HolidayStore.self).resourceURL?.appendingPathComponent("Holidays")))
    @Published private(set) var years: [Int: HolidayYear] = [:]
    private let repository: HolidayRepository
    private let resources = ResourceManager(taskScheduler: .init(capacity: 4))
    private var jobs: [Int: Task<Void, Never>] = [:]
    private var wanted = Set<Int>()
    private var waiting = Set<Int>()
    private var generation = 0

    init(repository: HolidayRepository) { self.repository = repository }

    func refresh(month: Date, calendar: Calendar, now: Date = Date()) {
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        let current = civil.component(.year, from: now)
        let visible = CalendarGrid(calendar: civil, weekStart: calendar.firstWeekday == 1 ? .sunday : .monday)
            .days(containing: month).map { civil.component(.year, from: $0.date) }
        wanted = Set((visible + [current, current + 1]).filter { (1901...2100).contains($0) })
        if !Set(years.keys).isSubset(of: wanted) { years = years.filter { wanted.contains($0.key) } }
        waiting = wanted.subtracting(jobs.keys)
        startPending(now: now)
    }

    private func startPending(now: Date) {
        while let year = waiting.min(), resources.taskScheduler.tryEnqueue(taskId: String(year)) {
            waiting.remove(year)
            let session = generation
            jobs[year] = Task(priority: .utility) { [weak self, repository] in
                await repository.refresh(year, now: now) { [weak self] update in
                    guard let self, session == self.generation, self.wanted.contains(year),
                          update.revision > (self.years[year]?.revision ?? 0) else { return }
                    self.years[year] = update
                }
                guard let self, session == self.generation else { return }
                self.jobs[year] = nil
                _ = self.resources.taskScheduler.dequeue()
                self.startPending(now: now)
            }
        }
    }

    func stop() {
        generation += 1
        for task in jobs.values {
            task.cancel()
            _ = resources.taskScheduler.dequeue()
        }
        jobs.removeAll()
        waiting.removeAll()
        wanted.removeAll()
        years.removeAll()
    }
}

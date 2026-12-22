import Foundation
import LunarSwift

struct ChineseCalendarInfo: Sendable {
    let lunar: String
    let festival: String?
    let term: String?
    private let fallback: HolidayYear.Day?
    private let year: Int
    private let month: Int
    private let day: Int

    struct Display {
        let lunar: String
        let festival: String?
        let term: String?
        let work: Bool?
    }

    func display(using years: [Int: HolidayYear]) -> Display {
        let mark: HolidayYear.Day?
        if let snapshot = years[year] {
            mark = snapshot.day(year: year, month: month, day: day)
        } else {
            mark = fallback
        }
        return Display(lunar: lunar, festival: mark?.work == false ? mark?.name : festival,
                       term: term, work: mark?.work)
    }

    private struct CacheKey: Hashable {
        let lang: String
        let year: Int
        let month: Int
        let day: Int
    }

    private static let cacheLock = NSLock()
    private nonisolated(unsafe) static var cache: [CacheKey: ChineseCalendarInfo] = [:]

    static func cached(for date: Date, calendar: Calendar = .current) -> ChineseCalendarInfo {
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        let c = civil.dateComponents([.year, .month, .day], from: date)
        let key = CacheKey(lang: L10n.language, year: c.year ?? 0, month: c.month ?? 0, day: c.day ?? 0)
        cacheLock.lock()
        if let hit = cache[key] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()

        let computed = ChineseCalendarInfo(date: date, calendar: civil)
        cacheLock.lock()
        if cache.count > 2048 { cache.removeAll(keepingCapacity: true) }
        cache[key] = computed
        cacheLock.unlock()
        return computed
    }

    private init(date: Date, calendar: Calendar) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let solar = Solar(year: c.year!, month: c.month!, day: c.day!)
        let value = solar.lunar
        lunar = value.day == 1 ? value.monthInChinese + L10n.tr("月") : value.dayInChinese
        term = value.jieQi.isEmpty ? nil : value.jieQi
        let holiday = HolidayUtil.getHolidayByYmd(year: c.year!, month: c.month!, day: c.day!)
        year = c.year!
        month = c.month!
        day = c.day!
        fallback = holiday.map { .init(type: $0.work ? "makeupWorkday" : "dayOff", name: $0.name) }
        festival = (solar.festivals + value.festivals).first
    }
}

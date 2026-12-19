import SwiftUI
import LunarSwift
import UserNotifications

struct ChineseCalendarInfo: Sendable {
    let lunar: String
    let festival: String?
    let term: String?
    let work: Bool?

    private struct CacheKey: Hashable {
        let lang: String
        let year: Int
        let month: Int
        let day: Int
    }

    private static let cacheLock = NSLock()
    private nonisolated(unsafe) static var cache: [CacheKey: ChineseCalendarInfo] = [:]

    static func cached(for date: Date, calendar: Calendar = .current) -> ChineseCalendarInfo {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let key = CacheKey(lang: L10n.language, year: c.year ?? 0, month: c.month ?? 0, day: c.day ?? 0)
        cacheLock.lock()
        if let hit = cache[key] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()

        let computed = ChineseCalendarInfo(date: date, calendar: calendar)
        cacheLock.lock()
        if cache.count > 2048 { cache.removeAll(keepingCapacity: true) }
        cache[key] = computed
        cacheLock.unlock()
        return computed
    }

    init(date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let solar = Solar(year: c.year!, month: c.month!, day: c.day!)
        let value = solar.lunar
        lunar = value.day == 1 ? value.monthInChinese + L10n.tr("月") : value.dayInChinese
        term = value.jieQi.isEmpty ? nil : value.jieQi
        let holiday = HolidayUtil.getHolidayByYmd(year: c.year!, month: c.month!, day: c.day!)
        work = holiday?.work
        festival = holiday?.work == false ? holiday?.name : (solar.festivals + value.festivals).first
    }
}

private enum ScheduleComposeKind {
    case event
    case todo
}

@MainActor
private final class CalendarVerticalScrollDriver: ObservableObject {
    @Published var offsetY: CGFloat = 0
}

private struct CalendarVerticalMonthViewport<PageContent: View>: View {
    @ObservedObject var driver: CalendarVerticalScrollDriver
    let pageHeight: CGFloat
    let width: CGFloat
    let prevPage: PageContent
    let currentPage: PageContent
    let nextPage: PageContent

    var body: some View {
        ZStack(alignment: .top) {
            prevPage
                .offset(y: -pageHeight + driver.offsetY)
            currentPage
                .offset(y: driver.offsetY)
            nextPage
                .offset(y: pageHeight + driver.offsetY)
        }
        .frame(width: width, height: pageHeight, alignment: .top)
    }
}

struct CalendarPanelView: View {
    @AppStorage(Constants.UserDefaultsKeys.calendarWeekStart) private var weekStartRaw = CalendarWeekStart.monday.rawValue
    @AppStorage("calendar.countdowns") private var countdownData = Data()
    @StateObject private var weather = CalendarWeather()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var month = Date()
    @State private var selected = Date()
    @State private var composeKind: ScheduleComposeKind = .todo
    @State private var scrollDriver = CalendarVerticalScrollDriver()
    @State private var monthViewportHeight: CGFloat = 372
    @State private var isAnimatingMonthSlide = false
    @State private var deletingSystemEvent: AppleCalendarEventItem?
    @State private var selectedGroupKey: String? = nil
    @ObservedObject private var card = CalendarPanelWindowManager.shared.card
    @State private var adding = false
    @State private var title = ""
    @State private var newDate = Date()
    @State private var hasDueDate = false
    @State private var newPriority: Priority = .medium
    @State private var hasReminderTime = true
    @State private var newRecurrence: CalendarRecurrence = .none
    @State private var selectedNewListID = ""
    @ObservedObject private var todos: TodoListViewModel
    @ObservedObject private var appleCalendar = AppleCalendarSyncService.shared
    @ObservedObject private var pluginRegistry = FeaturePluginRegistry.shared
    init(todos: TodoListViewModel? = nil, showsTodos: Bool = false) {
        self.todos = todos ?? .shared
        let todoAvailable = FeaturePluginRegistry.shared.isCapabilityAvailable(.todoQuery)
        _composeKind = State(initialValue: (showsTodos && todoAvailable) ? .todo : .event)
    }
    private var todoCapabilityAvailable: Bool { pluginRegistry.isCapabilityAvailable(.todoQuery) }
    private var grid: CalendarGrid { CalendarGrid(weekStart: CalendarWeekStart(rawValue: weekStartRaw) ?? .monday) }
    private var countdowns: [CalendarCountdown] { (try? JSONDecoder().decode([CalendarCountdown].self, from: countdownData)) ?? [] }
    private let blue = FeaturePalette.accent

    var body: some View {
        let fullSnapshot = CalendarTodoSnapshot(items: todos.calendarItems, calendar: grid.calendar)
        let dayItems = fullSnapshot.items(on: selected)
        let groups = TodoListGroupSummary.extract(from: dayItems + fullSnapshot.unscheduled)
        let activeGroupKey = groups.contains(where: { $0.key == selectedGroupKey }) ? selectedGroupKey : nil
        let prevMonth = grid.calendar.date(byAdding: .month, value: -1, to: month) ?? month
        let nextMonth = grid.calendar.date(byAdding: .month, value: 1, to: month) ?? month
        HStack(spacing: 0) {
            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    HStack(spacing: 14) {
                        FeaturePanelIconButton(icon: "chevron.left", title: L10n.tr("上个月")) { move(-1) }
                        Text(month, format: .dateTime.year().month(.twoDigits)).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                        FeaturePanelIconButton(icon: "chevron.right", title: L10n.tr("下个月")) { move(1) }
                    }
                    Button {
                        scrollDriver.offsetY = 0
                        withAnimation(.easeInOut(duration: 0.2)) { month = Date(); selected = Date() }
                    } label: { Label(L10n.tr("今天"), systemImage: "calendar.badge.clock") }.buttonStyle(SettingsActionStyle())
                    Spacer(minLength: 0)
                    CalendarClock().font(.system(size: 12, weight: .medium))
                }.frame(height: 44)
                HStack {
                    Text(L10n.language == "en" ? "Wk" : L10n.tr("周")).frame(width: 22)
                    ForEach(Array(grid.weekdaySymbols(locale: Locale(identifier: L10n.language)).enumerated()), id: \.offset) { _, value in
                        Text(value).frame(maxWidth: .infinity)
                    }
                }.font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).frame(height: 30)
                Divider()
                GeometryReader { geometry in
                    let pageHeight = max(1, geometry.size.height)
                    CalendarVerticalMonthViewport(
                        driver: scrollDriver,
                        pageHeight: pageHeight,
                        width: geometry.size.width,
                        prevPage: monthGridPage(for: prevMonth, snapshot: fullSnapshot, size: geometry.size).drawingGroup(opaque: false),
                        currentPage: monthGridPage(for: month, snapshot: fullSnapshot, size: geometry.size).drawingGroup(opaque: false),
                        nextPage: monthGridPage(for: nextMonth, snapshot: fullSnapshot, size: geometry.size).drawingGroup(opaque: false)
                    )
                    .onAppear { monthViewportHeight = pageHeight }
                    .onChange(of: geometry.size.height) { _, newHeight in
                        monthViewportHeight = max(1, newHeight)
                    }
                }
                .clipped()
            }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 14).frame(minWidth: 530, maxWidth: .infinity)
                .background(
                    CalendarMonthScrollView(
                        onMove: move,
                        onDragChanged: { offset in
                            isAnimatingMonthSlide = false
                            scrollDriver.offsetY = offset
                        },
                        onDragEnded: { offset in
                            let threshold = max(44, monthViewportHeight * 0.14)
                            if offset <= -threshold {
                                animateVerticalSlide(direction: 1)
                            } else if offset >= threshold {
                                animateVerticalSlide(direction: -1)
                            } else {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                                    scrollDriver.offsetY = 0
                                }
                            }
                        }
                    )
                )
            Divider().padding(.vertical, 16)
            CalendarSidebar { choosing, expanded, position in
                sidebar(snapshot: fullSnapshot, groups: groups, activeGroupKey: activeGroupKey,
                        choosingCity: choosing, weatherExpanded: expanded, agendaPosition: position)
            }
            .frame(width: 320).padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 14)
        }
        .alert(L10n.tr("删除日程？"), isPresented: Binding(
            get: { deletingSystemEvent != nil },
            set: { if !$0 { deletingSystemEvent = nil } }
        ), presenting: deletingSystemEvent) { event in
            Button(L10n.tr("取消"), role: .cancel) { deletingSystemEvent = nil }
            Button(L10n.tr("删除"), role: .destructive) {
                deleteSystemEvent(event)
            }
        } message: { event in
            Text(event.isRecurring ? L10n.tr("将删除这个重复日程及后续发生。") : L10n.tr("将删除这个日程。"))
        }
        .featurePanelStyle()
        .task(id: weather.revision) { await weather.refreshWhileVisible() }
        .onChange(of: weather.locating) { _, active in card.setEditing(active) }
        .onDisappear { weather.stop(); card.setEditing(false) }
        .onAppear { appleCalendar.loadMonth(containing: month, calendar: grid.calendar) }
        .onChange(of: month) { _, newMonth in appleCalendar.loadMonth(containing: newMonth, calendar: grid.calendar) }
        .onChange(of: todos.manualAddRequestID) { _, _ in
            beginAdding(kind: .todo)
        }
        .sheet(isPresented: $adding) {
            let reminderLists = AppleRemindersSyncService.shared.isEnabled ? AppleRemindersSyncService.shared.availableLists() : []
            CalendarQuickAddSheet(
                isTodo: Binding(get: { composeKind == .todo }, set: { composeKind = $0 ? .todo : .event }),
                title: $title,
                date: $newDate,
                hasDueDate: $hasDueDate,
                hasReminderTime: $hasReminderTime,
                recurrence: $newRecurrence,
                priority: $newPriority,
                selectedListID: $selectedNewListID,
                reminderLists: reminderLists,
                onCancel: { adding = false },
                onSubmit: {
                    submitQuickAdd(reminderLists: reminderLists)
                }
            )
        }
    }

    private func dayCell(_ day: CalendarDay, count: Int) -> some View {
        let info = ChineseCalendarInfo.cached(for: day.date, calendar: grid.calendar)
        let active = grid.calendar.isDate(selected, inSameDayAs: day.date)
        let forecast = weather.day(day.date)
        let pending = weather.showsPlaceholder(on: day.date)
        let dayEvents = deduplicatedSystemEvents(appleCalendar.events(on: day.date, calendar: grid.calendar))
        return Button {
            selected = day.date
            if !day.isInDisplayedMonth {
                move(day.date > month ? 1 : -1)
            }
        } label: {
            VStack(spacing: 1) {
                Text("\(day.day)").font(.system(size: forecast == nil && !pending ? 23 : 18, weight: day.isInDisplayedMonth ? .semibold : .regular))
                    .overlay(alignment: .topTrailing) {
                        if let work = info.work {
                            Text(L10n.language == "en" ? (work ? "W" : "R") : (work ? L10n.tr("班") : L10n.tr("休"))).font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 14, height: 14).fixedSize()
                                .help(work ? L10n.tr("班") : L10n.tr("休"))
                                .background(work ? Color.orange : Color.green, in: Circle()).offset(x: 14, y: -3)
                        }
                    }
                Text(L10n.tr(info.festival ?? info.term ?? (L10n.language == "en" ? CalendarLunar.label(day.date) : info.lunar)))
                    .font(.system(size: 10.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(info.festival != nil ? Color(nsColor: .systemOrange) : info.term != nil ? blue : .secondary)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(info.festival != nil ? Color.orange.opacity(0.07) : info.term != nil ? blue.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 5))
                if let forecast {
                    CalendarWeatherBadge(day: forecast).frame(height: 13)
                } else if pending {
                    Capsule().fill(.secondary.opacity(0.18)).frame(width: 46, height: 7)
                        .frame(height: 13).accessibilityHidden(true)
                }
                HStack(spacing: 3) {
                    ForEach(Array(dayEvents.prefix(3))) { event in
                        Circle()
                            .fill(event.isBirthday ? Color.pink : event.accentColor)
                            .frame(width: 4, height: 4)
                    }
                }
                .frame(height: 5)
                .padding(.top, 1)
            }
            .padding(.top, 3)
            .foregroundStyle(day.isToday ? blue : day.isInDisplayedMonth ? .primary : .secondary)
            .frame(maxWidth: .infinity).frame(height: 62)
            .background {
                if active { RoundedRectangle(cornerRadius: 12).fill(blue.opacity(day.isToday ? 0.22 : 0.14)) }
                else if day.isToday { Circle().fill(blue.opacity(0.1)).frame(width: 62, height: 62) }
            }
            .overlay {
                if active { RoundedRectangle(cornerRadius: 12).stroke(blue, lineWidth: 2) }
                else if day.isToday { Circle().stroke(blue.opacity(0.4)).frame(width: 62, height: 62) }
            }
            .overlay(alignment: .topLeading) {
                if todoCapabilityAvailable {
                    CalendarTodoBadge(count: count).padding(.leading, 4).padding(.top, 2)
                }
            }
        }.buttonStyle(.plain).help(count > 0 ? L10n.format("%@ 项未完成待办", String(describing: count)) : "")
    }

    // Keep transient sidebar updates independent of the three month grids.
    private struct CalendarSidebar<Content: View>: View {
        @State private var weatherExpanded = false
        @State private var choosingCity = false
        @State private var agendaPosition = ScrollPosition(edge: .top)
        let content: (Binding<Bool>, Binding<Bool>, Binding<ScrollPosition>) -> Content

        var body: some View {
            content($choosingCity, $weatherExpanded, $agendaPosition)
        }
    }

    private func sidebar(
        snapshot: CalendarTodoSnapshot, groups: [TodoListGroupSummary], activeGroupKey: String?,
        choosingCity: Binding<Bool>, weatherExpanded: Binding<Bool>, agendaPosition: Binding<ScrollPosition>
    ) -> some View {
        let forecast = weather.day(selected)
        let allItems = todos.calendarItems
        let dayItems = filtered(snapshot.items(on: selected), groupKey: activeGroupKey)
        let unscheduledItems = filtered(snapshot.unscheduled, groupKey: activeGroupKey)
        let dayEvents = deduplicatedSystemEvents(appleCalendar.events(on: selected, calendar: grid.calendar))
        let dayCountdowns = events(on: selected).filter { event in
            !dayEvents.contains { system in
                grid.calendar.isDate(system.startDate, inSameDayAs: event.date)
                    && normalizedEventTitle(system.title).contains(normalizedEventTitle(event.title))
            }
        }
        let todayDue = allItems.filter { $0.dueDate.map { grid.calendar.isDateInToday($0) } ?? false }.count
        let overdue = allItems.filter(\.isOverdue).count

        return VStack(spacing: 7) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(selected, format: .dateTime.month().day()).font(.system(size: 16, weight: .semibold))
                    Text(selected, format: .dateTime.weekday(.wide)).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                CalendarPlacesMenu(weather: weather, adding: choosingCity)
                FeaturePanelIconButton(icon: card.pinned ? "pin.fill" : "pin", title: card.pinned ? L10n.tr("取消置顶") : L10n.tr("置顶"), selected: card.pinned) { card.setPinned(!card.pinned) }
            }
            .frame(height: 44)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    CalendarWeatherPlaces(weather: weather, adding: choosingCity)
                    ZStack(alignment: .top) {
                        if choosingCity.wrappedValue {
                            CalendarCityPicker(weather: weather, adding: choosingCity)
                                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6)))
                        } else {
                            VStack(spacing: 7) {
                                if let forecast, let city = weather.city {
                                    CalendarWeatherCard(city: city, automatic: weather.automatic, day: forecast, expanded: weatherExpanded)
                                } else if let reason = weather.locationError {
                                    HStack {
                                        Text(reason == .denied ? L10n.tr("请在系统设置中允许定位") : L10n.tr("无法定位，请重试或手动选择城市"))
                                            .foregroundStyle(.secondary).font(.caption)
                                        if reason == .denied {
                                            Button(L10n.tr("前往设置")) { PluginHostBridge.openPermissionSettings("location") }
                                        } else {
                                            Button(L10n.tr("重试")) { weather.retry() }
                                        }
                                    }
                                } else if weather.failed {
                                    HStack {
                                        Text(L10n.tr("天气更新失败")).foregroundStyle(.secondary)
                                        Button(L10n.tr("重试")) { weather.retry() }
                                    }
                                } else if weather.showsPlaceholder(on: selected) {
                                    CalendarWeatherSkeleton()
                                }
                                if todoCapabilityAvailable {
                                    HStack(spacing: 8) {
                                        metricTile(L10n.tr("今天到期"), value: todayDue, color: FeaturePalette.accent)
                                        metricTile(L10n.tr("已逾期"), value: overdue, color: .orange)
                                        metricTile(L10n.tr("未安排"), value: snapshot.unscheduled.count, color: FeaturePalette.secondary)
                                    }
                                }
                            }
                            .transition(.opacity)
                        }
                    }
                    Divider()
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if dayEvents.isEmpty && dayCountdowns.isEmpty {
                            HStack {
                                Text(L10n.tr("日程")).font(.system(size: 12, weight: .semibold))
                                Text(L10n.tr("暂无内容")).font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 30)
                        } else {
                            HStack(spacing: 6) {
                                Text(L10n.tr("日程")).font(.system(size: 12, weight: .semibold))
                                Text("\(dayEvents.count + dayCountdowns.count)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                                Spacer()
                            }
                            if !dayEvents.isEmpty {
                                systemCalendarSection(events: dayEvents)
                            }
                            countdownSection(dayCountdowns)
                            if todoCapabilityAvailable {
                                Divider().padding(.vertical, 2)
                            }
                        }

                        if todoCapabilityAvailable {
                            HStack(spacing: 6) {
                                Text(L10n.tr("待办")).font(.system(size: 12, weight: .semibold))
                                Text("\(dayItems.count + unscheduledItems.count)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                                Spacer()
                                if !unscheduledItems.isEmpty {
                                    Text(L10n.format("未安排 %@", String(unscheduledItems.count))).font(.system(size: 10.5)).foregroundStyle(.secondary)
                                }
                            }
                            if groups.count >= 2 {
                                TodoGroupFilterBar(groups: groups, selectedGroupKey: $selectedGroupKey)
                            }
                            if dayItems.isEmpty && unscheduledItems.isEmpty {
                                Text(L10n.tr("暂时没有待办")).font(.caption).foregroundStyle(.secondary)
                            }
                            if !dayItems.isEmpty {
                                todoSection(title: L10n.tr("当天到期"), items: dayItems, empty: "")
                            }
                            if !unscheduledItems.isEmpty {
                                todoSection(title: L10n.tr("未安排"), items: unscheduledItems, empty: "")
                            }
                        }
                    }
                    .padding(.trailing, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollPosition(agendaPosition)
            .scrollIndicators(.never)
            .hideAppKitScrollIndicators()
            .onChange(of: choosingCity.wrappedValue) { _, _ in agendaPosition.wrappedValue.scrollTo(edge: .top) }
            .onChange(of: selected) { _, _ in agendaPosition.wrappedValue.scrollTo(edge: .top) }
            .onChange(of: weather.selection) { _, _ in agendaPosition.wrappedValue.scrollTo(edge: .top) }

            if !choosingCity.wrappedValue {
                Button {
                    beginAdding(kind: composeKind)
                    if let activeGroupKey, activeGroupKey.hasPrefix("list:") {
                        selectedNewListID = String(activeGroupKey.dropFirst(5))
                    }
                } label: {
                    Label(composeKind == .todo ? L10n.tr("添加待办") : L10n.tr("添加日程"), systemImage: "plus.circle.fill")
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
        .onChange(of: forecast?.date) { _, date in
            if date == nil { weatherExpanded.wrappedValue = false }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: choosingCity.wrappedValue)
    }

    private func metricTile(_ title: String, value: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").font(.system(size: 16, weight: .semibold)).monospacedDigit().foregroundStyle(color)
            Text(title).font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(FeaturePalette.border))
    }

    private func countdownSection(_ items: [Event]) -> some View {
        ForEach(items) { event in
            HStack(spacing: 8) {
                Image(systemName: event.kind == L10n.tr("24 节气") ? "leaf.fill" : event.kind == L10n.tr("生日") ? "birthday.cake.fill" : "calendar")
                    .foregroundStyle(event.kind == L10n.tr("24 节气") ? blue : event.kind == L10n.tr("生日") ? .pink : .green)
                    .frame(width: 30, height: 32)
                    .background((event.kind == L10n.tr("生日") ? Color.pink : blue).opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    Text(event.kind).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                Spacer()
                let remaining = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: event.date).day ?? 0
                Text(remaining == 0 ? L10n.tr("今天") : L10n.format(remaining < 0 ? "%@ 天前" : "%@ 天后", String(abs(remaining))))
                    .foregroundStyle(event.kind == L10n.tr("生日") ? .pink : blue)
                    .font(.system(size: 11, weight: .medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .featureCardStyle()
            .contextMenu {
                if let id = event.customID, let target = countdowns.first(where: { $0.id == id }) {
                    Button(L10n.tr("删除"), role: .destructive) {
                        appleCalendar.deleteEvent(
                            identifier: target.calendarEventIdentifier,
                            deleteSeries: target.recurrence != nil && target.recurrence != CalendarRecurrence.none
                        )
                        CalendarCountdownReminderScheduler.cancel(id: id)
                        save(countdowns.filter { $0.id != id })
                    }
                }
            }
        }
    }

    private func beginAdding(kind: ScheduleComposeKind) {
        composeKind = kind
        newDate = grid.calendar.date(bySettingHour: 9, minute: 0, second: 0, of: selected) ?? selected
        hasDueDate = kind == .todo
        newPriority = .medium
        hasReminderTime = true
        newRecurrence = .none
        selectedNewListID = AppleRemindersSyncService.shared.defaultListID ?? ""
        adding = true
    }

    private func deduplicatedSystemEvents(_ items: [AppleCalendarEventItem]) -> [AppleCalendarEventItem] {
        var seen = Set<String>()
        return items.filter { event in
            let key = normalizedEventTitle(event.title) + "|" + "\(event.startDate.timeIntervalSince1970)" + "|\(event.isAllDay)"
            return seen.insert(key).inserted
        }
    }

    private func normalizedEventTitle(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
            .replacingOccurrences(of: "(休)", with: "")
            .replacingOccurrences(of: "(班)", with: "")
            .replacingOccurrences(of: "节", with: "")
            .lowercased()
    }

    private func filtered(_ items: [TodoItem], groupKey: String?) -> [TodoItem] {
        guard let groupKey else { return items }
        return items.filter { $0.groupKey == groupKey }
    }

    private func events(on date: Date) -> [Event] {
        allCountdownEvents.filter { grid.calendar.isDate($0.date, inSameDayAs: date) }
    }

    private func unreadCountBadge(_ count: Int, selected: Bool) -> some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: 10, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(selected ? SettingsPalette.onAccent : .primary)
            .padding(.horizontal, 5.5)
            .frame(minWidth: 18, minHeight: 17)
            .background(
                selected ? SettingsPalette.accent : Color.primary.opacity(0.09),
                in: Capsule()
            )
    }

    private func todoSection(title: String, dotColor: Color? = nil, items: [TodoItem], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if let dotColor {
                    Circle().fill(dotColor).frame(width: 7, height: 7)
                }
                Text(title).font(.system(size: 12, weight: .semibold))
                Spacer()
                CalendarTodoBadge(count: items.count)
                if items.isEmpty { Text("0").font(.caption).foregroundStyle(.secondary) }
            }.padding(.top, 4)
            if items.isEmpty { Text(empty).font(.system(size: 11)).foregroundStyle(.secondary).padding(.vertical, 12) }
            ForEach(items) { item in
                TodoRowView(item: item,
                    isFadingOut: todos.fadingOutIds.contains(item.id ?? 0),
                    isCompleting: todos.fadingOutIds.contains(item.id ?? 0),
                    onToggleComplete: { todos.toggleComplete(item) },
                    onDelete: { todos.delete(item) },
                    onPriorityChange: { todos.setPriority(item, priority: $0) },
                    onDueDateChange: { todos.setDueDate(item, dueDate: $0) },
                    onEditingChange: { card.setEditing($0) })
            }
        }
    }

    private func systemCalendarSection(events: [AppleCalendarEventItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.tr("系统日历")).font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(events.count)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }.padding(.top, 8)
            ForEach(events) { event in
                HStack(spacing: 8) {
                    if event.isBirthday {
                        Image(systemName: "birthday.cake.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.pink)
                    } else {
                        Circle().fill(event.accentColor).frame(width: 7, height: 7)
                    }
                    Text(event.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Spacer()
                    if event.isBirthday {
                        Text(L10n.tr("生日")).font(.caption).foregroundStyle(.pink)
                    } else if event.isAllDay {
                        Text(L10n.tr("全天")).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(event.startDate, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    if !event.isBirthday {
                        Menu {
                            Button(L10n.tr("删除日程"), role: .destructive) { deletingSystemEvent = event }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 20, height: 20)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .accessibilityLabel(L10n.tr("更多操作"))
                    }
                }.padding(.horizontal, 10).padding(.vertical, 8).featureCardStyle()
            }
        }
    }

    private struct Event: Identifiable {
        let title: String; let date: Date; let kind: String; var customID: UUID? = nil; var priority: Priority? = nil; var reminderDate: Date? = nil
        var id: String { customID?.uuidString ?? "\(date.timeIntervalSince1970)-\(kind)-\(title)" }
    }
    private var allCountdownEvents: [Event] {
        var result = countdowns.map {
            Event(title: $0.title, date: Calendar.current.startOfDay(for: $0.date), kind: L10n.tr("自定义"), customID: $0.id, priority: $0.priority, reminderDate: $0.reminderDate)
        }
        var previousHoliday: String?
        let today = Calendar.current.startOfDay(for: Date())
        for offset in 0..<65 {
            let date = Calendar.current.date(byAdding: .day, value: offset, to: today)!
            let info = ChineseCalendarInfo.cached(for: date)
            if let term = info.term { result.append(Event(title: term, date: date, kind: L10n.tr("24 节气"))) }
            if let festival = info.festival, festival != previousHoliday {
                result.append(Event(title: festival, date: date, kind: L10n.tr("节假日")))
            }
            previousHoliday = info.festival
        }
        return result.sorted { $0.date < $1.date }
    }
    private func monthGridPage(for targetMonth: Date, snapshot: CalendarTodoSnapshot, size: CGSize) -> some View {
        let days = grid.days(containing: targetMonth)
        return VStack(spacing: 0) {
            ForEach(0..<6, id: \.self) { row in
                HStack(spacing: 3) {
                    Text("\(grid.calendar.component(.weekOfYear, from: days[row * 7].date))")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).frame(width: 22)
                    ForEach(Array(days[(row * 7)..<(row * 7 + 7)])) { day in
                        dayCell(day, count: snapshot.items(on: day.date).count).frame(maxWidth: .infinity)
                    }
                }.frame(height: size.height / 6)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func move(_ offset: Int) {
        guard offset != 0 else { return }
        animateVerticalSlide(direction: offset > 0 ? 1 : -1)
    }

    private func animateVerticalSlide(direction: Int) {
        let first = grid.calendar.dateInterval(of: .month, for: month)?.start ?? month
        let targetMonth = grid.calendar.date(byAdding: .month, value: direction, to: first) ?? month
        let targetOffset = direction > 0 ? -monthViewportHeight : monthViewportHeight
        isAnimatingMonthSlide = true
        withAnimation(.spring(response: 0.25, dampingFraction: 0.90)) {
            scrollDriver.offsetY = targetOffset
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 230_000_000)
            guard isAnimatingMonthSlide else { return }
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                month = targetMonth
                scrollDriver.offsetY = 0
                isAnimatingMonthSlide = false
            }
        }
    }
    private func submitQuickAdd(reminderLists: [AppleReminderListInfo]) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if composeKind == .event {
            let reminderDate = hasReminderTime ? newDate : nil
            let eventID = appleCalendar.createAllDayEvent(title: trimmed, date: newDate, reminderDate: reminderDate, recurrence: newRecurrence)
            let countdown = CalendarCountdown(
                title: trimmed,
                date: newDate,
                calendarEventIdentifier: eventID,
                priority: newPriority,
                reminderDate: reminderDate,
                recurrence: newRecurrence
            )
            CalendarCountdownReminderScheduler.schedule(countdown)
            save(countdowns + [countdown])
        } else {
            let chosenList = reminderLists.first(where: { $0.id == selectedNewListID })
            todos.addTodo(
                text: trimmed,
                priority: newPriority,
                dueDate: hasDueDate ? newDate : nil,
                listIdentifier: chosenList?.id,
                listName: chosenList?.title,
                listColorHex: chosenList?.colorHex
            )
        }
        title = ""
        adding = false
    }

    private func deleteSystemEvent(_ event: AppleCalendarEventItem) {
        for linked in countdowns where linked.calendarEventIdentifier == event.eventIdentifier {
            CalendarCountdownReminderScheduler.cancel(id: linked.id)
        }
        let remaining = countdowns.filter { $0.calendarEventIdentifier != event.eventIdentifier }
        if remaining.count != countdowns.count { save(remaining) }
        appleCalendar.deleteEvent(identifier: event.eventIdentifier, deleteSeries: event.isRecurring)
        deletingSystemEvent = nil
    }

    private func save(_ items: [CalendarCountdown]) {
        countdownData = (try? JSONEncoder().encode(items)) ?? Data()
        WidgetSnapshotPublisher.shared.publishSchedule(from: todos.calendarItems, immediate: true)
    }
}

private struct CalendarClock: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .trailing, spacing: 3) {
                Text(context.date, format: .dateTime.hour().minute().second()).monospacedDigit()
                Text(context.date, format: .dateTime.month().day().weekday()).foregroundStyle(.secondary)
            }
        }
    }
}

struct CalendarCountdown: Codable, Identifiable {
    var id = UUID()
    let title: String
    let date: Date
    var calendarEventIdentifier: String? = nil
    var priority: Priority? = nil
    var reminderDate: Date? = nil
    var recurrence: CalendarRecurrence? = nil
}

@MainActor
private enum CalendarCountdownReminderScheduler {
    private static func identifier(for id: UUID) -> String { "countdown.\(id.uuidString)" }

    static func schedule(_ countdown: CalendarCountdown) {
        guard Bundle.main.bundleURL.pathExtension == "app",
              let reminderDate = countdown.reminderDate,
              reminderDate > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = L10n.tr("倒数日提醒")
        content.body = countdown.title
        content.sound = .default
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminderDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(identifier: identifier(for: countdown.id), content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }

    static func cancel(id: UUID) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier(for: id)])
    }
}

private struct CalendarQuickAddSheet: View {
    @Binding var isTodo: Bool
    @Binding var title: String
    @Binding var date: Date
    @Binding var hasDueDate: Bool
    @Binding var hasReminderTime: Bool
    @Binding var recurrence: CalendarRecurrence
    @Binding var priority: Priority
    @Binding var selectedListID: String
    let reminderLists: [AppleReminderListInfo]
    let onCancel: () -> Void
    let onSubmit: () -> Void

    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(isTodo ? L10n.tr("添加待办") : L10n.tr("添加日程"))
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                if !isTodo || hasDueDate {
                    HStack(spacing: 4) {
                        Text(date, format: .dateTime.month().day().weekday(.abbreviated))
                        if isTodo || hasReminderTime {
                            Text(date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                                .monospacedDigit()
                        }
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(FeaturePalette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(FeaturePalette.accent.opacity(0.1), in: Capsule())
                }
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.05), in: Circle())
                }
                .buttonStyle(.plain)
            }

            SettingsSegmentedPicker(
                title: L10n.tr("类型"),
                selection: $isTodo,
                options: [
                    SettingsPickerOption(false, L10n.tr("日程")),
                    SettingsPickerOption(true, L10n.tr("待办")),
                ],
                compact: true
            )

            TextField(L10n.tr("名称"), text: $title)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($titleFocused)
                .onSubmit(onSubmit)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(FeaturePalette.border, lineWidth: 1)
                )

            HStack {
                Text(L10n.tr("优先级"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 3) {
                    ForEach(Priority.allCases, id: \.self) { level in
                        Button { priority = level } label: {
                            HStack(spacing: 4) {
                                Circle().fill(level.color).frame(width: 6, height: 6)
                                Text(level.displayName)
                                    .font(.system(size: 11.5, weight: priority == level ? .semibold : .medium))
                            }
                        }
                        .buttonStyle(FeatureSelectionStyle(selected: priority == level, horizontalPadding: 10))
                    }
                }
                .padding(3)
                .background(SettingsPalette.hover.opacity(0.65), in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius + 3, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius + 3, style: .continuous)
                        .strokeBorder(SettingsPalette.border, lineWidth: 1)
                )
            }

            if !isTodo {
                InlineCalendarDateTimePicker(date: $date, showsTime: false)
                SettingsDropdownPicker(
                    title: L10n.tr("重复"),
                    selection: $recurrence,
                    options: CalendarRecurrence.allCases.map { SettingsPickerOption($0, L10n.tr($0.title)) }
                )
                Toggle(L10n.tr("到期提醒"), isOn: $hasReminderTime)
                    .toggleStyle(SettingsToggleStyle())
                    .font(.system(size: 12, weight: .medium))
                if hasReminderTime {
                    InlineTimePickerRow(date: $date, label: L10n.tr("提示时间"))
                }
            } else {
                Toggle(L10n.tr("设置截止与提醒时间"), isOn: $hasDueDate)
                    .toggleStyle(SettingsToggleStyle())
                    .font(.system(size: 12, weight: .medium))
                if hasDueDate {
                    InlineCalendarDateTimePicker(date: $date, showsTime: true, timeLabel: L10n.tr("提示时间"))
                }
                if !reminderLists.isEmpty {
                    SettingsDropdownPicker(
                        title: L10n.tr("提醒列表"),
                        selection: $selectedListID,
                        options: [SettingsPickerOption("", L10n.tr("系统默认"))] + reminderLists.map { SettingsPickerOption($0.id, $0.title) }
                    )
                }
            }

            Divider().opacity(0.6)

            HStack {
                Spacer()
                Button(L10n.tr("取消"), action: onCancel)
                    .buttonStyle(SettingsActionStyle())
                Button(L10n.tr("添加"), action: onSubmit)
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 380)
        .background(SettingsBackdrop())
        .onAppear { titleFocused = true }
        .onChange(of: isTodo) { _, todo in
            hasDueDate = todo
            hasReminderTime = true
        }
    }
}

enum CalendarLunar {
    private static let chineseCalendar = Calendar(identifier: .chinese)

    static func label(_ date: Date) -> String {
        let components = chineseCalendar.dateComponents([.month, .day, .isLeapMonth], from: date)
        let day = components.day ?? 1
        let month = components.month ?? 1
        if components.isLeapMonth != true {
            if month == 1 && day == 1 { return L10n.tr("春节") }
            if month == 1 && day == 15 { return L10n.tr("元宵节") }
            if month == 5 && day == 5 { return L10n.tr("端午节") }
            if month == 8 && day == 15 { return L10n.tr("中秋节") }
        }
        if L10n.language == "en" { return "\(month)/\(day)" }
        if day == 1 {
            let months = [L10n.tr("正"), L10n.tr("二"), L10n.tr("三"), L10n.tr("四"), L10n.tr("五"), L10n.tr("六"), L10n.tr("七"), L10n.tr("八"), L10n.tr("九"), L10n.tr("十"), L10n.tr("冬"), L10n.tr("腊")]
            return (components.isLeapMonth == true ? L10n.tr("闰") : "") + months[max(0, min(11, month - 1))] + L10n.tr("月")
        }
        let numbers = [L10n.tr("一"), L10n.tr("二"), L10n.tr("三"), L10n.tr("四"), L10n.tr("五"), L10n.tr("六"), L10n.tr("七"), L10n.tr("八"), L10n.tr("九"), L10n.tr("十")]
        if day <= 10 { return L10n.tr("初") + numbers[day - 1] }
        if day < 20 { return L10n.tr("十") + numbers[day - 11] }
        if day == 20 { return L10n.tr("二十") }
        if day < 30 { return L10n.tr("廿") + numbers[day - 21] }
        return L10n.tr("三十")
    }
}

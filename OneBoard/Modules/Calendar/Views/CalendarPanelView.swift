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

struct CalendarPanelView: View {
    @AppStorage(Constants.UserDefaultsKeys.calendarWeekStart) private var weekStartRaw = CalendarWeekStart.monday.rawValue
    @AppStorage("calendar.countdowns") private var countdownData = Data()
    @State private var month = Date()
    @State private var selected = Date()
    @State private var tab = 0
    @State private var showUnscheduled = false
    @State private var filter = L10n.tr("全部")
    @State private var selectedGroupKey: String? = nil
    @ObservedObject private var card = CalendarPanelWindowManager.shared.card
    @State private var adding = false
    @State private var title = ""
    @State private var newDate = Date()
    @State private var hasDueDate = false
    @State private var newPriority: Priority = .medium
    @State private var hasReminderTime = true
    @State private var selectedNewListID = ""
    @ObservedObject private var todos: TodoListViewModel
    @ObservedObject private var appleCalendar = AppleCalendarSyncService.shared
    init(todos: TodoListViewModel = .shared, showsTodos: Bool = false) {
        self.todos = todos
        _tab = State(initialValue: showsTodos ? 1 : 0)
    }
    private var grid: CalendarGrid { CalendarGrid(weekStart: CalendarWeekStart(rawValue: weekStartRaw) ?? .monday) }
    private var countdowns: [CalendarCountdown] { (try? JSONDecoder().decode([CalendarCountdown].self, from: countdownData)) ?? [] }
    private let blue = FeaturePalette.accent

    var body: some View {
        let fullSnapshot = CalendarTodoSnapshot(items: todos.calendarItems, calendar: grid.calendar)
        let scopedItems: [TodoItem] = showUnscheduled
            ? fullSnapshot.unscheduled
            : fullSnapshot.items(on: selected)
        let scopedGroups = TodoListGroupSummary.extract(from: scopedItems)
        let activeGroupKey = scopedGroups.contains(where: { $0.key == selectedGroupKey }) ? selectedGroupKey : nil
        let visibleItems = activeGroupKey.map { key in todos.calendarItems.filter { $0.groupKey == key } } ?? todos.calendarItems
        let snapshot = CalendarTodoSnapshot(items: visibleItems, calendar: grid.calendar)
        let monthDays = grid.days(containing: month)
        HStack(spacing: 0) {
            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    HStack(spacing: 14) {
                        FeaturePanelIconButton(icon: "chevron.left", title: L10n.tr("上个月")) { move(-1) }
                        Text(month, format: .dateTime.year().month(.twoDigits)).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                        FeaturePanelIconButton(icon: "chevron.right", title: L10n.tr("下个月")) { move(1) }
                    }
                    Button { month = Date(); selected = Date() } label: { Label(L10n.tr("今天"), systemImage: "calendar.badge.clock") }.buttonStyle(SettingsActionStyle())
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
                    VStack(spacing: 0) {
                        ForEach(0..<6, id: \.self) { row in
                            HStack(spacing: 3) {
                                Text("\(grid.calendar.component(.weekOfYear, from: monthDays[row * 7].date))")
                                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).frame(width: 22)
                                ForEach(Array(monthDays[(row * 7)..<(row * 7 + 7)])) { day in
                                    dayCell(day, count: fullSnapshot.items(on: day.date).count).frame(maxWidth: .infinity)
                                }
                            }.frame(height: geometry.size.height / 6)
                        }
                    }
                }
                HStack {
                    Text(selected, format: .dateTime.year().month().day().weekday())
                    Text(CalendarLunar.label(selected))
                    Spacer()
                    if Calendar.current.component(.year, from: month) > 2026 { Text(L10n.tr("该年调休安排尚未发布")).foregroundStyle(.orange) }
                }.font(.system(size: 11)).foregroundStyle(.secondary)
            }.padding(20).frame(minWidth: 530, maxWidth: .infinity)
                .background(CalendarMonthScrollView(onMove: move))
            Divider().padding(.vertical, 16)
            sidebar(snapshot, fullSnapshot: fullSnapshot, groups: scopedGroups, activeGroupKey: activeGroupKey).frame(width: 300).padding(20)
        }
        .featurePanelStyle()
        .onAppear { appleCalendar.loadMonth(containing: month, calendar: grid.calendar) }
        .onChange(of: month) { _, newMonth in appleCalendar.loadMonth(containing: newMonth, calendar: grid.calendar) }
        .onChange(of: selectedGroupKey) { _, newKey in
            guard let newKey, !showUnscheduled else { return }
            let groupItems = todos.calendarItems.filter { !$0.isCompleted && $0.groupKey == newKey }
            guard !groupItems.contains(where: { $0.dueDate.map { grid.calendar.isDate($0, inSameDayAs: selected) } ?? false }) else { return }
            if groupItems.contains(where: { $0.dueDate == nil }) {
                showUnscheduled = true
            } else if let targetDate = groupItems.compactMap(\.dueDate).sorted().first {
                selected = targetDate
                month = targetDate
            }
        }
        .sheet(isPresented: $adding) {
            let reminderLists = tab == 1 && AppleRemindersSyncService.shared.isEnabled ? AppleRemindersSyncService.shared.availableLists() : []
            CalendarQuickAddSheet(
                isTodo: tab == 1,
                title: $title,
                date: $newDate,
                hasDueDate: $hasDueDate,
                hasReminderTime: $hasReminderTime,
                priority: $newPriority,
                selectedListID: $selectedNewListID,
                reminderLists: reminderLists,
                onCancel: { adding = false },
                onSubmit: {
                    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    if tab == 0 {
                        let reminderDate = hasReminderTime ? newDate : nil
                        let eventID = appleCalendar.createAllDayEvent(title: trimmed, date: newDate, reminderDate: reminderDate)
                        let countdown = CalendarCountdown(
                            title: trimmed,
                            date: newDate,
                            calendarEventIdentifier: eventID,
                            priority: newPriority,
                            reminderDate: reminderDate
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
            )
        }
    }

    private func dayCell(_ day: CalendarDay, count: Int) -> some View {
        let info = ChineseCalendarInfo.cached(for: day.date, calendar: grid.calendar)
        let active = grid.calendar.isDate(selected, inSameDayAs: day.date)
        let dayEvents = appleCalendar.events(on: day.date, calendar: grid.calendar)
        return Button {
            selected = day.date
            showUnscheduled = false
            if count > 0 { tab = 1 }
            if !day.isInDisplayedMonth { month = day.date }
        } label: {
            VStack(spacing: 1) {
                Text("\(day.day)").font(.system(size: 23, weight: day.isInDisplayedMonth ? .semibold : .regular))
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
                CalendarTodoBadge(count: count).padding(.leading, 4).padding(.top, 2)
            }
        }.buttonStyle(.plain).help(count > 0 ? L10n.format("%@ 项未完成待办", String(describing: count)) : "")
    }

    private func sidebar(_ snapshot: CalendarTodoSnapshot, fullSnapshot: CalendarTodoSnapshot, groups: [TodoListGroupSummary], activeGroupKey: String?) -> some View {
        VStack(spacing: 14) {
            HStack {
                HStack(spacing: 4) {
                    ForEach(0..<2) { index in
                        Button { tab = index } label: {
                            Label(index == 0 ? L10n.tr("倒数日") : L10n.tr("待办"), systemImage: index == 0 ? "hourglass" : "checklist")

                        }.buttonStyle(FeatureSelectionStyle(selected: tab == index))
                    }
                }.padding(3).featureCardStyle()
                Spacer(minLength: 0)
                FeaturePanelIconButton(icon: card.pinned ? "pin.fill" : "pin", title: card.pinned ? L10n.tr("取消置顶") : L10n.tr("置顶"), selected: card.pinned) { card.setPinned(!card.pinned) }
            }.frame(height: 44)
            if tab == 0 {
                HStack {
                    ForEach([L10n.tr("全部"), L10n.tr("节假日"), L10n.tr("24 节气"), L10n.tr("自定义")], id: \.self) { item in
                        Button { filter = item } label: {
                            VStack(spacing: 0) {
                                Text(item).font(.system(size: 11, weight: .medium))
                            }
                        }.buttonStyle(FeatureSelectionStyle(selected: filter == item, horizontalPadding: 6)).frame(maxWidth: .infinity)
                    }
                }.frame(height: 30)
            } else {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        let dayCount = fullSnapshot.items(on: selected).count
                        let unscheduledCount = fullSnapshot.unscheduled.count
                        Button { showUnscheduled = false } label: {
                            HStack(spacing: 6) {
                                Text(selected, format: .dateTime.month().day())
                                if dayCount > 0 {
                                    unreadCountBadge(dayCount, selected: !showUnscheduled)
                                }
                            }.frame(maxWidth: .infinity)
                        }.buttonStyle(FeatureSelectionStyle(selected: !showUnscheduled, horizontalPadding: 6))
                        Button { showUnscheduled = true } label: {
                            HStack(spacing: 6) {
                                Text(L10n.tr("未安排"))
                                if unscheduledCount > 0 {
                                    unreadCountBadge(unscheduledCount, selected: showUnscheduled)
                                }
                            }.frame(maxWidth: .infinity)
                        }.buttonStyle(FeatureSelectionStyle(selected: showUnscheduled, horizontalPadding: 6))
                    }.font(.system(size: 11)).frame(height: 30)
                    if groups.count >= 2 {
                        TodoGroupFilterBar(groups: groups, selectedGroupKey: $selectedGroupKey)
                    }
                }
            }
            Divider()
            Button {
                newDate = grid.calendar.date(bySettingHour: 9, minute: 0, second: 0, of: selected) ?? selected
                hasDueDate = tab == 1 && !showUnscheduled
                newPriority = .medium
                hasReminderTime = true
                if let activeGroupKey, activeGroupKey.hasPrefix("list:") {
                    selectedNewListID = String(activeGroupKey.dropFirst(5))
                } else {
                    selectedNewListID = AppleRemindersSyncService.shared.defaultListID ?? ""
                }
                adding = true
            } label: {
                Label(tab == 0 ? L10n.tr("添加倒数日") : L10n.tr("添加待办"), systemImage: "plus.circle.fill")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }.buttonStyle(SettingsActionStyle())
            ScrollView {
                LazyVStack(spacing: 10) {
                    if tab == 0 {
                        let dayEvents = appleCalendar.events(on: selected, calendar: grid.calendar)
                        if !dayEvents.isEmpty {
                            systemCalendarSection(events: dayEvents)
                        }
                        ForEach(events) { event in
                            HStack {
                                Image(systemName: event.kind == L10n.tr("24 节气") ? "leaf.fill" : event.kind == L10n.tr("生日") ? "birthday.cake.fill" : "calendar")
                                    .foregroundStyle(event.kind == L10n.tr("24 节气") ? blue : event.kind == L10n.tr("生日") ? .pink : .green)
                                    .frame(width: 34, height: 36)
                                    .background((event.kind == L10n.tr("生日") ? Color.pink : blue).opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 5) {
                                        if let priority = event.priority {
                                            Circle().fill(priority.color).frame(width: 6, height: 6)
                                        }
                                        Text(event.customID == nil && event.kind != L10n.tr("生日") ? L10n.tr(event.title) : event.title).font(.system(size: 13, weight: .semibold))
                                    }
                                    HStack(spacing: 6) {
                                        Text(event.date, format: .dateTime.month().day())
                                        if let reminderDate = event.reminderDate {
                                            Label {
                                                Text(reminderDate, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                                                    .monospacedDigit()
                                            } icon: {
                                                Image(systemName: "bell.fill").font(.system(size: 9))
                                            }
                                        }
                                    }.font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                let remaining = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: event.date).day ?? 0
                                Text(remaining == 0 ? L10n.tr("今天") : L10n.format(remaining < 0 ? "%@ 天前" : "%@ 天后", String(abs(remaining)))).foregroundStyle(event.kind == L10n.tr("生日") ? .pink : blue).font(.system(size: 13, weight: .medium))
                            }.padding(12).featureCardStyle()
                            .contextMenu {
                                if let id = event.customID {
                                    Button(L10n.tr("删除"), role: .destructive) {
                                        if let target = countdowns.first(where: { $0.id == id }) {
                                            appleCalendar.deleteEvent(identifier: target.calendarEventIdentifier)
                                        }
                                        CalendarCountdownReminderScheduler.cancel(id: id)
                                        save(countdowns.filter { $0.id != id })
                                    }
                                }
                            }
                        }
                        if events.isEmpty { Text(L10n.tr("暂无倒数日")).foregroundStyle(.secondary).padding() }
                    } else {
                        if showUnscheduled {
                            let unscheduledGroups = TodoListGroupSummary.extract(from: snapshot.unscheduled)
                            if activeGroupKey == nil, unscheduledGroups.count >= 2 {
                                ForEach(unscheduledGroups) { group in
                                    let items = snapshot.unscheduled.filter { $0.groupKey == group.key }
                                    todoSection(title: group.title, dotColor: group.color, items: items, empty: L10n.tr("没有未安排的待办"))
                                }
                            } else {
                                todoSection(title: L10n.tr("未安排"), items: snapshot.unscheduled, empty: L10n.tr("没有未安排的待办"))
                            }
                        } else {
                            let dayItems = snapshot.items(on: selected)
                            todoSection(title: selected.formatted(.dateTime.month().day()), items: dayItems, empty: L10n.tr("这一天没有到期的待办"))
                            let dayEvents = appleCalendar.events(on: selected, calendar: grid.calendar)
                            if !dayEvents.isEmpty {
                                systemCalendarSection(events: dayEvents)
                            }
                            if let activeGroupKey, dayItems.isEmpty {
                                let groupItems = todos.calendarItems.filter { !$0.isCompleted && $0.groupKey == activeGroupKey }
                                if !groupItems.isEmpty {
                                    let activeGroup = groups.first(where: { $0.key == activeGroupKey })
                                    todoSection(title: activeGroup?.title ?? L10n.tr("待办"), dotColor: activeGroup?.color, items: groupItems, empty: "")
                                }
                            }
                        }
                    }
                }
            }
        }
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
                }.padding(.horizontal, 10).padding(.vertical, 8).featureCardStyle()
            }
        }
    }

    private struct Event: Identifiable {
        let title: String; let date: Date; let kind: String; var customID: UUID? = nil; var priority: Priority? = nil; var reminderDate: Date? = nil
        var id: String { customID?.uuidString ?? "\(date.timeIntervalSince1970)-\(kind)-\(title)" }
    }
    private var events: [Event] {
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
        for birthday in appleCalendar.upcomingBirthdays {
            result.append(Event(title: birthday.title, date: Calendar.current.startOfDay(for: birthday.startDate), kind: L10n.tr("生日")))
        }
        return result.filter { filter == L10n.tr("全部") || $0.kind == filter }.sorted { $0.date < $1.date }
    }
    private func move(_ offset: Int) {
        let first = Calendar.current.dateInterval(of: .month, for: month)!.start
        month = Calendar.current.date(byAdding: .month, value: offset, to: first)!
    }
    private func save(_ items: [CalendarCountdown]) { countdownData = (try? JSONEncoder().encode(items)) ?? Data() }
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

struct CalendarSettingsView: View {
    @AppStorage(Constants.UserDefaultsKeys.calendarWeekStart) private var weekStartRaw = CalendarWeekStart.monday.rawValue
    @AppStorage(Constants.UserDefaultsKeys.calendarShowInMenuBar) private var showInMenuBar = true
    @AppStorage(Constants.UserDefaultsKeys.calendarSyncWithAppleCalendar) private var syncWithAppleCalendar = false

    var body: some View {
        SettingsForm {
            Section {
                SettingsSegmentedPicker(
                    title: L10n.tr("每周开始于"),
                    selection: $weekStartRaw,
                    options: CalendarWeekStart.allCases.map { SettingsPickerOption($0.rawValue, L10n.tr($0.title)) }
                )
                Toggle(L10n.tr("在菜单栏显示日历"), isOn: $showInMenuBar)
                Toggle(L10n.tr("同步系统日历"), isOn: Binding(
                    get: { syncWithAppleCalendar },
                    set: { newValue in
                        if newValue {
                            if PermissionManager.shared.hasCalendarPermission {
                                syncWithAppleCalendar = true
                                AppleCalendarSyncService.shared.reloadCurrentMonth()
                            } else {
                                SystemCapabilityViewModel.shared.setCalendarEnabled(true)
                            }
                        } else {
                            syncWithAppleCalendar = false
                            AppleCalendarSyncService.shared.reloadCurrentMonth()
                        }
                    }
                ))
            }

        }
        .onChange(of: showInMenuBar) { _, _ in MenuBarManager.shared.updateCalendarStatusItemVisibility() }
    }
}

struct CalendarCountdown: Codable, Identifiable {
    var id = UUID()
    let title: String
    let date: Date
    var calendarEventIdentifier: String? = nil
    var priority: Priority? = nil
    var reminderDate: Date? = nil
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
    let isTodo: Bool
    @Binding var title: String
    @Binding var date: Date
    @Binding var hasDueDate: Bool
    @Binding var hasReminderTime: Bool
    @Binding var priority: Priority
    @Binding var selectedListID: String
    let reminderLists: [AppleReminderListInfo]
    let onCancel: () -> Void
    let onSubmit: () -> Void

    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(isTodo ? L10n.tr("添加待办") : L10n.tr("添加倒数日"))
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

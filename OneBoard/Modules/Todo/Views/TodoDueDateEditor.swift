import SwiftUI

/// 切换日期只改日历日，保留小时和分钟，并使用 Calendar 处理跨月和夏令时。
enum TodoDueDateSelection {
    static func select(_ day: Date, preservingTimeOf date: Date, calendar: Calendar = .current) -> Date {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: day) ?? day
    }
}

struct TodoDueDateEditor: View {
    @Binding var date: Date
    let allowsClear: Bool
    let onClear: () -> Void
    let onCancel: () -> Void
    let onSave: () -> Void

    init(date: Binding<Date>, allowsClear: Bool, onClear: @escaping () -> Void, onCancel: @escaping () -> Void, onSave: @escaping () -> Void) {
        _date = date
        self.allowsClear = allowsClear
        self.onClear = onClear
        self.onCancel = onCancel
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerBar
            InlineCalendarDateTimePicker(date: $date, showsTime: true, timeLabel: L10n.tr("时间"))
            Divider().opacity(0.6)
            footerBar
        }
        .padding(16)
        .frame(width: 324)
        .featurePanelStyle()
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Text(L10n.tr("截止日期"))
                .font(.system(size: 14, weight: .semibold))
            Spacer()
            HStack(spacing: 4) {
                Text(date, format: .dateTime.month().day().weekday(.abbreviated))
                Text(date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                    .monospacedDigit()
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(FeaturePalette.accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(FeaturePalette.accent.opacity(0.1), in: Capsule())
        }
    }

    private var footerBar: some View {
        HStack {
            if allowsClear {
                Button(L10n.tr("清除"), role: .destructive, action: onClear)
                    .buttonStyle(SettingsActionStyle())
            }
            Spacer()
            Button(L10n.tr("取消"), action: onCancel)
                .buttonStyle(SettingsActionStyle())
            Button(L10n.tr("保存"), action: onSave)
                .buttonStyle(SettingsActionStyle(prominent: true))
        }
    }
}

/// 可复用的内嵌快捷日期 + 月历 + 固定布局小时/分钟选择器
struct InlineCalendarDateTimePicker: View {
    @Binding var date: Date
    var showsTime: Bool = true
    var timeLabel: String = L10n.tr("提示时间")

    @State private var month: Date
    @State private var hoveredDay: Date?
    @AppStorage(Constants.UserDefaultsKeys.calendarWeekStart) private var weekStartRaw = CalendarWeekStart.monday.rawValue
    private var grid: CalendarGrid { CalendarGrid(weekStart: CalendarWeekStart(rawValue: weekStartRaw) ?? .monday) }

    init(date: Binding<Date>, showsTime: Bool = true, timeLabel: String = L10n.tr("提示时间")) {
        _date = date
        _month = State(initialValue: date.wrappedValue)
        self.showsTime = showsTime
        self.timeLabel = timeLabel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            quickDateRow
            calendarCard
            if showsTime {
                InlineTimePickerRow(date: $date, label: timeLabel)
            }
        }
    }

    private var quickDateRow: some View {
        HStack(spacing: 8) {
            shortcutCard(title: L10n.tr("今天"), icon: "sun.max.fill", tint: .orange, offset: 0)
            shortcutCard(title: L10n.tr("明天"), icon: "sunrise.fill", tint: .blue, offset: 1)
            shortcutCard(title: L10n.tr("一周后"), icon: "calendar.badge.plus", tint: .indigo, offset: 7)
        }
    }

    private func shortcutCard(title: String, icon: String, tint: Color, offset: Int) -> some View {
        let targetDay = grid.calendar.date(byAdding: .day, value: offset, to: Date()) ?? Date()
        let isSelected = grid.calendar.isDate(targetDay, inSameDayAs: date)
        return Button {
            date = TodoDueDateSelection.select(targetDay, preservingTimeOf: date, calendar: grid.calendar)
            month = date
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isSelected ? FeaturePalette.accent : tint)
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                Text(targetDay, format: .dateTime.month().day())
                    .font(.system(size: 10.5))
                    .foregroundStyle(isSelected ? FeaturePalette.accent : .secondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                isSelected ? FeaturePalette.accent.opacity(0.12) : FeaturePalette.surface,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? FeaturePalette.accent.opacity(0.48) : FeaturePalette.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var calendarCard: some View {
        let isDifferentMonth = !grid.calendar.isDate(month, equalTo: Date(), toGranularity: .month)
        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text(month, format: .dateTime.year().month())
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if isDifferentMonth {
                    Button(L10n.tr("今天")) {
                        let today = Date()
                        month = today
                        date = TodoDueDateSelection.select(today, preservingTimeOf: date, calendar: grid.calendar)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(FeaturePalette.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(FeaturePalette.accent.opacity(0.08), in: Capsule())
                    .buttonStyle(.plain)
                }
                FeaturePanelIconButton(icon: "chevron.left", title: L10n.tr("上个月")) { move(-1) }
                FeaturePanelIconButton(icon: "chevron.right", title: L10n.tr("下个月")) { move(1) }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 4) {
                ForEach(Array(grid.weekdaySymbols(locale: Locale(identifier: L10n.language)).enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(height: 20)
                }
                ForEach(grid.days(containing: month)) { day in
                    dayCell(day)
                }
            }
        }
        .padding(12)
        .featureCardStyle()
    }

    private func dayCell(_ day: CalendarDay) -> some View {
        let selected = grid.calendar.isDate(day.date, inSameDayAs: date)
        let isHovered = hoveredDay.map { grid.calendar.isDate($0, inSameDayAs: day.date) } ?? false
        return Button {
            date = TodoDueDateSelection.select(day.date, preservingTimeOf: date, calendar: grid.calendar)
            month = day.date
        } label: {
            Text("\(day.day)")
                .font(.system(size: 12, weight: selected || day.isToday ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(
                    selected ? SettingsPalette.onAccent :
                    day.isToday ? FeaturePalette.accent :
                    day.isInDisplayedMonth ? FeaturePalette.text : FeaturePalette.secondary.opacity(0.5)
                )
                .frame(width: 32, height: 32)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(FeaturePalette.accent)
                            .shadow(color: FeaturePalette.accent.opacity(0.28), radius: 3, x: 0, y: 1.5)
                    } else if day.isToday {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(FeaturePalette.accent.opacity(0.1))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(FeaturePalette.accent.opacity(0.35), lineWidth: 1)
                            )
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered in hoveredDay = hovered ? day.date : nil }
        .accessibilityLabel(day.date.formatted(.dateTime.year().month().day()))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func move(_ offset: Int) {
        guard let start = grid.calendar.dateInterval(of: .month, for: month)?.start,
              let next = grid.calendar.date(byAdding: .month, value: offset, to: start) else { return }
        month = next
    }
}

/// 固定布局的小时/分钟下拉选择器与常用时间点胶囊
struct InlineTimePickerRow: View {
    @Binding var date: Date
    var label: String = L10n.tr("提示时间")

    @AppStorage(Constants.UserDefaultsKeys.calendarWeekStart) private var weekStartRaw = CalendarWeekStart.monday.rawValue
    private var grid: CalendarGrid { CalendarGrid(weekStart: CalendarWeekStart(rawValue: weekStartRaw) ?? .monday) }

    private static let presetHours: [(hour: Int, label: String)] = [
        (9, "09:00"),
        (12, "12:00"),
        (18, "18:00"),
        (21, "21:00"),
    ]

    var body: some View {
        let currentHour = grid.calendar.component(.hour, from: date)
        let currentMinute = grid.calendar.component(.minute, from: date)
        let minuteValues = Array(Set(stride(from: 0, through: 55, by: 5).map { $0 } + [currentMinute])).sorted()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(label, systemImage: "clock")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                SettingsDropdownPicker(
                    selection: Binding(
                        get: { currentHour },
                        set: { hour in
                            date = grid.calendar.date(bySettingHour: hour, minute: currentMinute, second: 0, of: date) ?? date
                        }
                    ),
                    options: (0..<24).map { SettingsPickerOption($0, String(format: "%02d", $0)) },
                    width: 64,
                    compact: true
                )
                Text(":")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                SettingsDropdownPicker(
                    selection: Binding(
                        get: { currentMinute },
                        set: { minute in
                            date = grid.calendar.date(bySettingHour: currentHour, minute: minute, second: 0, of: date) ?? date
                        }
                    ),
                    options: minuteValues.map { SettingsPickerOption($0, String(format: "%02d", $0)) },
                    width: 64,
                    compact: true
                )
            }

            HStack(spacing: 6) {
                ForEach(Self.presetHours, id: \.hour) { preset in
                    let active = currentHour == preset.hour && currentMinute == 0
                    Button {
                        date = grid.calendar.date(bySettingHour: preset.hour, minute: 0, second: 0, of: date) ?? date
                    } label: {
                        Text(preset.label)
                            .font(.system(size: 11, weight: active ? .semibold : .medium))
                            .monospacedDigit()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .foregroundStyle(active ? FeaturePalette.accent : .secondary)
                            .background(
                                active ? FeaturePalette.accent.opacity(0.12) : FeaturePalette.surface,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(active ? FeaturePalette.accent.opacity(0.45) : FeaturePalette.border, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

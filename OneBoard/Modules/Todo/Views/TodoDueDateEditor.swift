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
    @State private var month: Date
    @AppStorage(Constants.UserDefaultsKeys.calendarWeekStart) private var weekStartRaw = CalendarWeekStart.monday.rawValue
    private var grid: CalendarGrid { CalendarGrid(weekStart: CalendarWeekStart(rawValue: weekStartRaw) ?? .monday) }

    init(date: Binding<Date>, allowsClear: Bool, onClear: @escaping () -> Void, onCancel: @escaping () -> Void, onSave: @escaping () -> Void) {
        _date = date
        _month = State(initialValue: date.wrappedValue)
        self.allowsClear = allowsClear
        self.onClear = onClear
        self.onCancel = onCancel
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("截止日期").font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(date, format: .dateTime.month().day()).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                shortcut("今天", offset: 0)
                shortcut("明天", offset: 1)
                shortcut("一周后", offset: 7)
            }
            VStack(spacing: 6) {
                HStack {
                    Text(month, format: .dateTime.year().month()).font(.system(size: 13, weight: .medium))
                    Spacer()
                    FeaturePanelIconButton(icon: "chevron.left", title: "上个月") { move(-1) }
                    FeaturePanelIconButton(icon: "chevron.right", title: "下个月") { move(1) }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 3) {
                    ForEach(Array(grid.weekdaySymbols(locale: Locale(identifier: "zh_CN")).enumerated()), id: \.offset) { _, symbol in
                        Text(symbol).font(.system(size: 10)).foregroundStyle(.secondary).frame(height: 22)
                    }
                    ForEach(grid.days(containing: month)) { day in
                        let selected = grid.calendar.isDate(day.date, inSameDayAs: date)
                        Button { date = TodoDueDateSelection.select(day.date, preservingTimeOf: date); month = day.date } label: {
                            Text("\(day.day)").font(.system(size: 12, weight: selected ? .semibold : .regular)).monospacedDigit()
                                .foregroundStyle(selected ? Color.white : day.isInDisplayedMonth ? FeaturePalette.text : FeaturePalette.secondary.opacity(0.65))
                                .frame(maxWidth: .infinity).frame(height: 30)
                                .background(selected ? FeaturePalette.accent : day.isToday ? FeaturePalette.accent.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityLabel(day.date.formatted(.dateTime.year().month().day()))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }.padding(10).featureCardStyle()
            HStack {
                Label("时间", systemImage: "clock").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                DatePicker("时间", selection: $date, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.field).labelsHidden().fixedSize()
            }
            Divider()
            HStack {
                if allowsClear { Button("清除", role: .destructive, action: onClear) }
                Spacer()
                Button("取消", action: onCancel)
                Button("保存", action: onSave).buttonStyle(SettingsActionStyle(prominent: true))
            }
        }.padding(16).frame(width: 300).featurePanelStyle().buttonStyle(SettingsActionStyle())
    }

    private func shortcut(_ title: String, offset: Int) -> some View {
        Button(title) {
            let day = grid.calendar.date(byAdding: .day, value: offset, to: Date()) ?? Date()
            date = TodoDueDateSelection.select(day, preservingTimeOf: date)
            month = date
        }.buttonStyle(FeatureSelectionStyle(selected: false, horizontalPadding: 10))
    }

    private func move(_ offset: Int) {
        guard let start = grid.calendar.dateInterval(of: .month, for: month)?.start,
              let next = grid.calendar.date(byAdding: .month, value: offset, to: start) else { return }
        month = next
    }
}

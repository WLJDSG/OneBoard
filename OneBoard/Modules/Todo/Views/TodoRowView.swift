import SwiftUI

/// 日历与浮动待办面板共用的紧凑任务行。
struct TodoRowView: View {
    let item: TodoItem
    let isFadingOut: Bool
    let isCompleting: Bool
    var onToggleComplete: () -> Void
    var onDelete: () -> Void
    var onPriorityChange: (Priority) -> Void
    var onDueDateChange: ((Date?) -> Void)? = nil
    var onEditingChange: ((Bool) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var showDueDatePicker = false
    @State private var draftDueDate = Date()

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Button(action: onToggleComplete) {
                Image(systemName: isVisuallyCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(isVisuallyCompleted ? Color.green : hovered ? FeaturePalette.accent : FeaturePalette.secondary)
                    .frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isCompleting)
            .accessibilityLabel(isVisuallyCompleted ? L10n.format("取消完成：%@", String(describing: item.text)) : L10n.format("完成：%@", String(describing: item.text)))

            VStack(alignment: .leading, spacing: 7) {
                Text(item.text)
                    .font(.system(size: 13, weight: .medium)).lineSpacing(2).lineLimit(3)
                    .strikethrough(isVisuallyCompleted)
                    .foregroundStyle(isVisuallyCompleted ? FeaturePalette.secondary : FeaturePalette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 5)
                HStack(spacing: 8) {
                    Button {
                        draftDueDate = item.dueDate ?? Date()
                        showDueDatePicker = true
                    } label: {
                        Label(item.dueDate.map(formatDueDate) ?? L10n.tr("未安排"), systemImage: item.isOverdue ? "exclamationmark.circle" : "calendar")
                            .font(.system(size: 10)).lineLimit(1)
                            .foregroundStyle(item.isOverdue ? Color.red : FeaturePalette.secondary)
                            .padding(.vertical, 3).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(L10n.tr("设置截止日期"))
                    if let listName = item.listName, !listName.isEmpty {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(item.listColor ?? FeaturePalette.accent)
                                .frame(width: 6, height: 6)
                            Text(listName)
                                .font(.system(size: 9, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(FeaturePalette.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(FeaturePalette.secondary.opacity(0.08), in: Capsule())
                    }
                    Spacer(minLength: 0)
                    if item.priority != .medium {
                        Text(L10n.format("%@优先级", String(describing: item.priority.displayName)))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(item.priority == .high ? Color.orange : FeaturePalette.secondary)
                    }
                }
                if let appName = item.sourceAppName {
                    Label(appName, systemImage: "app").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            Menu {
                ForEach(Priority.allCases, id: \.self) { priority in
                    Button { onPriorityChange(priority) } label: {
                        Label(L10n.format("%@优先级", String(describing: priority.displayName)), systemImage: priority == item.priority ? "checkmark" : "flag")
                    }
                }
                Divider()
                Button(L10n.tr("删除待办"), role: .destructive, action: onDelete)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).frame(width: 24, height: 30)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .foregroundStyle(FeaturePalette.secondary).accessibilityLabel(L10n.format("待办操作：%@", String(describing: item.text)))
        }
        .padding(10)
        .background(item.isOverdue ? Color.red.opacity(hovered ? 0.08 : 0.04) : hovered ? FeaturePalette.accent.opacity(0.05) : FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(hovered ? FeaturePalette.accent.opacity(0.22) : FeaturePalette.border))
        .opacity(isFadingOut ? 0.45 : 1)
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: isFadingOut)
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
        .popover(isPresented: $showDueDatePicker) { dueDatePicker }
        .onChange(of: showDueDatePicker) { _, newValue in onEditingChange?(newValue) }
        .onDisappear { if showDueDatePicker { onEditingChange?(false) } }
    }

    private var isVisuallyCompleted: Bool { item.isCompleted || isCompleting }

    private func setDueDate(_ date: Date?) {
        if let onDueDateChange { onDueDateChange(date) }
        else { TodoListViewModel.shared.setDueDate(item, dueDate: date) }
        showDueDatePicker = false
    }

    private var dueDatePicker: some View {
        TodoDueDateEditor(date: $draftDueDate, allowsClear: item.dueDate != nil,
            onClear: { setDueDate(nil) }, onCancel: { showDueDatePicker = false },
            onSave: { setDueDate(draftDueDate) })
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let thisYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter
    }()

    private static let otherYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy/MM/dd"
        return formatter
    }()

    private func formatDueDate(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return L10n.format("今天 %@", String(describing: Self.timeFormatter.string(from: date)))
        } else if calendar.isDateInTomorrow(date) {
            return L10n.format("明天 %@", String(describing: Self.timeFormatter.string(from: date)))
        } else if calendar.isDate(date, equalTo: Date(), toGranularity: .year) {
            return Self.thisYearFormatter.string(from: date)
        } else {
            return Self.otherYearFormatter.string(from: date)
        }
    }
}

/// 从待办集合提取的分组摘要，供日历面板与待办面板复用
struct TodoListGroupSummary: Identifiable, Equatable {
    let key: String
    let listIdentifier: String?
    let title: String
    let colorHex: String?
    let count: Int

    var id: String { key }
    var color: Color { TodoItem.color(fromHex: colorHex) ?? (listIdentifier == nil && key == "__ungrouped__" ? FeaturePalette.secondary : FeaturePalette.accent) }

    static func extract(from items: [TodoItem]) -> [TodoListGroupSummary] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        var samples: [String: TodoItem] = [:]
        for item in items where !item.isCompleted {
            let key = item.groupKey
            if counts[key] == nil {
                order.append(key)
                samples[key] = item
            }
            counts[key, default: 0] += 1
        }
        let sortedKeys = order.filter { $0 != "__ungrouped__" } + order.filter { $0 == "__ungrouped__" }
        return sortedKeys.compactMap { key in
            guard let sample = samples[key], let count = counts[key] else { return nil }
            let title = (sample.listName?.isEmpty == false) ? sample.listName! : L10n.tr("未分组")
            return TodoListGroupSummary(
                key: key,
                listIdentifier: sample.listIdentifier,
                title: title,
                colorHex: sample.listColorHex,
                count: count
            )
        }
    }
}

/// 横向分组筛选条
struct TodoGroupFilterBar: View {
    let groups: [TodoListGroupSummary]
    @Binding var selectedGroupKey: String?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                filterChip(title: L10n.tr("全部"), color: nil, isSelected: selectedGroupKey == nil) {
                    selectedGroupKey = nil
                }
                ForEach(groups) { group in
                    filterChip(title: group.title, count: group.count, color: group.color, isSelected: selectedGroupKey == group.key) {
                        selectedGroupKey = (selectedGroupKey == group.key) ? nil : group.key
                    }
                }
            }
            .padding(.horizontal, 1)
        }
    }

    private func filterChip(title: String, count: Int? = nil, color: Color?, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let color {
                    Circle().fill(color).frame(width: 6, height: 6)
                }
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                if let count, count > 0 {
                    Text(count > 99 ? "99+" : "\(count)")
                        .font(.system(size: 9.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? SettingsPalette.onAccent : .primary)
                        .padding(.horizontal, 4.5)
                        .frame(minWidth: 16, minHeight: 15)
                        .background(
                            isSelected ? SettingsPalette.accent : Color.primary.opacity(0.09),
                            in: Capsule()
                        )
                }
            }
        }
        .buttonStyle(FeatureSelectionStyle(selected: isSelected, horizontalPadding: 8))
    }
}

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
        .onChange(of: showDueDatePicker) { onEditingChange?($0) }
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

    private func formatDueDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            formatter.dateFormat = "HH:mm"
            return L10n.format("今天 %@", String(describing: formatter.string(from: date)))
        } else if calendar.isDateInTomorrow(date) {
            formatter.dateFormat = "HH:mm"
            return L10n.format("明天 %@", String(describing: formatter.string(from: date)))
        } else {
            formatter.dateFormat = calendar.isDate(date, equalTo: Date(), toGranularity: .year) ? "MM/dd HH:mm" : "yyyy/MM/dd"
            return formatter.string(from: date)
        }
    }
}

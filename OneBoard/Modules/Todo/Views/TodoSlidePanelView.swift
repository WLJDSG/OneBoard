import SwiftUI

/// 概览、清单与固定输入区，保持键盘输入和搜索即时响应。
struct TodoSlidePanelView: View {
    @ObservedObject var viewModel = TodoListViewModel.shared
    @State private var newTodoText = ""
    @State private var newTodoPriority: Priority = .medium
    @State private var showHistory = false
    @State private var isPinned: Bool = TodoSlidePanelWindowManager.shared.pinned
    @FocusState private var isNewTodoFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            summary.padding(.horizontal, 20).padding(.bottom, 16)
            searchBar.padding(.horizontal, 16).padding(.bottom, 12)
            HStack {
                Text(viewModel.isSearching ? "搜索结果" : "待完成").font(.system(size: 11, weight: .semibold))
                Spacer()
                Text("\(viewModel.activeItems.count) 项").monospacedDigit().font(.system(size: 11))
            }.foregroundStyle(.secondary).padding(.horizontal, 20).padding(.bottom, 6)
            todoList
            composer.padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 12)
            bottomBar
        }
        .frame(width: TodoSlidePanelWindowManager.panelSize.width, height: TodoSlidePanelWindowManager.panelSize.height)
        .featurePanelStyle()
        .onChange(of: viewModel.manualAddRequestID) { _ in beginAddingTodo() }
        .onChange(of: showHistory) { shown in
            TodoSlidePanelWindowManager.shared.shouldSuppressRetract = shown
            if !shown { TodoSlidePanelWindowManager.shared.scheduleRetract() }
        }
    }

    private var header: some View {
        FeaturePanelHeader(title: "待办", subtitle: "记录下来，逐件完成", icon: "checklist") {
            FeaturePanelIconButton(icon: isPinned ? "pin.fill" : "pin", title: isPinned ? "取消固定" : "固定面板", selected: isPinned) {
                isPinned.toggle()
                TodoSlidePanelWindowManager.shared.setPinned(isPinned)
            }
        }
    }

    private var summary: some View {
        let items = viewModel.calendarItems
        return HStack(spacing: 0) {
            metric("今天到期", value: items.filter { $0.dueDate.map(Calendar.current.isDateInToday) ?? false }.count, color: FeaturePalette.accent)
            Divider().frame(height: 28).padding(.horizontal, 12)
            metric("已逾期", value: items.filter(\.isOverdue).count, color: .orange)
            Divider().frame(height: 28).padding(.horizontal, 12)
            metric("未安排", value: items.filter { $0.dueDate == nil }.count, color: FeaturePalette.secondary)
        }
    }

    private func metric(_ title: String, value: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(value)").font(.system(size: 21, weight: .semibold)).monospacedDigit().foregroundStyle(color)
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索待办", text: $viewModel.searchQuery)
                .textFieldStyle(.plain).font(.system(size: 12))
                .onChange(of: viewModel.searchQuery) { _ in viewModel.performSearch() }
            if !viewModel.searchQuery.isEmpty {
                Button { viewModel.searchQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 24, height: 24)
                }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("清空搜索")
            }
        }.padding(.horizontal, 10).frame(height: 32)
            .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(FeaturePalette.border))
    }

    private var todoList: some View {
        Group {
            if viewModel.activeItems.isEmpty {
                FeatureEmptyState(title: viewModel.isSearching ? "没有匹配的待办" : "暂时没有待办",
                    subtitle: viewModel.isSearching ? "换个关键词试试" : "在下方写下接下来要做的事", icon: "checkmark.circle")
            } else {
                List {
                    ForEach(sortedItems(viewModel.activeItems)) { item in
                        TodoRowView(item: item,
                            isFadingOut: viewModel.fadingOutIds.contains(item.id ?? 0),
                            isCompleting: viewModel.fadingOutIds.contains(item.id ?? 0),
                            onToggleComplete: { viewModel.toggleComplete(item) },
                            onDelete: { viewModel.delete(item) },
                            onPriorityChange: { viewModel.setPriority(item, priority: $0) },
                            onDueDateChange: { viewModel.setDueDate(item, dueDate: $0) },
                            onEditingChange: { TodoSlidePanelWindowManager.shared.setEditing($0) })
                        .padding(.horizontal, 12).padding(.vertical, 3)
                        .listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
                    }.onMove(perform: viewModel.moveItem)
                }.listStyle(.plain).scrollContentBackground(.hidden)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("添加一件待办…", text: $newTodoText)
                .textFieldStyle(.plain).font(.system(size: 13))
                .focused($isNewTodoFocused).onSubmit(submitNewTodo)
            HStack {
                Menu {
                    ForEach(Priority.allCases, id: \.self) { priority in
                        Button("\(priority.displayName)优先级") { newTodoPriority = priority }
                    }
                } label: {
                    Label("\(newTodoPriority.displayName)优先级", systemImage: "flag")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }.menuStyle(.borderlessButton).fixedSize()
                Spacer()
                Button(action: submitNewTodo) { Label("添加", systemImage: "plus") }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .disabled(newTodoText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(12)
            .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isNewTodoFocused ? FeaturePalette.accent.opacity(0.6) : FeaturePalette.border))
    }

    private var bottomBar: some View {
        HStack {
            Button { showHistory = true } label: { Label("完成记录", systemImage: "clock.arrow.circlepath") }
                .buttonStyle(.borderless)
            Spacer()
            Text(viewModel.feedbackMessage ?? (viewModel.calendarItems.count > 200 ? "清单显示前 200 项" : "回车添加"))
                .lineLimit(1)
        }.font(.system(size: 11)).foregroundStyle(.secondary)
            .padding(.horizontal, 20).padding(.bottom, 14)
            .sheet(isPresented: $showHistory) { TodoHistoryView() }
    }

    private func sortedItems(_ items: [TodoItem]) -> [TodoItem] {
        items.sorted { a, b in
            if a.isOverdue != b.isOverdue { return a.isOverdue }
            if a.priority.sortOrder != b.priority.sortOrder { return a.priority.sortOrder < b.priority.sortOrder }
            return a.sortOrder < b.sortOrder
        }
    }

    private func beginAddingTodo() {
        TodoSlidePanelWindowManager.shared.focusForEditing()
        isNewTodoFocused = true
    }

    private func submitNewTodo() {
        let trimmed = newTodoText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        viewModel.addTodo(text: trimmed, priority: newTodoPriority, showsFeedback: true)
        newTodoText = ""
        newTodoPriority = .medium
        TodoSlidePanelWindowManager.shared.suppressRetract(for: 3.0)
    }
}

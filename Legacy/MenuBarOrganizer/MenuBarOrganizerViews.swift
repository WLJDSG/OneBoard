import SwiftUI
import AppKit

struct MenuBarOrganizerSettingsView: View {
    @ObservedObject var model = MenuBarOrganizer.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var awaitingDrop = false
    @State private var draggedID: CGWindowID?
    @State private var previewItems: [OrganizedMenuItem] = []
    @State private var previewHidden = false
    @State private var endMonitor: Any?
    @State private var outsideMonitor: Any?
    var body: some View {
        SettingsForm {
            Section {
                HStack(spacing: 12) {
                    Toggle(L10n.tr("启用菜单栏管理"), isOn: Binding(get: { model.preferences.enabled }, set: { model.setEnabled($0) }))
                        .disabled(model.busy)
                    Button { model.refresh() } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain).help(L10n.tr("刷新图标"))
                    .disabled(model.busy || !model.preferences.enabled)
                }
                if !PermissionManager.shared.hasAccessibilityPermission || !PermissionManager.shared.hasScreenRecordingPermission {
                    HStack {
                        if !PermissionManager.shared.hasAccessibilityPermission {
                            Button(L10n.tr("辅助功能授权")) { PermissionManager.shared.promptAccessibilityPermission() }
                        }
                        if !PermissionManager.shared.hasScreenRecordingPermission {
                            Button(L10n.tr("屏幕录制授权")) { PermissionManager.shared.promptScreenRecordingPermission() }
                        }
                    }.buttonStyle(SettingsActionStyle())
                }
                if !model.message.isEmpty {
                    Label(model.message, systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                HStack(spacing: 20) {
                    Text(L10n.tr("展开位置"))
                    Spacer(minLength: 12)
                    HStack(spacing: 6) {
                        ForEach(OrganizerPosition.allCases, id: \.rawValue) { position in
                            Button { model.preferences.position = position.rawValue } label: {
                                Text(L10n.tr(position.title)).frame(width: 76)
                            }
                            .buttonStyle(SettingsActionStyle(prominent: model.preferences.position == position.rawValue))
                            .accessibilityAddTraits(model.preferences.position == position.rawValue ? .isSelected : [])
                        }
                    }
                }
                HStack(spacing: 20) {
                    Text(L10n.tr("外观"))
                    Spacer(minLength: 12)
                    HStack(spacing: 6) {
                        ForEach(OrganizerStyle.allCases, id: \.rawValue) { style in
                            Button { model.preferences.style = style.rawValue } label: {
                                HStack(spacing: 6) {
                                    OrganizerStylePreview(style: style)
                                    Text(L10n.tr(style.title))
                                }.frame(width: 76)
                            }
                            .buttonStyle(SettingsActionStyle(prominent: model.preferences.style == style.rawValue))
                            .accessibilityLabel(L10n.tr(style.title))
                            .accessibilityAddTraits(model.preferences.style == style.rawValue ? .isSelected : [])
                        }
                    }
                }
            }
            Section {
                if model.items.isEmpty {
                    Text(L10n.tr("开启管理并授权后刷新，读取当前屏幕的菜单栏图标。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                itemGroup(hidden: false)
                itemGroup(hidden: true)
            } header: { Text(L10n.tr("图标分组")) }
        }
        .onAppear {
            model.refresh()
            endMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp, .keyDown]) { event in
                if event.type == .leftMouseUp || event.keyCode == 53 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { if !awaitingDrop { resetPreview() } }
                }
                return event
            }
            outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { if !awaitingDrop { resetPreview() } }
            }
        }
        .onDisappear {
            if let endMonitor { NSEvent.removeMonitor(endMonitor) }
            if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
            endMonitor = nil
            outsideMonitor = nil
            resetPreview()
        }
        .onChange(of: model.preferences.icon) { _, _ in model.saveAppearance() }
        .onChange(of: model.preferences.style) { _, _ in model.saveAppearance() }
        .onChange(of: model.preferences.position) { _, _ in model.saveAppearance() }
    }

    @ViewBuilder private func itemGroup(hidden: Bool) -> some View {
        let group = (draggedID == nil ? model.items : previewItems).filter { ($0.id == draggedID ? previewHidden : model.isHidden($0)) == hidden }
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.tr(hidden ? "收起隐藏" : "常驻显示")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(group) { item in
                HStack(spacing: 10) {
                    OrganizerItemImage(item: item).frame(width: 32, height: 24)
                    Text(item.name).font(.system(size: 12)).lineLimit(1).help(item.name)
                    Spacer()
                    if item.isProtected { Image(systemName: "lock").font(.caption).foregroundStyle(.secondary) }
                    Button(L10n.tr(hidden ? "显示" : "收纳")) { model.setHidden(item, !hidden) }
                        .buttonStyle(SettingsActionStyle())
                        .disabled(model.busy || !model.canConfigure(item))
                }
                .padding(8).background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                .opacity(draggedID == item.id ? 0.08 : 1)
                .onDrag {
                    guard model.canConfigure(item), !model.busy else { return NSItemProvider() }
                    previewItems = model.items
                    draggedID = item.id
                    previewHidden = hidden
                    model.dragging = true
                    return NSItemProvider(object: model.dragPayload(item) as NSString)
                }
                .onDrop(of: ["public.utf8-plain-text"], delegate: OrganizerSettingsDrop(
                    payload: draggedID.flatMap { id in previewItems.first(where: { $0.id == id }).map(model.dragPayload) },
                    begin: { awaitingDrop = true }, cancel: { resetPreview() },
                    enter: { preview(item.id, hidden: hidden) },
                    commit: { commitPreview(hidden: hidden) }))
            }
            if group.isEmpty { Text(L10n.tr("拖到这里")).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 42) }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: group.map(\.id))
        .onDrop(of: ["public.utf8-plain-text"], delegate: OrganizerSettingsDrop(
            payload: draggedID.flatMap { id in previewItems.first(where: { $0.id == id }).map(model.dragPayload) }, begin: { awaitingDrop = true }, cancel: { resetPreview() },
            enter: { if group.isEmpty { previewHidden = hidden } },
            commit: { commitPreview(hidden: hidden) }))
    }

    private func resetPreview() {
        awaitingDrop = false
        guard draggedID != nil else { return }
        draggedID = nil
        previewItems = []
        model.dragging = false
    }

    private func preview(_ target: CGWindowID, hidden: Bool) {
        guard let source = draggedID, source != target,
              let from = previewItems.firstIndex(where: { $0.id == source }),
              let to = previewItems.firstIndex(where: { $0.id == target }) else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
            previewHidden = hidden
            let value = previewItems.remove(at: from)
            previewItems.insert(value, at: to)
        }
    }

    private func commitPreview(hidden: Bool) -> Bool {
        defer { resetPreview() }
        guard let source = draggedID, let item = previewItems.first(where: { $0.id == source }) else { return false }
        let group = previewItems.filter { $0.id == source || model.isHidden($0) == hidden }
        let index = group.firstIndex(where: { $0.id == source })!
        let before = index + 1 < group.count ? group[index + 1].id : nil
        return model.receiveDrop([model.dragPayload(item)], hidden: hidden, before: before)
    }
}

/// 只示意展开栏的轮廓，不替代真实菜单栏图标预览。
private struct OrganizerStylePreview: View {
    let style: OrganizerStyle
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3) { _ in Circle().frame(width: 2, height: 2) }
        }
        .frame(width: style == .compact ? 21 : 25, height: style == .compact ? 12 : 16)
        .overlay(RoundedRectangle(cornerRadius: style == .compact ? 2 : style == .rounded ? 4 : 8)
            .strokeBorder(lineWidth: 1))
        .frame(width: 25, height: 18)
        .accessibilityHidden(true)
    }
}

private struct OrganizerSettingsDrop: DropDelegate {
    let payload: String?
    let begin: () -> Void
    let cancel: () -> Void
    let enter: () -> Void
    let commit: () -> Bool
    func validateDrop(info: DropInfo) -> Bool { payload != nil && info.hasItemsConforming(to: ["public.utf8-plain-text"]) }
    func dropEntered(info: DropInfo) { if payload != nil { enter() } }
    func dropUpdated(info: DropInfo) -> DropProposal? { payload != nil ? DropProposal(operation: .move) : nil }
    func performDrop(info: DropInfo) -> Bool {
        guard let payload, let provider = info.itemProviders(for: ["public.utf8-plain-text"]).first,
              provider.canLoadObject(ofClass: NSString.self) else { return false }
        begin()
        provider.loadObject(ofClass: NSString.self) { object, _ in
            DispatchQueue.main.async {
                if object as? String == payload { _ = commit() } else { cancel() }
            }
        }
        return true
    }
}

struct OrganizerBarView: View {
    @ObservedObject var model: MenuBarOrganizer
    private var style: OrganizerStyle { OrganizerStyle(rawValue: model.preferences.style) ?? .rounded }
    var body: some View {
        HStack(spacing: 6) {
            OrganizerScrollableBar(model: model).frame(height: 30)
            Divider().frame(height: 18)
            Button { SettingsWindowManager.shared.show(selectedTab: .menuBarOrganizer) } label: {
                Image(systemName: model.message.isEmpty ? "slider.horizontal.3" : "exclamationmark.circle")
                    .foregroundStyle(model.message.isEmpty ? Color.primary : Color.orange)
                    .frame(width: 30, height: 30)
            }.buttonStyle(.plain).help(model.message.isEmpty ? L10n.tr("菜单栏管理") : model.message)
        }
        .padding(style.padding)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: style.radius))
        .overlay(RoundedRectangle(cornerRadius: style.radius).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

extension OrganizedMenuItem {
    var previewImage: NSImage? {
        // 图标只能来自实际状态项，不能把应用 Dock 图标或猜测的 SF Symbol 当作状态。
        image
    }
}

private struct OrganizerItemImage: View {
    let item: OrganizedMenuItem
    var body: some View {
        if let image = item.previewImage {
            Image(nsImage: image).resizable().scaledToFit().foregroundStyle(.primary)
                .frame(width: min(32, image.size.width), height: min(20, image.size.height))
        } else {
            Text("…").foregroundStyle(.secondary).help(item.name)
        }
    }
}

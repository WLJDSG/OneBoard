import SwiftUI
import AppKit

struct MenuBarOrganizerSettingsView: View {
    @ObservedObject var model = MenuBarOrganizer.shared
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
                Picker(L10n.tr("展开位置"), selection: $model.preferences.position) {
                    ForEach(OrganizerPosition.allCases, id: \.rawValue) { position in
                        Text(L10n.tr(position.title)).tag(position.rawValue)
                    }
                }
                HStack {
                    Text(L10n.tr("外观"))
                    Spacer()
                    Picker(L10n.tr("展开栏样式"), selection: $model.preferences.style) {
                        ForEach(OrganizerStyle.allCases, id: \.rawValue) { style in
                            Text(L10n.tr(style.title)).tag(style.rawValue)
                        }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 240)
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
        .onAppear { model.refresh() }
        .onChange(of: model.preferences.icon) { _, _ in model.saveAppearance() }
        .onChange(of: model.preferences.style) { _, _ in model.saveAppearance() }
        .onChange(of: model.preferences.position) { _, _ in model.saveAppearance() }
    }

    @ViewBuilder private func itemGroup(hidden: Bool) -> some View {
        let group = model.items.filter { model.isHidden($0) == hidden }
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
                .draggable(model.canConfigure(item) ? model.dragPayload(item) : "")
                .dropDestination(for: String.self) { values, _ in model.receiveDrop(values, hidden: hidden, before: item.id) }
            }
            if group.isEmpty { Text(L10n.tr("拖到这里")).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 42) }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { values, _ in model.receiveDrop(values, hidden: hidden) }
    }
}

struct OrganizerBarView: View {
    @ObservedObject var model: MenuBarOrganizer
    private var style: OrganizerStyle { OrganizerStyle(rawValue: model.preferences.style) ?? .rounded }
    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal) {
                OrganizerDragBar(model: model, hidden: true).fixedSize(horizontal: true, vertical: false)
                    .frame(minHeight: 30)
            }.scrollIndicators(.hidden).frame(height: 30)
            Divider().frame(height: 18)
            Button { SettingsWindowManager.shared.show(selectedTab: .menuBarOrganizer) } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 30, height: 30)
            }.buttonStyle(.plain).help(L10n.tr("菜单栏管理"))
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
        } else {
            Text("…").foregroundStyle(.secondary).help(item.name)
        }
    }
}

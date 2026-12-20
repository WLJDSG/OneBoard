import SwiftUI
import AppKit
import OneBoardCore

@MainActor
struct FinderMenuEditor<Actions: View, Presentation: View>: View {
    let settings: FinderContextMenuSettings
    let actions: Actions
    let presentation: Presentation
    @State private var editingTools = false
    @State private var policy = FinderMenuPolicy.load()
    @State private var scene = FinderScene.background
    @State private var previewProvider = FinderServices()
    @State private var trusted = PermissionManager.shared.hasAccessibilityPermission
    @ObservedObject private var catalog = FinderMenuCatalog.shared

    @State private var previewHidden = FinderMenuController.showsHidden

    private var choices: [FinderMenuChoice] {
        var list = catalog.samples[scene] ?? []
        for key in scene.defaults where !list.contains(where: { $0.id == key }) {
            list.append(.init(id: key, label: key, submenu: ["显示", "排序方式", "整理方式", "从 iPhone 或 iPad 导入", "快速操作", "打开方式", "服务", "标签"].contains(key)))
        }
        if scene != .background {
            list.append(.init(id: FinderMenuPolicy.selectionID, label: "所选项目可见性", submenu: true))
        }
        list.append(.init(id: FinderMenuPolicy.visibilityID, label: previewHidden ? "不显示隐藏文件" : "显示隐藏文件"))
        for key in (policy.hidden[scene.rawValue] ?? []).sorted() where !list.contains(where: { $0.id == key }) {
            list.append(.init(id: key, label: key.hasPrefix("item.") ? L10n.tr("其他已隐藏操作") : key))
        }
        return list
    }

    @State private var query = ""

    private var tools: [NSMenuItem] {
        let base = URL(fileURLWithPath: "/iCloud", isDirectory: true)
        let file = base.appendingPathComponent(scene == .archive ? "资料.zip" : scene == .folder ? "资料" : "资料.pdf", isDirectory: scene == .folder)
        let context = FinderMenuContext(targetedURL: base, selectedItemURLs: scene == .background ? [] : [file])
        return previewProvider.actionsMenu(context, settings: settings)?.items ?? []
    }

    var body: some View {
        SettingsCard {
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    SettingsBadgeIcon(symbol: "cursorarrow.click.2", color: .blue, size: 32)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.tr("自定义访达右键菜单")).font(.system(size: 14, weight: .semibold))
                        if policy.enabled && !trusted {
                            Text(L10n.tr("需要辅助功能权限"))
                                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if policy.enabled && !trusted {
                        Button(L10n.tr("前往开启")) { PermissionManager.shared.requestAccessibilityAccess() }
                    }
                    Toggle(L10n.tr("自定义访达右键菜单"), isOn: $policy.enabled).toggleStyle(.switch).labelsHidden()
                }.padding(.horizontal, 16).padding(.vertical, 13)
                Divider()
                HStack(alignment: .top, spacing: 18) {
                    VStack(spacing: 10) {
                        if policy.enabled {
                            HStack {
                                SettingsSegmentedPicker(selection: $editingTools, options: [
                                    SettingsPickerOption(false, L10n.tr("访达操作")), SettingsPickerOption(true, L10n.tr("OneBoard 操作"))
                                ], compact: true)
                                Spacer()
                                if !editingTools {
                                    Button(L10n.tr("恢复当前场景")) { policy.hidden[scene.rawValue] = []; viewingHidden = false; query = "" }
                                        .buttonStyle(.plain).foregroundStyle(SettingsPalette.accent).disabled(removed.isEmpty)
                                }
                            }
                        }
                        if editingTools || !policy.enabled {
                            actions
                        } else {
                            commandList

                        }
                    }.frame(maxWidth: .infinity)
                    VStack(spacing: 12) {
                        SettingsSegmentedPicker(selection: $scene, options: FinderScene.allCases.map { SettingsPickerOption($0, $0.title) }, compact: true)
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel(editingTools || !policy.enabled ? L10n.tr("预览场景") : L10n.tr("编辑场景"))
                            .accessibilityIdentifier("finder.menu.scenePicker")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        preview
                    }.frame(maxWidth: .infinity)
                }.padding(16)
                .onChange(of: scene) { _, _ in viewingHidden = false; hovered = nil; query = "" }
                Divider()
                presentation.disabled(!settings.masterEnabled)
            }
        }
        .onChange(of: policy) { _, value in
            value.save()
            trusted = PermissionManager.shared.hasAccessibilityPermission
            FinderMenuController.shared.configure()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            previewHidden = FinderMenuController.showsHidden
            trusted = PermissionManager.shared.hasAccessibilityPermission
        }
    }

    @State private var viewingHidden = false
    @State private var hovered: String?

    private var visible: [FinderMenuChoice] { choices.filter { policy.shows($0.id, in: scene) } }
    private var removed: [FinderMenuChoice] { choices.filter { !policy.shows($0.id, in: scene) } }

    private func filterButton(_ hidden: Bool, count: Int) -> some View {
        let selected = viewingHidden == hidden
        return Button {
            viewingHidden = hidden
            query = ""
            hovered = nil
        } label: {
            HStack(spacing: 5) {
                Text(hidden ? L10n.tr("已隐藏") : L10n.tr("已显示"))
                Text(String(count)).monospacedDigit().font(.system(size: 11))
            }
            .foregroundStyle(selected ? SettingsPalette.accent : Color.secondary)
            .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
            .frame(height: 34)
            .overlay(alignment: .bottom) {
                if selected { Capsule().fill(SettingsPalette.accent).frame(height: 2) }
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func toggleItem(_ item: FinderMenuChoice) {
        let restoring = !policy.shows(item.id, in: scene)
        policy.set(item.id, in: scene, shown: restoring)
        hovered = nil
        if restoring && removed.isEmpty { viewingHidden = false; query = "" }
    }

    private var commandList: some View {
        let entries = viewingHidden ? removed : visible
        return VStack(spacing: 0) {
            HStack(spacing: 17) {
                filterButton(false, count: visible.count)
                filterButton(true, count: removed.count)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(L10n.tr("搜索操作"), text: $query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain).accessibilityLabel(L10n.tr("清空搜索"))
                    }
                }.font(.system(size: 12)).frame(maxWidth: 104)
            }.overlay(alignment: .bottom) { Divider() }
            let matches = entries.filter { query.isEmpty || L10n.tr($0.label).localizedCaseInsensitiveContains(query) }
            if matches.isEmpty {
                Text(query.isEmpty ? (viewingHidden ? L10n.tr("暂无隐藏操作") : L10n.tr("访达操作已全部隐藏")) : L10n.tr("没有匹配的操作"))
                    .foregroundStyle(.secondary).padding(.top, 24)
            }
            ForEach(matches) { item in
                let hot = hovered == item.id
                let action = viewingHidden ? L10n.tr("恢复") : L10n.tr("隐藏")
                Button { toggleItem(item) } label: {
                    HStack(spacing: 6) {
                        Text(L10n.tr(item.label)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        if item.id == FinderMenuPolicy.visibilityID && !hot && !viewingHidden {
                            Text("⇧⌘.").foregroundStyle(.secondary)
                        }
                        if hot || viewingHidden {
                            Label(action, systemImage: viewingHidden ? "arrow.uturn.backward" : "eye.slash")
                                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(SettingsPalette.accent)
                        }
                    }.padding(.horizontal, 8).frame(height: 30)
                        .background(hot ? SettingsPalette.accent.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).font(.system(size: 12.5))
                    .accessibilityLabel(Text(action + " " + L10n.tr(item.label)))
                    .onHover { inside in if inside { hovered = item.id } else if hot { hovered = nil } }
                Divider().opacity(0.38).padding(.horizontal, 8)
            }
        }.frame(maxWidth: .infinity)
    }


    private var preview: some View {
        VStack(spacing: 12) {
            HStack(spacing: 5) {
                Image(systemName: policy.enabled ? "icloud.fill" : "folder.fill").foregroundStyle(.blue)
                Text((policy.enabled ? "iCloud  /  " : L10n.tr("访达扩展") + "  /  ") + (scene == .archive ? "资料.zip" : scene.title)).fontWeight(.medium)
                Spacer()
            }.font(.system(size: 11.5))
            VStack(spacing: 1) {
                let extra = FinderMenuPolicy.visibilityIDs(in: scene)
                let native = visible.filter { !extra.contains($0.id) }
                ForEach(policy.enabled ? native : []) { item in
                    menuLine(L10n.tr(item.label), submenu: item.submenu, image: item.id == "移到废纸篓" ? NSImage(systemSymbolName: "trash", accessibilityDescription: nil) : nil)
                        .background(hovered == item.id ? SettingsPalette.accent.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 5))
                }
                let actions = tools
                if policy.enabled && !native.isEmpty && !actions.isEmpty { Divider().padding(.vertical, 4) }
                ForEach(actions, id: \.self) { item in
                    menuLine(item.title, submenu: item.submenu != nil, image: item.image)
                }
                ForEach(policy.enabled ? visible.filter { extra.contains($0.id) } : []) { item in
                    let symbol = item.submenu ? "eye.square" : (previewHidden ? "eye.slash" : "eye")
                    let line = menuLine(L10n.tr(item.label), submenu: item.submenu,
                                        image: settings.showIcons ? NSImage(systemSymbolName: symbol, accessibilityDescription: nil) : nil)
                        .background(hovered == item.id ? SettingsPalette.accent.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 5))
                    if item.submenu { line }
                    else {
                        Button { previewHidden.toggle() } label: { line.contentShape(Rectangle()) }
                            .buttonStyle(.plain).help(L10n.tr("预览切换隐藏文件后的菜单文字"))
                    }
                }
                if policy.enabled {
                    Divider().padding(.vertical, 4)
                    menuLine(L10n.tr("访达原菜单…"), submenu: false)
                } else if actions.isEmpty { Text(L10n.tr("暂无操作")).foregroundStyle(.secondary) }
            }.padding(7)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1)))
                .shadow(color: Color.black.opacity(0.1), radius: 8, y: 3)
                .padding(.horizontal, 9)
        }.padding(14).frame(maxWidth: .infinity)
            .background(SettingsPalette.accent.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
    }

    private func menuLine(_ title: String, submenu: Bool, image: NSImage? = nil) -> some View {
        HStack(spacing: 6) {
            if let image { Image(nsImage: image).frame(width: 15) }
            Text(title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if submenu { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)) }
        }.font(.system(size: 12.5)).padding(.horizontal, 6).frame(height: 21)
    }
}

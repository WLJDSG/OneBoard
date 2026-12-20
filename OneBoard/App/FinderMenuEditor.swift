import SwiftUI
import AppKit
import OneBoardCore

@MainActor
struct FinderMenuEditor<Actions: View>: View {
    let settings: FinderContextMenuSettings
    let actions: ([FinderActionKind]) -> Actions
    private enum Section { case finder, tools, extensions }
    @State private var section = Section.finder
    private var editingTools: Bool { section == .tools }
    @State private var policy = FinderMenuPolicy.load()
    @State private var scene = FinderScene.background
    @State private var previewProvider = FinderServices()
    @State private var trusted = AXIsProcessTrusted()
    @ObservedObject private var catalog = FinderMenuCatalog.shared

    @State private var previewHidden = FinderMenuController.showsHidden

    private var choices: [FinderMenuChoice] {
        var list = (catalog.samples[scene] ?? []) + (catalog.extensions[scene] ?? [])
        for key in scene.defaults where !list.contains(where: { $0.id == key }) {
            list.append(.init(id: key, label: key, submenu: ["显示", "排序方式", "整理方式", "从 iPhone 或 iPad 导入", "快速操作", "打开方式", "服务", "标签"].contains(key)))
        }
        if scene != .background {
            list.append(.init(id: FinderMenuPolicy.selectionID, label: "所选项目可见性", submenu: true))
        }
        list.append(.init(id: FinderMenuPolicy.visibilityID, label: previewHidden ? "不显示隐藏文件" : "显示隐藏文件"))
        for key in (policy.hidden[scene.rawValue] ?? []).sorted() where !list.contains(where: { $0.id == key }) {
            list.append(.init(id: key, label: (key.hasPrefix("item.") || key.hasPrefix("extension.")) ? L10n.tr("其他已隐藏操作") : key))
        }
        return policy.sorted(list, scene: scene, id: { $0.id })
    }

    @State private var query = ""

    @State private var imageSample = true

    private func sample(image: Bool) -> FinderMenuContext {
        let base = URL(fileURLWithPath: "/iCloud", isDirectory: true)
        let name = scene == .archive ? "资料.zip" : scene == .folder ? "资料" : image ? "照片.png" : "资料.pdf"
        let file = base.appendingPathComponent(name, isDirectory: scene == .folder)
        return FinderMenuContext(targetedURL: base, selectedItemURLs: scene == .background ? [] : [file])
    }

    private var toolKinds: [FinderActionKind] {
        let registry = FeaturePluginRegistry.shared
        let ids = registry.registeredPluginIDs.filter { registry.isActive($0) }
        var available = FinderMenuBuilder.availableActions(context: sample(image: false), enabledPluginIDs: ids)
        if scene == .file {
            available.formUnion(FinderMenuBuilder.availableActions(context: sample(image: true), enabledPluginIDs: ids))
        }
        return settings.actionOrder.filter(available.contains)
    }

    private var tools: [NSMenuItem] {
        previewProvider.actionsMenu(sample(image: imageSample), settings: settings)?.items ?? []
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
                            SettingsSegmentedPicker(selection: $section, options: [
                                SettingsPickerOption(Section.finder, L10n.tr("访达操作")),
                                SettingsPickerOption(Section.tools, L10n.tr("OneBoard 操作")),
                                SettingsPickerOption(Section.extensions, L10n.tr("第三方应用"))
                            ], compact: true)
                            if section == .extensions {
                                Toggle(L10n.tr("收进子菜单"), isOn: $policy.groupExtensions)
                                    .toggleStyle(.switch).controlSize(.small)
                                Text(L10n.tr("服务自动更新。缺少扩展操作时，按住 ⌘ 右键。"))
                                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if editingTools || !policy.enabled {
                            actions(toolKinds)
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
                .onChange(of: section) { _, _ in viewingHidden = false; hovered = nil; query = "" }
                .onChange(of: scene) { _, _ in viewingHidden = false; hovered = nil; query = "" }
            }
        }
        .onChange(of: policy) { _, value in
            value.save()
            trusted = AXIsProcessTrusted()
            FinderMenuController.shared.configure()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            previewHidden = FinderMenuController.showsHidden
            trusted = AXIsProcessTrusted()
        }
    }

    @State private var viewingHidden = false
    @State private var hovered: String?

    private var sectionItems: [FinderMenuChoice] {
        choices.filter { $0.isExtension == (section == .extensions) && FinderMenuPolicy.alternateKeys[$0.id] == nil }
    }

    private func variant(_ id: String) -> String? {
        if let alternate = FinderMenuPolicy.alternateKeys.first(where: { $0.value == id })?.key,
           !policy.shows(alternate, in: scene) { return nil }
        switch id {
        case "在新标签页中打开": return "⌥  " + L10n.tr("在新窗口中打开")
        case "粘贴项目": return "⇧⌥  " + L10n.tr("精确粘贴")
        case "制作副本": return "⇧⌥  " + L10n.tr("精确复制")
        case "快速查看": return "⌥  " + L10n.tr("幻灯片放映")
        case "显示简介": return "⌥  " + L10n.tr("显示检查器")
        case "拷贝": return "⌥  " + L10n.tr("拷贝为路径名称")
        case "压缩": return "⌥  " + L10n.tr("压缩") + "…"
        default: return nil
        }
    }

    private var resetMenu: some View {
        Menu {
            Button(L10n.tr("恢复默认显示和顺序")) {
                policy.reset(scene, extensions: section == .extensions)
                viewingHidden = false
                hovered = nil
                query = ""
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 15)).foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .tint(Color.secondary).help(L10n.tr("更多操作")).accessibilityLabel(L10n.tr("更多操作"))
    }
    private var visible: [FinderMenuChoice] { sectionItems.filter { policy.shows($0.id, in: scene) } }
    private var removed: [FinderMenuChoice] {
        // Older versions let users hide an alternate independently. Keep it restorable.
        choices.filter { item in
            guard item.isExtension == (section == .extensions), !policy.shows(item.id, in: scene) else { return false }
            if let parent = FinderMenuPolicy.alternateKeys[item.id] { return policy.shows(parent, in: scene) }
            return true
        }
    }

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
        if restoring {
            for (alternate, parent) in FinderMenuPolicy.alternateKeys where parent == item.id {
                policy.set(alternate, in: scene, shown: true)
            }
        }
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
                }.font(.system(size: 12)).frame(maxWidth: 94)
                resetMenu
            }.overlay(alignment: .bottom) { Divider() }
            let matches = entries.filter { item in
                query.isEmpty || item.displayTitle.localizedCaseInsensitiveContains(query)
                    || variant(item.id)?.localizedCaseInsensitiveContains(query) == true
            }
            if matches.isEmpty {
                Text(query.isEmpty ? (viewingHidden ? L10n.tr("暂无隐藏操作") : (section == .extensions ? L10n.tr("暂无操作") : L10n.tr("访达操作已全部隐藏"))) : L10n.tr("没有匹配的操作"))
                    .foregroundStyle(.secondary).padding(.top, 24)
            }
            ForEach(matches) { item in
                let hot = hovered == item.id
                let action = viewingHidden ? L10n.tr("恢复") : L10n.tr("隐藏")
                HStack(spacing: 2) {
                    if canMove(item) {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                            .frame(width: 18, height: 28).draggable(item.id)
                    }
                    Button { toggleItem(item) } label: {
                        HStack(spacing: 6) {
                            Text(item.displayTitle).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 4)
                            if let hint = variant(item.id), !hot && !viewingHidden {
                                Text(hint).font(.system(size: 11)).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle).help(hint)
                            }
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
                        .accessibilityLabel(Text(action + " " + item.displayTitle))
                        .onHover { inside in if inside { hovered = item.id } else if hot { hovered = nil } }
                    if section == .finder && !viewingHidden && canMove(item) {
                        placementButton(item)
                    }
                }.dropDestination(for: String.self) { ids, _ in
                    guard canMove(item), let id = ids.first,
                          let source = entries.first(where: { $0.id == id }), canMove(source) else { return false }
                    policy.move(id, to: item.id, scene: scene, keys: choices.map(\.id))
                    return true
                }
                Divider().opacity(0.38).padding(.horizontal, 8)
            }
        }.frame(maxWidth: .infinity)
    }


    private func placementButton(_ item: FinderMenuChoice) -> some View {
        let nested = policy.nested(item.id, in: scene)
        return FinderPlacementButton(title: item.displayTitle, nested: nested) {
            policy.setNested(item.id, in: scene, nested: !nested)
        }
    }

    private func canMove(_ item: FinderMenuChoice) -> Bool {
        FinderMenuPolicy.alternateKeys[item.id] == nil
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
                let shown = choices.filter { policy.shows($0.id, in: scene) }
                let native = shown.filter { !$0.isExtension && canMove($0) && !policy.nested($0.id, in: scene) }
                let extensions = shown.filter { $0.isExtension && catalog.extensions[scene]?.contains($0) == true }
                ForEach(policy.enabled ? native : []) { item in
                    if ["移到废纸篓", "显示简介", "共享"].contains(item.id), item.id != native.first?.id {
                        Divider().padding(.vertical, 4)
                    }
                    if extra.contains(item.id) {
                        let symbol = item.submenu ? "eye.square" : (previewHidden ? "eye.slash" : "eye")
                        let line = menuLine(item.displayTitle, submenu: item.submenu,
                                            image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil))
                            .background(hovered == item.id ? SettingsPalette.accent.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 5))
                        if item.submenu { line }
                        else {
                            Button { previewHidden.toggle() } label: { line.contentShape(Rectangle()) }
                                .buttonStyle(.plain).help(L10n.tr("预览切换隐藏文件后的菜单文字"))
                        }
                    } else {
                        menuLine(item.displayTitle, submenu: item.submenu, image: FinderMenuSymbols.image(item.id))
                            .background(hovered == item.id ? SettingsPalette.accent.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 5))
                    }
                }
                if policy.enabled && shown.contains(where: { policy.nested($0.id, in: scene) }) {
                    menuLine(L10n.tr("更多访达操作"), submenu: true, image: FinderMenuSymbols.image("更多访达操作"))
                }
                if policy.enabled && !extensions.isEmpty {
                    Divider().padding(.vertical, 4)
                    if policy.groupExtensions {
                        menuLine(L10n.tr("第三方应用"), submenu: true, image: FinderMenuSymbols.image("第三方应用"))
                    } else {
                        ForEach(extensions) { item in menuLine(item.label, submenu: item.submenu) }
                    }
                }
                let actions = tools
                if policy.enabled && !native.isEmpty && !actions.isEmpty { Divider().padding(.vertical, 4) }
                ForEach(actions, id: \.self) { item in
                    menuLine(item.title, submenu: item.submenu != nil, image: item.image)
                }
                if policy.enabled {
                    Divider().padding(.vertical, 4)
                    menuLine(L10n.tr("访达原菜单…"), submenu: false, image: FinderMenuSymbols.image("访达原菜单…"))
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
            Image(nsImage: image ?? FinderMenuSymbols.image("") ?? NSImage())
                .resizable().scaledToFit().frame(width: 16, height: 15)
            Text(title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if submenu { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)) }
        }.font(.system(size: 12.5)).padding(.horizontal, 6).frame(height: 21)
    }
}

@MainActor
struct FinderPlacementButton: View {
    let title: String
    let nested: Bool
    let toggle: () -> Void

    var body: some View {
        let placement = nested ? L10n.tr("收进子菜单") : L10n.tr("直接显示")
        Button(action: toggle) {
            Image(systemName: nested ? "arrow.turn.down.right" : "list.bullet.rectangle")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.secondary)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).help(placement)
            .accessibilityHint(nested ? L10n.tr("直接显示") : L10n.tr("收进子菜单"))
            .accessibilityLabel(Text(title + "，" + placement))
    }
}

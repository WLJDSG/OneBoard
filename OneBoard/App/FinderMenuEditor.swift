import SwiftUI
import AppKit
#if !FINDER_PLUGIN
import OneBoardCore
#endif

@MainActor
struct FinderMenuEditor<Actions: View>: View {
    let settings: FinderContextMenuSettings
    let actions: ([FinderActionKind]) -> Actions
    private enum Section { case finder, tools, extensions }
    @State private var section = Section.finder
    private var editingTools: Bool { section == .tools }
    @Binding var trash: Bool
    @State private var trashBackground = false
    @State private var saved = FinderMenuPolicy.load()
    private var policy: FinderMenuPolicy {
        get { trash ? saved.forTrash(scene) : saved }
        nonmutating set {
            if trash { saved.updateTrash(scene, from: newValue) }
            else { saved = newValue }
        }
    }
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
        if scene == .archive { list.removeAll { $0.id == "压缩" } }
        if trash { list.removeAll { FinderMenuPolicy.excludedInTrash.contains($0.id) } }
        return policy.sorted(list, scene: scene, id: { $0.id })
    }

    @State private var query = ""

    @State private var imageSample = true

    private func sample(image: Bool) -> FinderMenuContext {
        let base = URL(fileURLWithPath: "/iCloud", isDirectory: true)
        let name = scene == .archive ? "资料.zip" : scene == .folder ? "资料" : image ? "照片.png" : "资料.pdf"
        let file = base.appendingPathComponent(name, isDirectory: scene == .folder)
        return FinderMenuContext(targetedURL: base, selectedItemURLs: scene == .background ? [] : [file]).forMenu(trash: trash)
    }

    private var sectionOptions: [SettingsPickerOption<Section>] {
        var result = [SettingsPickerOption(Section.finder, L10n.tr("访达操作"))]
        if !trash || !trashBackground { result.append(.init(.tools, L10n.tr("OneBoard 操作"))) }
        result.append(.init(.extensions, L10n.tr("第三方应用")))
        return result
    }

    private var toolKinds: [FinderActionKind] {
        let ids = FinderServices.activeIDs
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
                        Button(L10n.tr("前往开启")) { FinderServices.requestAccessibility() }
                    }
                    Toggle(L10n.tr("自定义访达右键菜单"), isOn: $saved.enabled).toggleStyle(.switch).labelsHidden()
                }.padding(.horizontal, 16).padding(.vertical, 13)
                Divider()
                HStack(alignment: .top, spacing: 18) {
                    VStack(spacing: 10) {
                        if policy.enabled {
                            SettingsSegmentedPicker(selection: $section, options: sectionOptions, compact: true)
                            if section == .extensions {
                                Toggle(L10n.tr("收进子菜单"), isOn: $saved.groupExtensions)
                                    .toggleStyle(.switch).controlSize(.small)
                                Text(L10n.tr("服务自动更新。缺少扩展操作时，按住 ⌘ 右键。"))
                                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if (editingTools || !policy.enabled) && !(trash && trashBackground) {
                            actions(toolKinds)
                        } else {
                            commandList

                        }
                    }.frame(maxWidth: .infinity)
                    VStack(spacing: 12) {
                        SettingsSegmentedPicker(selection: Binding(
                            get: { trash ? "trash" : scene.rawValue },
                            set: { key in
                                trash = key == "trash"
                                scene = FinderScene(rawValue: key) ?? (trashBackground ? .background : .file)
                            }), options: FinderScene.allCases.map { SettingsPickerOption($0.rawValue, $0.title) }
                                + [SettingsPickerOption("trash", L10n.tr("废纸篓"))], compact: true)
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel(editingTools || !policy.enabled ? L10n.tr("预览场景") : L10n.tr("编辑场景"))
                            .accessibilityIdentifier("finder.menu.scenePicker")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        preview
                    }.frame(maxWidth: .infinity)
                }.padding(16)
                .onChange(of: section) { _, _ in viewingHidden = false; hovered = nil; query = "" }
                .onChange(of: trash, initial: true) { _, active in
                    if active { scene = trashBackground ? .background : .file }
                    if active && trashBackground && editingTools { section = .finder }
                    viewingHidden = false
                    query = ""
                }
                .onChange(of: scene) { _, _ in viewingHidden = false; hovered = nil; query = "" }
            }
        }
        .onChange(of: saved) { _, value in
            value.save()
            trusted = AXIsProcessTrusted()
            #if FINDER_PLUGIN
            FinderMenuController.shared.configure()
            #else
            FinderMenuRuntime.shared.refresh()
            #endif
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
        let entries = visible
        let fixed = trash && section == .finder ? FinderMenuController.TrashCommand.commands(for: scene) : []
        return VStack(spacing: 0) {
            HStack(spacing: 17) {
                Text(L10n.tr("已显示") + "  " + String(entries.count + fixed.count)).font(.system(size: 12)).foregroundStyle(.secondary).frame(height: 34)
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
            let filteredHidden = removed.filter { query.isEmpty || $0.displayTitle.localizedCaseInsensitiveContains(query) }
            let pinned = fixed.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
            ForEach(pinned, id: \.symbol) { command in
                HStack(spacing: 10) {
                    Image(systemName: command.symbol).frame(width: 18).foregroundStyle(.secondary)
                    Text(command.title)
                    Spacer()
                    Image(systemName: "lock").foregroundStyle(.secondary).frame(width: 28)
                }.font(.system(size: 12.5)).frame(height: 31)
                    .overlay(alignment: .bottom) { Divider() }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("finder.menu.trash.fixed." + command.symbol)
            }
            if pinned.isEmpty && matches.isEmpty && filteredHidden.isEmpty {
                Text(query.isEmpty ? L10n.tr("暂无操作") : L10n.tr("没有匹配的操作"))
                    .foregroundStyle(.secondary).padding(.top, 20)
            }
            rows(matches, isHidden: false)
            Button { viewingHidden.toggle() } label: {
                HStack {
                    Image(systemName: viewingHidden || !query.isEmpty ? "chevron.down" : "chevron.right")
                    Text(L10n.tr("已隐藏") + "  " + String(filteredHidden.count))
                    Spacer()
                }.font(.system(size: 12)).frame(height: 34).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.secondary).disabled(filteredHidden.isEmpty || !query.isEmpty)
            if viewingHidden || !query.isEmpty { rows(filteredHidden, isHidden: true) }
        }.frame(maxWidth: .infinity)
    }

    private func rows(_ matches: [FinderMenuChoice], isHidden: Bool) -> some View {
        SettingsReorderList(items: matches, title: { $0.displayTitle }, canMove: canMove, onMove: { id, target in
            policy.move(id, to: target, scene: scene, keys: choices.map(\.id))
        }) { item, handle in
            let hot = hovered == item.id
            let action = isHidden ? L10n.tr("恢复") : L10n.tr("隐藏")
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    if canMove(item) {
                        handle
                    }
                    Button { toggleItem(item) } label: {
                        HStack(spacing: 6) {
                            Text(item.displayTitle).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 4)
                            if let hint = variant(item.id), !hot && !isHidden {
                                Text(hint).font(.system(size: 11)).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle).help(hint)
                            }
                            if item.id == FinderMenuPolicy.visibilityID && !hot && !isHidden {
                                Text("⇧⌘.").foregroundStyle(.secondary)
                            }
                            if hot || isHidden {
                                Label(action, systemImage: isHidden ? "arrow.uturn.backward" : "eye.slash")
                                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(SettingsPalette.accent)
                            }
                        }.padding(.horizontal, 8).frame(height: 30)
                            .background(hot ? SettingsPalette.accent.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).font(.system(size: 12.5))
                        .accessibilityLabel(Text(action + " " + item.displayTitle))
                        .onHover { inside in if inside { hovered = item.id } else if hot { hovered = nil } }
                    if !hot && !isHidden {
                        Button { toggleItem(item) } label: { Image(systemName: "eye").frame(width: 22) }
                            .buttonStyle(.plain).help(L10n.tr("隐藏"))
                    }
                    if section == .finder && !isHidden && canMove(item) {
                        placementButton(item)
                    }
                }
                Divider().opacity(0.38).padding(.horizontal, 8)
            }
        }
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
                if trash {
                    Label(L10n.tr("废纸篓"), systemImage: "trash")
                    Spacer()
                    SettingsSegmentedPicker(selection: Binding(get: { trashBackground }, set: {
                        trashBackground = $0
                        if $0 && editingTools { section = .finder }
                        scene = $0 ? .background : .file
                    }), options: [SettingsPickerOption(true, L10n.tr("空白处")), SettingsPickerOption(false, L10n.tr("项目"))], compact: true)
                } else {
                    Image(systemName: policy.enabled ? "icloud.fill" : "folder.fill").foregroundStyle(.blue)
                    Text((policy.enabled ? "iCloud  /  " : L10n.tr("访达扩展") + "  /  ") + (scene == .archive ? "资料.zip" : scene.title)).fontWeight(.medium)
                    Spacer()
                }
            }.font(.system(size: 11.5))
            VStack(spacing: 1) {
                if trash && policy.enabled {
                    let commands = FinderMenuController.TrashCommand.commands(for: scene)
                    ForEach(commands, id: \.symbol) { command in
                        menuLine(command.title, submenu: false, image: NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil))
                    }
                    Divider().padding(.vertical, 4)
                }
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
                if !policy.enabled && actions.isEmpty { Text(L10n.tr("暂无操作")).foregroundStyle(.secondary) }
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

/// Both the standalone editor and the compatibility implementation use these bindings.
@MainActor
struct FinderMenuSettings: View {
    static let changed = Notification.Name("OneBoardFinderMenuSettingsChanged")
    @Binding var settings: FinderContextMenuSettings
    @Binding var trash: Bool

    var body: some View {
        FinderMenuEditor(settings: settings, actions: actionsCard, trash: $trash)
    }

    private enum KnowledgeBaseIndexMode: String, CaseIterable, Identifiable {
        case autoIndex
        case addOnly

        var id: String { rawValue }

        var title: String {
            switch self {
            case .autoIndex: return L10n.tr("立即索引")
            case .addOnly: return L10n.tr("仅加入")
            }
        }
    }

    private var knowledgeBaseIndexModeBinding: Binding<KnowledgeBaseIndexMode> {
        Binding(
            get: { settings.knowledgeBaseAutoIndex ? .autoIndex : .addOnly },
            set: { settings.knowledgeBaseAutoIndex = ($0 == .autoIndex) }
        )
    }

    // MARK: - 第 1 卡：右键菜单项（标题栏内置总开关）

    private func actionsCard(_ items: [FinderActionKind]) -> some View {
        let count = settings.masterEnabled ? items.filter { settings[keyPath: $0.enabledKey] }.count : 0
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(L10n.format("已开启 %@ / %@ 项", String(count), String(items.count)))
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.055), in: Capsule())
                Spacer(minLength: 8)
                Text(L10n.tr("启用"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Toggle(L10n.tr("启用右键菜单"), isOn: $settings.masterEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 9)

            Divider().opacity(0.6)

            SettingsReorderList(items: items, title: actionTitle, onCommit: { ordered in
                settings.reorder(ordered, visible: items)
            }, rowSpacing: 0) { kind, handle in
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        handle
                        actionContent(kind)
                    }
                    if kind != items.last { rowDivider }
                }
            }
            .opacity(settings.masterEnabled ? 1 : 0.48)
            .disabled(!settings.masterEnabled)
        }
    }

    private func actionTitle(_ kind: FinderActionKind) -> String {
        switch kind {
        case .newFile: L10n.tr("新建文件")
        case .terminal: L10n.tr("打开当前目录终端")
        case .copyPath: L10n.tr("复制路径")
        case .ocr: L10n.tr("OCR 识别 / 翻译图片")
        case .knowledgeBase: L10n.tr("加入本地知识库")
        case .pack: L10n.tr("压缩")
        case .extract: L10n.tr("解压")
        case .archivePreview: L10n.tr("查看压缩包内容")
        }
    }

    @ViewBuilder private func actionContent(_ kind: FinderActionKind) -> some View {
        switch kind {
        case .newFile:
            actionRow(kind,
                symbol: "doc.badge.plus",
                color: .orange,
                title: actionTitle(kind),
                isOn: $settings.newFileEnabled
            ) {
                Text(L10n.format("已选 %@ 种", String(settings.enabledFileTypes.count)))
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        case .terminal:
            actionRow(kind,
                symbol: "terminal.fill",
                color: .indigo,
                title: actionTitle(kind),
                isOn: $settings.terminalEnabled
            ) {
                compactEnumPicker(
                    selection: $settings.preferredTerminal,
                    allCases: FinderTerminalApp.allCases,
                    title: \.displayName
                )
            }
        case .copyPath:
            actionRow(kind,
                symbol: "doc.on.clipboard.fill",
                color: .blue,
                title: actionTitle(kind),
                isOn: $settings.copyPathEnabled
            ) {
                compactEnumPicker(
                    selection: $settings.copyPathFormat,
                    allCases: FinderCopyPathFormat.allCases,
                    title: { L10n.tr($0.displayName) }
                )
            }
        case .ocr:
            actionRow(kind,
                symbol: "text.viewfinder",
                color: .teal,
                title: actionTitle(kind),
                isOn: $settings.ocrEnabled
            ) {
                compactEnumPicker(
                    selection: $settings.ocrMode,
                    allCases: FinderOCRMode.allCases,
                    title: { L10n.tr($0.displayName) }
                )
            }
        case .knowledgeBase:
            actionRow(kind,
                symbol: "books.vertical.fill",
                color: .purple,
                title: actionTitle(kind),
                isOn: $settings.knowledgeBaseEnabled
            ) {
                compactEnumPicker(
                    selection: knowledgeBaseIndexModeBinding,
                    allCases: KnowledgeBaseIndexMode.allCases,
                    title: \.title
                )
            }
        case .pack:
            archiveMenuRow(kind, "doc.zipper", $settings.packEnabled)
        case .extract:
            archiveMenuRow(kind, "folder.badge.plus", $settings.extractEnabled)
        case .archivePreview:
            archiveMenuRow(kind, "doc.text.magnifyingglass", $settings.archivePreviewEnabled)
        }
    }

    private func archiveMenuRow(_ kind: FinderActionKind, _ symbol: String, _ enabled: Binding<Bool>) -> some View {
        actionRow(kind, symbol: symbol, color: symbol == "doc.zipper" ? .orange : symbol == "folder.badge.plus" ? .teal : .blue,
                  title: actionTitle(kind), isOn: enabled) { EmptyView() }
    }

    private func actionRow<Accessory: View>(
        _ kind: FinderActionKind,
        symbol: String,
        color: Color,
        title: String,
        isOn: Binding<Bool>,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(spacing: 5) {
            SettingsBadgeIcon(symbol: symbol, color: color, size: 26)
                .opacity(isOn.wrappedValue ? 1 : 0.45)

            Text(title).font(.system(size: 12, weight: .medium))
                .foregroundStyle(isOn.wrappedValue ? SettingsPalette.ink : .secondary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)

            if isOn.wrappedValue {
                accessory()
            }

            FinderPlacementButton(title: title, nested: settings.nestedActions.contains(kind)) {
                if !settings.nestedActions.insert(kind).inserted { settings.nestedActions.remove(kind) }
            }
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
    }

    private var rowDivider: some View {
        Divider()
            .opacity(0.5)
            .padding(.leading, 52)
    }

    private func compactEnumPicker<Value: Hashable>(
        selection: Binding<Value>,
        allCases: [Value],
        title: (Value) -> String
    ) -> some View {
        SettingsDropdownPicker(
            selection: selection,
            options: allCases.map { SettingsPickerOption($0, title($0)) },
            width: 90,
            compact: true
        )
        .accessibilityIdentifier("finder.action.option.\(String(describing: Value.self))")
    }
}

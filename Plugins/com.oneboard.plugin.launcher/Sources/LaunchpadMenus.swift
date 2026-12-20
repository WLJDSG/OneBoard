import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum LaunchpadManagerLink {
    static let plugin = "com.oneboard.plugin.app-uninstaller"
    static var available: Bool { PluginHostBridge.isPluginEnabled(plugin) }
    static func open(_ model: LaunchpadViewModel, app: InstalledAppEntry? = nil) {
        let payload = app.flatMap { try? JSONEncoder().encode(["path": $0.appURL.path, "id": $0.bundleID]) }
        if PluginHostBridge.performPluginAction(pluginID: plugin, action: "openApplicationManager",
            payloadJSON: payload.map { String(decoding: $0, as: UTF8.self) }) != nil {
            model.onDismiss?()
        } else { model.dialog = .message(L10n.tr("请更新并启用应用卸载插件")) }
    }
}

struct LaunchpadOptions: View {
    @ObservedObject var model: LaunchpadViewModel
    var body: some View {
        Menu(L10n.tr("排序方式")) {
            let selected = model.layoutState.sortMode ?? .custom
            Toggle(L10n.tr("自定义"), isOn: Binding(get: { selected == .custom }, set: { _ in model.sortApps(.custom) }))
            ForEach([LaunchpadSort.name, .installed, .used], id: \.self) { mode in
                Divider()
                ForEach([false, true], id: \.self) { reverse in
                    let active = selected == mode && (model.layoutState.sortDescending ?? mode.defaultDescending) == reverse
                    Toggle(mode.title + " · " + (reverse ? L10n.tr("降序") : L10n.tr("升序")),
                           isOn: Binding(get: { active }, set: { _ in model.sortApps(mode, descending: reverse) }))
                }
            }
        }
        Button(L10n.tr("AI 排版…")) { model.prepareGrouping() }
        if LaunchpadManagerLink.available {
            Button(L10n.tr("应用管理…")) { LaunchpadManagerLink.open(model) }
        }
        Divider()
        Menu(L10n.tr("显示方式")) {
            Toggle(L10n.tr("图标网格"), isOn: Binding(get: { !model.listMode }, set: { _ in model.listMode = false }))
            Toggle(L10n.tr("应用列表"), isOn: Binding(get: { model.listMode }, set: { _ in model.listMode = true }))
            Divider()
            ForEach([6, 7, 8], id: \.self) { c in
                let text = [L10n.tr("宽松"), L10n.tr("标准"), L10n.tr("紧凑")][c - 6] + "  \(c) × \(c - 2)"
                Toggle(text, isOn: Binding(get: { model.columns == c && model.rows == c - 2 },
                                           set: { _ in model.listMode = false; model.updateGrid(columns: c, rows: c - 2) }))
            }
            Menu(L10n.tr("自定义行列")) {
                Picker(L10n.tr("列数"), selection: Binding(get: { model.columns }, set: {
                    model.listMode = false
                    model.updateGrid(columns: $0, rows: model.rows)
                })) {
                    ForEach(LaunchpadLayoutState.columnsRange, id: \.self) { Text(L10n.format("%@ 列", String($0))).tag($0) }
                }
                Picker(L10n.tr("行数"), selection: Binding(get: { model.rows }, set: {
                    model.listMode = false
                    model.updateGrid(columns: model.columns, rows: $0)
                })) {
                    ForEach(LaunchpadLayoutState.rowsRange, id: \.self) { Text(L10n.format("%@ 行", String($0))).tag($0) }
                }
            }
            Divider()
            Toggle(L10n.tr("显示数字编号（1–9）"), isOn: $model.numbered)
        }
        Menu(L10n.tr("外观与壁纸")) {
            ForEach(["", "dusk", "bay", "night"], id: \.self) { choice in
                let titles = ["": L10n.tr("跟随桌面"), "dusk": L10n.tr("暮色"), "bay": L10n.tr("海湾"), "night": L10n.tr("深空")]
                Toggle(titles[choice] ?? choice, isOn: Binding(get: { model.wallpaper == choice }, set: { _ in model.wallpaper = choice }))
            }
            if model.wallpaper.hasPrefix("/") {
                Toggle(URL(fileURLWithPath: model.wallpaper).lastPathComponent, isOn: .constant(true))
            }
            Divider()
            Button(L10n.tr("选择图片…")) {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.image]
                panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
                panel.begin { result in
                    if result == .OK, let path = panel.url?.path { model.wallpaper = path }
                }
            }
        }
    }
}

struct LaunchpadFolderMenu: View {
    let model: LaunchpadViewModel
    let folder: LaunchpadFolder
    var body: some View {
        Button(L10n.tr("打开文件夹")) { model.openFolder(folder) }
        Button(L10n.tr("重命名文件夹")) { model.openFolder(folder); model.requestFolderTitleEdit() }
        Button(L10n.tr("解散文件夹")) { model.dissolveFolder(folder.id) }
    }
}

struct LaunchpadAppMenu: View {
    let model: LaunchpadViewModel
    let id: String
    var folderID: UUID?
    var body: some View {
        if let app = model.appEntry(for: id) {
            Button(L10n.format("打开 %@", model.displayName(id))) { model.launchApp(bundleID: id) }
            if let folderID {
                Button(L10n.tr("移出文件夹")) { model.moveAppOutOfFolder(bundleID: id, folderID: folderID) }
            }
            Button(L10n.tr("在 Finder 中显示")) { model.revealInFinder(bundleID: id) }
            Button(L10n.tr("显示简介")) {
                let board = NSPasteboard.withUniqueName()
                board.writeObjects([app.appURL as NSURL])
                board.setPropertyList([app.appURL.path], forType: .init("NSFilenamesPboardType"))
                if NSPerformService("Finder/Show Info", board) { model.onDismiss?() }
                else { model.dialog = .message(L10n.tr("无法打开访达简介")) }
                board.releaseGlobally()
            }
            Button(L10n.tr("添加到程序坞")) { model.dialog = .dock(app) }
            Button(L10n.tr("重命名…")) { model.dialog = .alias(id) }
            if model.isAppRunning(bundleID: id) {
                Button(L10n.tr("退出应用")) { model.quitApp(bundleID: id) }
            }
            Divider()
            Button(L10n.tr("从启动台隐藏")) { model.hideApp(bundleID: id) }
            if app.removable && LaunchpadManagerLink.available {
                Button(L10n.tr("卸载应用…"), role: .destructive) { LaunchpadManagerLink.open(model, app: app) }
            }
        }
    }
}

enum LaunchpadDock {
    static func append(_ app: InstalledAppEntry, tiles: [[String: Any]]) -> [[String: Any]]? {
        for tile in tiles {
            guard let data = tile["tile-data"] as? [String: Any] else { continue }
            if data["bundle-identifier"] as? String == app.bundleID { return nil }
            if let file = data["file-data"] as? [String: Any], let value = file["_CFURLString"] as? String,
               URL(string: value)?.standardizedFileURL.path == app.appURL.standardizedFileURL.path { return nil }
        }
        let file: [String: Any] = ["_CFURLString": app.appURL.absoluteString, "_CFURLStringType": 15]
        let data: [String: Any] = ["file-data": file, "file-label": app.localizedName, "bundle-identifier": app.bundleID, "file-type": 41]
        return tiles + [["tile-type": "file-tile", "tile-data": data]]
    }

    static func add(_ app: InstalledAppEntry) async -> Bool {
        #if ONEBOARD_MAC_APP_STORE
        return false
        #else
        let domain = "com.apple.dock" as CFString
        let key = "persistent-apps" as CFString
        guard CFPreferencesAppSynchronize(domain),
              !CFPreferencesAppValueIsForced(key, domain),
              let current = CFPreferencesCopyAppValue(key, domain) as? [[String: Any]] else { return false }
        guard let updated = append(app, tiles: current) else { return true }
        CFPreferencesSetAppValue(key, updated as CFArray, domain)
        guard CFPreferencesAppSynchronize(domain) else { return false }
        _ = await MainActor.run {
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.terminate()
        }
        return true
        #endif
    }
}

struct LaunchpadDialogView: View {
    @ObservedObject var model: LaunchpadViewModel
    let dialog: LaunchpadDialog
    @State private var name = ""
    @FocusState private var focused: Bool
    var body: some View {
        ZStack {
            Color.black.opacity(0.48).onTapGesture { model.cancelDialog() }
            VStack(alignment: .leading, spacing: 16) {
                switch dialog {
                case .alias(let id):
                    Text(L10n.tr("启动台显示名称")).font(.headline)
                    TextField(model.appEntry(for: id)?.localizedName ?? id, text: $name)
                        .focused($focused).textFieldStyle(.roundedBorder)
                        .onAppear { name = model.displayName(id); focused = true }
                    buttons(L10n.tr("保存")) { model.setAlias(name, id: id); model.cancelDialog() }
                case .dock(let app):
                    Text(L10n.format("将 %@ 添加到程序坞并重新启动程序坞？", app.localizedName))
                    buttons(L10n.tr("添加到程序坞")) {
                        model.cancelDialog()
                        Task {
                            if !(await LaunchpadDock.add(app)) { model.dialog = .message(L10n.tr("无法更新程序坞")) }
                        }
                    }
                case .confirmAI:
                    groupingHeader(L10n.tr("AI 排版"))
                    groupingControls
                case .waiting:
                    HStack(spacing: 14) {
                        Image(systemName: "sparkles").font(.system(size: 21)).frame(width: 42, height: 42)
                            .background(LinearGradient(colors: [.blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 5) {
                            let count = model.groupingSnapshot?.groupingIDs(includeFolders: model.regroupAll).count ?? 0
                            Text(L10n.format("正在整理 %@ 个应用", String(count))).font(.system(size: 16, weight: .semibold))
                            Text(L10n.tr("完成后可预览分组")).foregroundStyle(.secondary)
                        }
                        Spacer()
                        ProgressView().controlSize(.small)
                        Button(L10n.tr("取消")) { model.cancelDialog() }.controlSize(.regular)
                    }
                case .preview(let groups):
                    groupingHeader(L10n.tr("分组预览"), subtitle: L10n.format("将 %@ 个应用整理到 %@ 个文件夹",
                        String(groups.reduce(0) { $0 + $1.appBundleIDs.count }), String(groups.count)))
                    Text(model.regroupAll ? L10n.tr("应用后将替换已有文件夹") : L10n.tr("保留已有文件夹"))
                        .font(.caption).foregroundStyle(.secondary)
                    LaunchpadGroupPreview(model: model, groups: groups)
                    HStack {
                        Spacer()
                        Button(L10n.tr("返回")) { model.dialog = .confirmAI }
                        Button(L10n.tr("应用分组")) { model.applyGroups(groups) }.buttonStyle(.borderedProminent)
                    }
                case .message(let message):
                    Text(message)
                    Button(L10n.tr("好")) { model.cancelDialog() }.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }.controlSize(.large).padding(24).frame(width: dialogWidth)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.18)))
                .shadow(color: .black.opacity(0.25), radius: 25, y: 10)
        }.foregroundStyle(.white).environment(\.colorScheme, .dark)
    }

    private var dialogWidth: CGFloat {
        if case .preview = dialog { return 670 }
        if case .waiting = dialog { return 390 }
        return 436
    }

    private func groupingHeader(_ title: String, subtitle: String? = nil) -> some View {
        HStack(spacing: 13) {
            Image(systemName: "sparkles").font(.system(size: 23))
                .frame(width: 44, height: 44)
                .background(LinearGradient(colors: [.blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 19, weight: .semibold))
                Text(subtitle ?? L10n.tr("按功能整理应用")).foregroundStyle(.secondary)
            }
            Spacer()
            Button { model.cancelDialog() } label: {
                Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
            }.buttonStyle(.plain).accessibilityLabel(L10n.tr("关闭"))
        }
    }

    @ViewBuilder private var groupingControls: some View {
        let available = !model.groupingModels.isEmpty
        if available {
            HStack {
                Text(L10n.tr("使用模型"))
                Spacer()
                PluginAIModelPicker(selection: $model.groupingSelection, options: model.groupingModels)
                    .frame(width: 260)
            }.padding(12).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            Toggle(L10n.tr("重新整理全部应用"), isOn: $model.regroupAll).toggleStyle(.switch).controlSize(.small)
                .onChange(of: model.regroupAll) { _, _ in model.groupingError = nil }
            Text(model.regroupAll
                ? L10n.tr("将所有可见应用的名称发送给所选模型。应用分组后会替换已有文件夹。")
                : L10n.tr("生成预览时会将未分组的应用名称发送给所选模型。确认后才会调整布局。"))
                .foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            if let error = model.groupingError {
                Text(error).foregroundStyle(.orange).lineLimit(4).textSelection(.enabled)
            }
        } else {
            Text(model.groupingHubDisabled ? L10n.tr("请先在插件设置中启用 AI 模型插件。") : L10n.tr("请先在模型设置中添加可用模型。"))
        }
        HStack(spacing: 12) {
            Button(model.groupingHubDisabled ? L10n.tr("插件设置…") : L10n.tr("模型设置…")) {
                let tab = model.groupingHubDisabled ? "plugins" : "aiModels"
                model.cancelDialog()
                model.onDismiss?()
                PluginHostBridge.openSettings(tab: tab)
            }.buttonStyle(.plain).foregroundStyle(.cyan)
            Spacer()
            Button(L10n.tr("取消")) { model.cancelDialog() }
            if available {
                Button(L10n.tr("生成预览")) { model.generateGroups() }
                    .buttonStyle(.borderedProminent).disabled(model.groupingSelection.isEmpty)
            }
        }
    }

    private func buttons(_ title: String, perform: @escaping () -> Void) -> some View {
        HStack {
            Button(L10n.tr("取消")) { model.cancelDialog() }.keyboardShortcut(.cancelAction)
            Spacer()
            Button(title, action: perform).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
    }
}

private struct LaunchpadGroupPreview: View {
    let model: LaunchpadViewModel
    let groups: [LaunchpadFolder]
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(groups) { folder in
                    if folder.id != groups.first?.id { Divider() }
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(folder.name).font(.headline).lineLimit(2).help(folder.name)
                            Text(L10n.format("%@ 个应用", String(folder.appBundleIDs.count))).font(.caption).foregroundStyle(.secondary)
                        }.frame(width: 106, alignment: .leading).padding(.top, 10)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 10) {
                            ForEach(folder.appBundleIDs, id: \.self) { id in
                                VStack(spacing: 3) {
                                    if let icon = model.appIcon(for: id) {
                                        Image(nsImage: icon).resizable().scaledToFit().frame(width: 48, height: 48)
                                    } else {
                                        Image(systemName: "app.dashed").frame(width: 48, height: 48)
                                    }
                                    Text(model.displayName(id)).font(.system(size: 11)).lineLimit(1)
                                }.help(model.displayName(id))
                            }
                        }
                    }.padding(.vertical, 9)
                }
            }.padding(.horizontal, 16)
        }.hideAppKitScrollIndicators().frame(height: 346)
            .background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 16))
    }
}

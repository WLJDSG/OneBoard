import AppKit
import GRDB
import OneBoardCore
import OneBoardPersistence

/// 向核心层注入系统会话状态与本机选择器。客户端不能通过 MCP 枚举候选数据。
@MainActor final class OneBoardToolAccess {
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var locked = false
    private var sleeping = false
    private var inactive = false
    private var controller: ToolAccessController { .shared }

    private var unavailable: Bool {
        guard let values = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return locked || inactive || sleeping || values["CGSSessionScreenIsLocked"] as? Bool == true
            || values[kCGSessionOnConsoleKey as String] as? Bool == false
    }

    func start() {
        let distributed = DistributedNotificationCenter.default()
        let workspace = NSWorkspace.shared.notificationCenter
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.locked = true }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.locked = false }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.inactive = true }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.inactive = false }
        observe(workspace, NSWorkspace.willSleepNotification) { $0.sleeping = true }
        observe(workspace, NSWorkspace.didWakeNotification) { $0.sleeping = false }
        HostCapabilityRouter.uiAction = { action, args in
            switch action {
            case "host.open":
                let target = args["target"] as? String ?? "settings"
                if target == "remoteDesktop" {
                    guard InstalledPluginStore.shared.canRunFeature(PanelTool.remoteID) else { return false }
                    SettingsWindowManager.shared.show(pageID: SettingsView.remoteSettingsID)
                    return true
                }
                let tabMap: [String: SettingsTab] = [
                    "settings": .general, "general": .general, "plugins": .plugins,
                    "shortcuts": .hotkeys, "menuBar": .menuLayout, "files": .files,
                    "schedule": .schedule, "clipboard": .history, "screenshot": .screenshotHistory,
                    "ai": .aiModels, "network": .gateway, "appearance": .appearance,
                    "authorization": .authorization, "backup": .iCloud, "apps": .appManager,
                ]
                guard let tab = tabMap[target] else { return false }
                SettingsWindowManager.shared.show(selectedTab: tab)
                return true
            case "host.set_appearance":
                let raw = args["mode"] as? String ?? "system"
                let mode: AppAppearance = raw == "light" ? .light : (raw == "dark" ? .dark : .system)
                UserDefaults.standard.set(mode.rawValue, forKey: AppAppearance.storageKey)
                AppAppearance.applySaved()
                return true
            default:
                return false
            }
        }
        HostCapabilityRouter.hostBridge = { action, args in
            try Self.handleHostBridge(action: action, args: args)
        }
        controller.start(paused: unavailable, items: { subject, domain, record in
            // 官方待办沿用 PluginSQLiteDatabase 的历史文件，宿主数据库中的同名表不属于此路由。
            let file = AppStoragePaths.applicationSupportRoot.appendingPathComponent("oneboard.db")
            return try await Self.items(at: file, subject: subject, domain: domain, record: record)
        }, itemsFiltered: { subject, domain, record, completed, limit, offset in
            let file = AppStoragePaths.applicationSupportRoot.appendingPathComponent("oneboard.db")
            return try await Self.items(at: file, subject: subject, domain: domain, record: record,
                                        completed: completed, limit: limit, offset: offset)
        }, reminders: {
            guard UserDefaults.standard.bool(forKey: Constants.UserDefaultsKeys.todoSyncWithAppleReminders)
            else { return .local }
            return PermissionManager.shared.hasRemindersPermission ? .synced : .missingPermission
        }, present: {
            SettingsWindowManager.shared.show(selectedTab: .authorization)
        })
    }

    private static var hostSettingsRevision: Int = 0
    private static var hostMenuRevision: Int = 0

    static func handleHostBridge(action: String, args: [String: Any]) throws -> [String: Any] {
        switch action {
        case "finder.extensionRegistered":
            return ["registered": true]
        case "finder.templates":
            let templates = FinderFileKind.allCases.map { ["id": $0.rawValue, "title": $0.title] }
            return ["templates": Array(templates.prefix(50))]
        case "ai.quota":
            guard InstalledPluginStore.shared.canRunFeature("com.oneboard.plugin.ai-hub"),
                  let snap = WidgetSnapshotStore.loadQuota() else {
                return ["available": false, "stale": true, "items": []]
            }
            let iso = ISO8601DateFormatter()
            let stale = Date().timeIntervalSince(snap.updatedAt) > 1800
            let items: [[String: Any]] = snap.items.flatMap { vendor in
                vendor.rings.map { ring -> [String: Any] in
                    let rawLabel = vendor.vendorTitle.isEmpty ? ring.label : "\(vendor.vendorTitle) · \(ring.label)"
                    var obj: [String: Any] = ["label": String(rawLabel.prefix(64)), "percent": max(0, min(100, ring.percent))]
                    if let period = ring.period { obj["period"] = String(period.prefix(32)) }
                    return obj
                }
            }.prefix(20).map { $0 }
            return ["available": true, "updatedAt": iso.string(from: snap.updatedAt), "stale": stale, "items": items]
        case "theme.catalog":
            let mgr = OneBoardThemeManager.shared
            let themes: [[String: Any]] = mgr.availableThemes.prefix(100).map { theme in
                ["id": String(theme.id.prefix(128)), "name": String(theme.name.prefix(128)), "isBuiltin": mgr.isBuiltinTheme(theme.id)]
            }
            return ["activeThemeID": mgr.activeThemeID, "revision": mgr.revision, "themes": themes]
        case "theme.preview":
            let mgr = OneBoardThemeManager.shared
            let id = args["themeID"] as? String ?? ""
            let cancel = args["cancel"] as? Bool ?? false
            if cancel {
                mgr.cancelDraft()
                return ["previewing": false, "themeID": id]
            }
            guard let target = mgr.availableThemes.first(where: { $0.id == id }) else {
                throw AutomationFailure(.invalidInput)
            }
            mgr.beginEditingDraft(basedOn: target)
            return ["previewing": true, "themeID": id]
        case "theme.apply":
            let mgr = OneBoardThemeManager.shared
            let id = args["themeID"] as? String ?? ""
            guard let expected = args["expectedRevision"] as? Int, expected == mgr.revision else {
                throw AutomationFailure(.conflict)
            }
            guard mgr.availableThemes.contains(where: { $0.id == id }) else {
                throw AutomationFailure(.invalidInput)
            }
            mgr.selectTheme(id: id)
            return ["activeThemeID": mgr.activeThemeID, "revision": mgr.revision]
        case "theme.validate":
            guard let path = args["path"] as? String else { throw AutomationFailure(.invalidInput) }
            let url = URL(fileURLWithPath: path)
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                throw AutomationFailure(.invalidInput)
            }
            guard data.count <= 2_000_000 else {
                throw AutomationFailure(.invalidInput)
            }
            let ext = url.pathExtension.lowercased()
            if ext == "css" {
                let text = String(decoding: data, as: UTF8.self)
                let parsed = OneBoardCSSCompiler.parse(text, onto: OneBoardThemeManager.shared.activeTheme)
                let diags = parsed.diagnostics.prefix(50).map { "L\($0.line): \($0.message)" }
                return ["valid": parsed.diagnostics.isEmpty, "format": "css", "diagnostics": diags, "warnings": []]
            } else if ext == "json" {
                do {
                    let decoded = try JSONDecoder().decode(OneBoardThemeDefinition.self, from: data)
                    var warnings: [String] = []
                    let themeDir = url.deletingLastPathComponent()
                    let fm = FileManager.default
                    func checkAsset(_ rel: String, label: String) {
                        let clean = rel.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        if clean.hasPrefix("/") || clean.contains("\\") || clean.split(separator: "/").contains("..") {
                            warnings.append(String("不安全相对路径 \(label): \(clean)".prefix(256)))
                            return
                        }
                        let assetURL = themeDir.appendingPathComponent(clean)
                        let vals = try? assetURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
                        if vals?.isSymbolicLink == true {
                            warnings.append(String("资源禁止使用符号链接 \(label): \(clean)".prefix(256)))
                        } else if !fm.fileExists(atPath: assetURL.path) || vals?.isRegularFile != true {
                            warnings.append(String("缺失资源 \(label): \(clean)".prefix(256)))
                        }
                    }
                    if let wp = decoded.background.wallpaperRelativePath { checkAsset(wp, label: "background.wallpaper") }
                    if let dwp = decoded.background.darkWallpaperRelativePath { checkAsset(dwp, label: "background.darkWallpaper") }
                    if let mascot = decoded.background.mascotRelativePath { checkAsset(mascot, label: "background.mascot") }
                    for (tid, spec) in decoded.customIcons where spec.kind == .image {
                        checkAsset(spec.value, label: "icon.\(tid)")
                    }
                    for st in decoded.stickers {
                        if st.kind == .image { checkAsset(st.value, label: "sticker.\(st.id)") }
                        if st.layer == .aboveContent {
                            warnings.append(String("贴纸 \(st.id) 位于 aboveContent，建议改用 behindContent 防止遮挡控件".prefix(256)))
                        }
                    }
                    if let headerBg = decoded.roleOverrides["pageHeaderBar"]?.backgroundHex, !headerBg.isEmpty {
                        warnings.append("roleOverrides.pageHeaderBar 设置了背景色，在壁纸上可能形成割裂横条")
                    }
                    return ["valid": true, "format": "json", "diagnostics": [], "warnings": Array(warnings.prefix(50))]
                } catch {
                    let detail = Self.describeDecodingError(error)
                    return ["valid": false, "format": "json", "diagnostics": [String(detail.prefix(256))], "warnings": []]
                }
            }
            return ["valid": false, "format": ext.isEmpty ? "unknown" : ext, "diagnostics": ["仅支持 .css 或 .json 主题文件"], "warnings": []]
        case "theme.get":
            let mgr = OneBoardThemeManager.shared
            let requestedID = (args["themeID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let targetTheme: OneBoardThemeDefinition
            let isDraft: Bool
            if requestedID.isEmpty {
                targetTheme = mgr.effectiveTheme
                isDraft = mgr.draftTheme != nil
            } else if let found = mgr.availableThemes.first(where: { $0.id == requestedID }) {
                targetTheme = found
                isDraft = false
            } else {
                throw AutomationFailure(.invalidInput)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let jsonText = String(decoding: (try? encoder.encode(targetTheme)) ?? Data("{}".utf8), as: UTF8.self)
            let cssText = OneBoardCSSCompiler.serialize(targetTheme)
            var assetNames: [String] = []
            var iconNames: [String] = []
            let fm = FileManager.default
            if let dir = mgr.themeAssetDirectoryURL(for: isDraft ? nil : targetTheme.id) {
                if let list = try? fm.contentsOfDirectory(atPath: dir.appendingPathComponent("assets").path) {
                    assetNames = list.sorted().prefix(200).map { String($0.prefix(256)) }
                }
                if let list = try? fm.contentsOfDirectory(atPath: dir.appendingPathComponent("icons").path) {
                    iconNames = list.sorted().prefix(200).map { String($0.prefix(256)) }
                }
            }
            return [
                "id": String(targetTheme.id.prefix(128)),
                "name": String(targetTheme.name.prefix(128)),
                "isBuiltin": mgr.isBuiltinTheme(targetTheme.id),
                "revision": mgr.revision,
                "isDraft": isDraft,
                "themeJSON": String(jsonText.prefix(262_144)),
                "styleCSS": String(cssText.prefix(262_144)),
                "assets": assetNames,
                "icons": iconNames,
            ]
        case "theme.schema":
            let targets: [[String: Any]] = [
                ("app.brand", "应用品牌图标", "brand"),
                ("app.menubar", "菜单栏主图标", "menubar"),
                ("app.menubar.calendar", "菜单栏日历图标", "menubar"),
                ("app.menubar.macStatus", "菜单栏 Mac 状态图标", "menubar"),
                ("app.menubar.network", "菜单栏网速图标", "menubar"),
                ("menuTool.capture", "抓包工作台", "menuPopover"),
                ("menuTool.tools", "工具箱", "menuPopover"),
                ("menuTool.clipboard", "剪贴板", "menuPopover"),
                ("menuTool.todo", "待办列表", "menuPopover"),
                ("menuTool.files", "文件处理", "menuPopover"),
                ("menuTool.apps", "应用管理", "menuPopover"),
                ("menuTool.newFile", "新建文件", "menuPopover"),
                ("menuTool.history", "截图历史", "menuPopover"),
                ("menuTool.search", "快捷搜索", "menuPopover"),
                ("menuTool.launchpad", "启动台", "menuPopover"),
                ("menuTool.gateway", "网关切换", "menuPopover"),
                ("menuTool.more", "更多工具", "menuPopover"),
                ("menuTool.settings", "设置", "menuPopover"),
                ("about", "关于", "sidebar"),
                ("aiAccounts", "AI 账号", "sidebar"),
                ("aiModels", "AI 模型", "sidebar"),
                ("appManager", "应用管理", "sidebar"),
                ("appSettings", "应用设置", "sidebar"),
                ("appearance", "外观与主题", "sidebar"),
                ("authorization", "授权", "sidebar"),
                ("files", "文件与访达", "sidebar"),
                ("gateway", "网络与连接", "sidebar"),
                ("general", "通用", "sidebar"),
                ("history", "剪贴板", "sidebar"),
                ("hotkeys", "快捷键", "sidebar"),
                ("iCloud", "云同步", "sidebar"),
                ("intelligence", "本地知识库", "sidebar"),
                ("launcher", "启动与交互", "sidebar"),
                ("macStatus", "Mac 状态", "sidebar"),
                ("menuLayout", "菜单栏", "sidebar"),
                ("mouseScrolling", "滚轮增强", "sidebar"),
                ("plugins", "插件市场", "sidebar"),
                ("schedule", "日历与待办", "sidebar"),
                ("screenshotHistory", "截图与录屏", "sidebar"),
                ("storage", "数据与备份", "sidebar"),
                ("translation", "翻译与识图", "sidebar"),
                ("plugin:com.oneboard.plugin.remote-desktop:remoteDesktop", "远程桌面", "sidebar"),
                ("plugin:com.oneboard.plugin.screen-memory:screenMemory", "屏幕记忆", "sidebar"),
                ("plugin:com.oneboard.plugin.theme-studio:appearance", "主题工坊", "sidebar"),
            ].map { ["id": $0.0, "title": $0.1, "category": $0.2] }
            let fonts = NSFontManager.shared.availableFontFamilies.sorted().prefix(80).map { String($0.prefix(128)) }
            let pages = ["sidebar", "appearance", "themeStudio", "menuPopover", "history", "screenshotHistory", "files", "gateway", "launcher", "schedule"]
            let roles = LiveCanvasElementKind.allCases.map(\.rawValue)
            let guidelines = [
                "共享覆写优先使用 8 位半透明 RGBA，或同时提供 darkBackgroundHex / darkBorderColorHex / darkTextColorHex。",
                "装饰贴纸默认 layer=behindContent，角落贴纸建议设置 anchor 与 safeInset 避让顶栏按钮。",
                "所有资源路径必须为相对路径（icons/ 或 assets/），禁止软链接与路径穿越。",
                "修改内置主题草稿保存时会自动另存为 custom.* 副本，不会覆盖内置主题。",
            ]
            return [
                "schemaVersion": OneBoardThemeDefinition.currentSchemaVersion,
                "iconTargets": targets,
                "roles": roles,
                "pages": pages,
                "sampleFonts": Array(fonts),
                "guidelines": guidelines,
            ]
        case "theme.draft_patch":
            let mgr = OneBoardThemeManager.shared
            let cancel = args["cancel"] as? Bool ?? false
            if cancel {
                mgr.cancelDraft()
                return ["previewing": false, "themeID": mgr.activeThemeID, "revision": mgr.revision, "diagnostics": []]
            }
            let baseID = (args["baseThemeID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if mgr.draftTheme == nil || !baseID.isEmpty {
                let baseTheme: OneBoardThemeDefinition
                if !baseID.isEmpty {
                    guard let found = mgr.availableThemes.first(where: { $0.id == baseID }) else {
                        throw AutomationFailure(.invalidInput)
                    }
                    baseTheme = found
                } else {
                    baseTheme = mgr.effectiveTheme
                }
                mgr.beginEditingDraft(basedOn: baseTheme)
            }
            var next = mgr.draftTheme ?? mgr.effectiveTheme
            var diagnostics: [String] = []
            if let themeJSON = args["themeJSON"] as? String, !themeJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                do {
                    next = try JSONDecoder().decode(OneBoardThemeDefinition.self, from: Data(themeJSON.utf8))
                } catch {
                    return [
                        "previewing": mgr.draftTheme != nil,
                        "themeID": next.id,
                        "revision": mgr.revision,
                        "diagnostics": [String(Self.describeDecodingError(error).prefix(256))],
                    ]
                }
            }
            if let css = args["css"] as? String, !css.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let parsed = OneBoardCSSCompiler.parse(css, onto: next)
                next = parsed.theme
                diagnostics.append(contentsOf: parsed.diagnostics.prefix(50).map { "L\($0.line): \($0.message)" })
            }
            mgr.updateDraft(next)
            return [
                "previewing": true,
                "themeID": String(next.id.prefix(128)),
                "revision": mgr.revision,
                "diagnostics": Array(diagnostics.prefix(50)),
            ]
        case "theme.save":
            let mgr = OneBoardThemeManager.shared
            guard let expected = args["expectedRevision"] as? Int, expected == mgr.revision else {
                throw AutomationFailure(.conflict)
            }
            if mgr.draftTheme == nil {
                mgr.beginEditingDraft()
            }
            let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let createCopy = args["createCopy"] as? Bool ?? false
            let apply = args["apply"] as? Bool ?? true
            let previousID = mgr.activeThemeID
            let saved: OneBoardThemeDefinition
            do {
                saved = try mgr.saveDraft(name: (name?.isEmpty == false) ? name : nil, createCopy: createCopy)
            } catch {
                throw AutomationFailure(.invalidInput)
            }
            if !apply && previousID != saved.id {
                mgr.selectTheme(id: previousID, resetOverrides: false)
            }
            return [
                "id": String(saved.id.prefix(128)),
                "name": String(saved.name.prefix(128)),
                "activeThemeID": String(mgr.activeThemeID.prefix(128)),
                "revision": mgr.revision,
            ]
        case "theme.import_asset":
            let mgr = OneBoardThemeManager.shared
            guard let sourcePath = args["sourcePath"] as? String,
                  let kind = args["kind"] as? String else {
                throw AutomationFailure(.invalidInput)
            }
            let url = URL(fileURLWithPath: sourcePath)
            let fm = FileManager.default
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
                throw AutomationFailure(.invalidInput)
            }
            guard let vals = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]),
                  vals.isSymbolicLink != true, vals.isRegularFile == true,
                  (vals.fileSize ?? 0) <= 8_000_000 else {
                throw AutomationFailure(.invalidInput)
            }
            let allowedExt: Set<String> = ["png", "jpg", "jpeg", "webp", "tiff"]
            guard allowedExt.contains(url.pathExtension.lowercased()) else {
                throw AutomationFailure(.invalidInput)
            }
            if mgr.draftTheme == nil {
                mgr.beginEditingDraft()
            }
            var draft = mgr.draftTheme ?? mgr.effectiveTheme
            let rel: String
            do {
                switch kind {
                case "wallpaper":
                    rel = try mgr.stageDraftWallpaper(from: url)
                    draft.background.kind = .wallpaper
                    draft.background.wallpaperRelativePath = rel
                case "darkWallpaper":
                    rel = try mgr.stageDraftDarkWallpaper(from: url)
                    draft.background.kind = .wallpaper
                    draft.background.darkWallpaperRelativePath = rel
                case "mascot":
                    rel = try mgr.stageDraftMascotImage(from: url)
                    draft.background.mascotRelativePath = rel
                case "sticker":
                    rel = try mgr.stageDraftStickerImage(from: url)
                    let sticker = OneBoardCanvasSticker(
                        name: url.deletingPathExtension().lastPathComponent,
                        kind: .image,
                        value: rel,
                        xRatio: 0.88,
                        yRatio: 0.22,
                        width: 96,
                        opacity: 0.9,
                        layer: .behindContent
                    )
                    draft.stickers.append(sticker)
                case "icon":
                    let targetID = ((args["targetID"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !targetID.isEmpty else { throw AutomationFailure(.invalidInput) }
                    rel = try mgr.stageDraftIconImage(from: url, targetID: targetID)
                    draft.customIcons[targetID] = OneBoardCustomIconSpec(kind: .image, value: rel)
                default:
                    throw AutomationFailure(.invalidInput)
                }
            } catch {
                throw AutomationFailure(.invalidInput)
            }
            mgr.updateDraft(draft)
            return [
                "relativePath": String(rel.prefix(256)),
                "kind": String(kind.prefix(32)),
                "previewing": true,
                "revision": mgr.revision,
            ]
        case "host.settings_read":
            let allowed: Set<String> = [
                "app_language", "appAppearance", "calendarShowInMenuBar",
                "launcher.commandPaletteEnabled", "launcher.launchpadEnabled",
                "lanDrop.enabled", "lanDrop.ask",
            ]
            let keys = args["keys"] as? [String] ?? []
            var values: [[String: Any]] = []
            for key in keys {
                guard allowed.contains(key) else { throw AutomationFailure(.denied) }
                let val = UserDefaults.standard.object(forKey: key).map { String(describing: $0) }
                values.append(["key": key, "value": val ?? ""])
            }
            return ["revision": hostSettingsRevision, "values": values]
        case "host.settings_patch":
            let allowed: Set<String> = [
                "app_language", "appAppearance", "calendarShowInMenuBar",
                "launcher.commandPaletteEnabled", "launcher.launchpadEnabled",
                "lanDrop.enabled", "lanDrop.ask",
            ]
            guard let expected = args["expectedRevision"] as? Int, expected == hostSettingsRevision else {
                throw AutomationFailure(.conflict)
            }
            guard let key = args["key"] as? String, allowed.contains(key),
                  let rawValue = args["value"] as? String else {
                throw AutomationFailure(.denied)
            }
            if ["calendarShowInMenuBar", "launcher.commandPaletteEnabled", "launcher.launchpadEnabled", "lanDrop.enabled", "lanDrop.ask"].contains(key) {
                guard rawValue == "true" || rawValue == "false" else { throw AutomationFailure(.invalidInput) }
                UserDefaults.standard.set(rawValue == "true", forKey: key)
            } else {
                UserDefaults.standard.set(rawValue, forKey: key)
            }
            hostSettingsRevision += 1
            let readBack = UserDefaults.standard.object(forKey: key).map { String(describing: $0) } ?? ""
            return ["key": key, "value": readBack, "revision": hostSettingsRevision]
        case "host.menu_update":
            guard let expected = args["expectedRevision"] as? Int, expected == hostMenuRevision else {
                throw AutomationFailure(.conflict)
            }
            guard let order = args["order"] as? [String] else { throw AutomationFailure(.invalidInput) }
            let baseline: Set<String> = [
                "apps", "transfer", "remote", "clipboard", "todo", "tools",
                "files", "capture", "newFile", "history", "search", "launchpad",
                "gateway", "staging", "knowledge", "memory",
            ]
            guard Set(order).count == order.count, Set(order).isSubset(of: baseline) else {
                throw AutomationFailure(.invalidInput)
            }
            UserDefaults.standard.set(order, forKey: "menuBar.customOrder")
            hostMenuRevision += 1
            return ["order": order, "revision": hostMenuRevision]
        case "host.widget_snapshot":
            let kind = args["kind"] as? String ?? ""
            let iso = ISO8601DateFormatter()
            switch kind {
            case "battery":
                guard InstalledPluginStore.shared.canRunFeature("com.oneboard.plugin.system-status"),
                      let snap = WidgetSnapshotStore.loadBattery() else {
                    return ["kind": kind, "available": false, "summary": "暂无授权电量快照"]
                }
                return ["kind": kind, "available": true, "updatedAt": iso.string(from: snap.updatedAt), "summary": "设备数: \(snap.devices.count)"]
            case "quota":
                guard InstalledPluginStore.shared.canRunFeature("com.oneboard.plugin.ai-hub"),
                      let snap = WidgetSnapshotStore.loadQuota() else {
                    return ["kind": kind, "available": false, "summary": "暂无授权额度快照"]
                }
                let ringCount = snap.items.reduce(0) { $0 + $1.rings.count }
                return ["kind": kind, "available": true, "updatedAt": iso.string(from: snap.updatedAt), "summary": "供应商: \(snap.items.count) · 额度项: \(ringCount)"]
            case "schedule":
                guard InstalledPluginStore.shared.canRunFeature("com.oneboard.plugin.todo"),
                      let snap = WidgetSnapshotStore.loadSchedule() else {
                    return ["kind": kind, "available": false, "summary": "暂无授权日程快照"]
                }
                return ["kind": kind, "available": true, "updatedAt": iso.string(from: snap.updatedAt), "summary": "待办: \(snap.pendingCount) · 倒数日: \(snap.countdowns.count)"]
            default:
                throw AutomationFailure(.invalidInput)
            }
        default:
            throw AutomationFailure(.denied)
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         change: @escaping @MainActor @Sendable (OneBoardToolAccess) -> Void) {
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                change(self)
                self.controller.setPaused(self.unavailable)
            }
        }
        tokens.append((center, observer))
    }

    func stop() -> Bool {
        for (center, observer) in tokens { center.removeObserver(observer) }
        tokens.removeAll()
        return controller.shutDown()
    }

    static func describeDecodingError(_ error: Error) -> String {
        guard let dec = error as? DecodingError else {
            return "JSON 主题结构校验失败：\(error.localizedDescription)"
        }
        switch dec {
        case .keyNotFound(let key, let ctx):
            let path = (ctx.codingPath.map(\.stringValue) + [key.stringValue]).joined(separator: ".")
            return "缺少必填字段：\(path)"
        case .typeMismatch(let type, let ctx):
            let path = ctx.codingPath.map(\.stringValue).joined(separator: ".")
            return "字段类型不匹配（\(path) 期望 \(type)）"
        case .valueNotFound(let type, let ctx):
            let path = ctx.codingPath.map(\.stringValue).joined(separator: ".")
            return "字段值为空（\(path) 期望 \(type)）"
        case .dataCorrupted(let ctx):
            let path = ctx.codingPath.map(\.stringValue).joined(separator: ".")
            return "字段格式损坏：\(path.isEmpty ? ctx.debugDescription : path)"
        @unknown default:
            return "JSON 主题结构校验失败"
        }
    }

    @concurrent nonisolated static func items(at file: URL, subject: UUID, domain: UUID,
                                             record: String?, completed: Bool? = nil,
                                             limit: Int = 50, offset: Int = 0) async throws -> [AccessItem] {
        try Task.checkCancellation()
        var info = stat()
        guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid() else { return [] }
        var configuration = Configuration()
        configuration.readonly = true
        configuration.busyMode = .timeout(1)
        let database = try DatabaseQueue(path: file.path, configuration: configuration)
        return try await database.read { db in
            guard try db.tableExists("todo_automation_records") else { return [] }
            let clampedLimit = max(1, min(100, limit))
            let clampedOffset = max(0, offset)
            let rows = try Row.fetchAll(db, sql: """
                SELECT a.publicID, a.revision, t.isCompleted,
                       CASE WHEN ? IS NULL THEN substr(t.text, 1, 160) ELSE t.text END AS title
                FROM todo_automation_records a JOIN todos t ON t.id = a.todoID
                WHERE a.subject = ? AND a.domain = ?
                  AND (? IS NULL OR a.publicID = ?)
                  AND (? IS NULL OR t.isCompleted = ?)
                ORDER BY a.todoID DESC LIMIT ? OFFSET ?
                """, arguments: [
                    record, subject.uuidString, domain.uuidString,
                    record, record,
                    completed, completed.map { $0 ? 1 : 0 },
                    clampedLimit, clampedOffset
                ])
            return rows.map { AccessItem(id: $0["publicID"], title: $0["title"],
                                         completed: $0["isCompleted"], revision: $0["revision"]) }
        }
    }
}

import AppKit
import SwiftUI

private func tr(_ value: String) -> String { PluginHostBridge.localize(value) }
private func sizeLabel(_ bytes: Int64) -> String { bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

struct ApplicationManagerView: View {
    @ObservedObject var model: ApplicationManager
    @State private var permissions = false
    @State private var confirmation = false
    @State private var uninstallReview: AppUninstallScanResult?
    private var uninstall: Bool { uninstallReview != nil }
    @State private var settings = false
    private let tint = Color(red: 0.05, green: 0.57, blue: 0.52)
    private var files: [AppLeftoverItem] { model.result?.leftovers ?? [] }
    private var grants: [AppPermissionItem] { model.result?.permissions ?? [] }
    private var selected: [AppLeftoverItem] { files.filter(\.isSelected) }
    private var selectedPermissions: [AppPermissionItem] { grants.filter { $0.canAutoReset && $0.isSelected } }
    private var summary: String {
        PluginHostBridge.format("已选 %@ 个文件 · %@ 项授权", String(selected.count), String(selectedPermissions.count))
    }

    private var confirmationAction: String {
        guard let uninstallReview else { return tr("清理") }
        if !uninstallReview.leftovers.isEmpty {
            return uninstallReview.permissions.isEmpty
                ? tr("卸载并清理残留")
                : tr("卸载并清理残留与权限")
        }
        if uninstallReview.permissions.isEmpty { return tr("移入废纸篓") }
        return UninstallText.localized("重置权限并卸载", english: "Reset Permissions and Uninstall")
    }

    private func uninstallMessage(_ snapshot: AppUninstallScanResult) -> String {
        var lines: [String] = []
        if !snapshot.unreadablePermissionSources.isEmpty {
            lines.append(UninstallText.localized("部分授权记录无法读取，卸载后可能仍有残留。",
                english: "Some permissions could not be read and may remain after removal."))
        }
        if !snapshot.permissions.isEmpty {
            lines.append("1. " + tr("重置权限"))
            for permission in snapshot.permissions {
                lines.append(permission.displayName + (permission.requiresAdmin ? " · " + tr("需管理员") : ""))
            }
            lines.append("2. " + tr("移入废纸篓"))
        }
        if !snapshot.leftovers.isEmpty {
            lines.append(PluginHostBridge.format("包含 %@ 个关联残留文件（%@）", String(snapshot.leftovers.count), sizeLabel(snapshot.totalBytes)))
        }
        lines.append(snapshot.app.bundleURL.path)
        return lines.joined(separator: "\n")
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 294).background(.primary.opacity(0.035))
            Divider()
            VStack(spacing: 0) {
                if let row = model.selection {
                    header(row)
                    details(row)
                } else {
                    Spacer()
                    if model.loading { ProgressView() }
                    else { Text(tr("没有匹配结果")).foregroundStyle(.secondary) }
                    Spacer()
                }
                Divider()
                footer
            }.frame(maxWidth: .infinity)
        }
        .frame(minWidth: 900, minHeight: 530)
        .font(pluginThemeFont(size: 13))
        .buttonStyle(.plain).tint(tint).background(PluginBackdrop())
        .disabled(model.working)
        .onChange(of: model.selection?.id) { _, _ in permissions = false }
        .onChange(of: model.result?.app.bundleID) { _, id in
            if id != nil && files.isEmpty && !grants.isEmpty { permissions = true }
        }
        .alert(uninstall ? PluginHostBridge.format("将 %@ 移入废纸篓？", model.selection?.title ?? "") : tr("清理所选项目？"),
               isPresented: $confirmation) {
            Button(tr("取消"), role: .cancel) {}
            if let uninstallReview, !uninstallReview.leftovers.isEmpty {
                Button(confirmationAction, role: .destructive) {
                    model.perform(uninstall: true, confirmed: uninstallReview, cleanLeftovers: true)
                }
                Button(tr("仅移入废纸篓")) {
                    model.perform(uninstall: true, confirmed: uninstallReview, cleanLeftovers: false)
                }
            } else {
                Button(confirmationAction, role: .destructive) {
                    model.perform(uninstall: uninstall, confirmed: uninstallReview, cleanLeftovers: false)
                }
            }
        } message: {
            if let uninstallReview { Text(uninstallMessage(uninstallReview)) }
            else {
                Text(([summary] + selected.prefix(8).map(\.displayPath) + selectedPermissions.map(\.displayName)).joined(separator: "\n"))
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(tr("应用管理")).font(.system(size: 20, weight: .bold))
                Spacer()
                Button { model.reload() } label: { Image(systemName: "arrow.clockwise") }.help(tr("刷新应用列表"))
                Button { settings = true } label: { Image(systemName: "gearshape").font(.title3) }
                    .popover(isPresented: $settings) { AppUninstallerSettingsCard().frame(width: 420).padding() }
            }
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(tr("搜索应用"), text: $model.query).textFieldStyle(.plain)
                    .onChange(of: model.query) { _, _ in
                        if !model.loading && !model.visible.contains(where: { $0.id == model.selection?.id }) { model.select(model.visible.first) }
                    }
                if !model.query.isEmpty { Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") } }
            }.padding(9).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
            HStack(spacing: 3) {
                ForEach(ApplicationManager.Scope.allCases, id: \.self) { value in
                    Button { model.changeScope(value) } label: {
                        Text(value.title).font(.system(size: 12, weight: .medium)).padding(.vertical, 5).frame(maxWidth: .infinity)
                            .foregroundStyle(model.scope == value ? tint : .secondary)
                            .background(tint.opacity(model.scope == value ? 0.12 : 0), in: Capsule())
                    }
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(model.visible) { app in
                            Button { model.select(app) } label: {
                                HStack(spacing: 10) {
                                    ManagedIcon(row: app, size: 34)
                                    Text(app.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                        .truncationMode(app.title == app.bundleID ? .middle : .tail)
                                    Spacer()
                                    if let size = model.sizes[app.id] {
                                        Text(sizeLabel(size)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                }.padding(.horizontal, 10).frame(height: 46).contentShape(Rectangle())
                                    .background(tint.opacity(model.selection == app ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 10))
                            }.id(app.id).help(app.bundleID)
                        }
                    }
                }.hideAppKitScrollIndicators()
                .onChange(of: model.selection?.id) { _, id in if let id { proxy.scrollTo(id) } }
            }
        }.padding(18)
    }

    private func header(_ row: ManagedApplication) -> some View {
        VStack(spacing: 20) {
            HStack(spacing: 14) {
                ManagedIcon(row: row, size: 66)
                VStack(alignment: .leading, spacing: 6) {
                    Text(row.title).font(.system(size: 21, weight: .semibold)).lineLimit(1)
                        .textSelection(.enabled)
                    if !row.subtitle.isEmpty {
                        Text(row.subtitle).foregroundStyle(.secondary).font(.callout).lineLimit(1).textSelection(.enabled)
                    }
                }
                Spacer()
                if !row.removed {
                    Button { model.select(row) } label: { Image(systemName: "arrow.clockwise") }.help(tr("重新扫描"))
                    Button { NSWorkspace.shared.activateFileViewerSelecting([row.url]) } label: { Image(systemName: "folder") }.help(row.url.path)
                }
                if row.removable && !row.removed {
                    Button {
                        guard let snapshot = model.result else { return }
                        if let manual = snapshot.permissions.first(where: { !$0.canAutoReset }) {
                            permissions = true
                            model.message = ApplicationCatalog.UninstallIssue.manual([manual.displayName]).localizedDescription
                            return
                        }
                        uninstallReview = snapshot
                        confirmation = true
                    } label: {
                        Label(tr("卸载应用…"), systemImage: "trash").foregroundStyle(.red)
                            .padding(.vertical, 8).padding(.horizontal, 14).background(.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
                    }.disabled(model.scanning || model.result == nil)
                }
            }
            if model.scanning { ProgressView().progressViewStyle(.linear) }
            else if !row.removed || !files.isEmpty { storage(row) }
        }.padding(.horizontal, 28).padding(.vertical, 22)
    }

    private func storage(_ row: ManagedApplication) -> some View {
        let data = files.filter { $0.category != .cachesAndLogs }.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let bytes = [model.sizes[row.id] ?? 0, data, (model.result?.totalBytes ?? 0) - data]
        let colors = [tint, Color.indigo, Color.orange]
        let total = CGFloat(max(1, bytes.reduce(0,+)))
        return VStack(spacing: 10) {
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach((row.removed ? 1 : 0)..<3, id: \.self) { i in colors[i].frame(width: geo.size.width * CGFloat(bytes[i]) / total) }
                }
            }.frame(height: 8).background(.primary.opacity(0.06)).clipShape(Capsule())
            HStack(spacing: 18) {
                ForEach((row.removed ? 1 : 0)..<3, id: \.self) { i in
                    HStack(spacing: 5) {
                        Circle().fill(colors[i]).frame(width: 8, height: 8)
                        Text([tr("应用本体"), tr("应用数据"), tr("缓存与日志")][i]).foregroundStyle(.secondary)
                        Text(sizeLabel(bytes[i])).fontWeight(.medium)
                    }
                }
                Spacer()
            }.font(.callout).help(tr("大小为扫描估算值"))
        }
    }

    private func details(_ row: ManagedApplication) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 24) {
                ForEach([false, true], id: \.self) { key in
                    Button { permissions = key } label: {
                        HStack {
                            Text(key ? tr("隐私授权") : tr("关联文件")).font(.headline)
                            Text(String(key ? grants.count : files.count)).font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.primary.opacity(0.08), in: Capsule())
                        }.padding(.vertical, 10).foregroundStyle(permissions == key ? tint : .secondary)
                            .overlay(alignment: .bottom) { if permissions == key { Rectangle().fill(tint).frame(height: 2) } }
                    }
                }
                Spacer()
                if !permissions && !files.isEmpty {
                    Button(tr(selected.count == files.count ? "取消全选" : "全选")) {
                        let select = selected.count != files.count
                        var snapshot = model.result
                        for i in files.indices { snapshot?.leftovers[i].isSelected = select }
                        model.result = snapshot
                    }.foregroundStyle(tint)
                } else if permissions {
                    let resettable = grants.filter(\.canAutoReset)
                    if !resettable.isEmpty {
                        Button(tr(selectedPermissions.count == resettable.count ? "取消全选" : "全选")) {
                            let select = selectedPermissions.count != resettable.count
                            var snapshot = model.result
                            for i in grants.indices where grants[i].canAutoReset {
                                snapshot?.permissions[i].isSelected = select
                            }
                            model.result = snapshot
                        }.foregroundStyle(tint)
                    }
                }
            }.overlay(alignment: .bottom) { Divider() }
            if row.removed && !permissions && !files.isEmpty {
                Text(tr("请核对应用标识和路径，部分文件可能由其他应用共用。")).font(.callout).foregroundStyle(.secondary)
            }
            if model.result?.missingFullDiskAccess == true {
                Button(tr("部分文件与授权不可见，打开完全磁盘访问设置")) {
                    openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
                }.foregroundStyle(tint)
            }
            ScrollView {
                LazyVStack(spacing: 6) {
                    if !model.scanning && (permissions ? grants.isEmpty : files.isEmpty) {
                        Text(PluginApplicationPolicy.protectedID(row.bundleID) ? tr("受保护的应用") : tr("没有匹配结果"))
                            .foregroundStyle(.secondary).padding(.top, 40)
                    }
                    if permissions { ForEach(grants) { grant in permissionRow(grant) } }
                    else { ForEach(files) { file in fileRow(file) } }
                }
            }.hideAppKitScrollIndicators()
        }.padding(.horizontal, 28)
    }

    private func fileRow(_ file: AppLeftoverItem) -> some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { file.isSelected }, set: { value in
                guard let i = model.result?.leftovers.firstIndex(where: { $0.id == file.id }) else { return }
                model.result?.leftovers[i].isSelected = value
            })).labelsHidden().toggleStyle(.checkbox)
            PluginBadgeIcon(symbol: file.category == .cachesAndLogs ? "internaldrive.fill" : file.category == .launchAgents ? "bolt.fill" : "folder.fill",
                            color: file.category == .cachesAndLogs ? .orange : .indigo, size: 29)
            VStack(alignment: .leading, spacing: 4) {
                Text(file.url.deletingLastPathComponent().lastPathComponent).fontWeight(.medium)
                Text(file.displayPath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(file.formattedSize).monospacedDigit()
            Button { NSWorkspace.shared.activateFileViewerSelecting([file.url]) } label: { Image(systemName: "arrow.up.forward.square") }
        }.padding(.horizontal, 12).frame(height: 56).background(.primary.opacity(0.032), in: RoundedRectangle(cornerRadius: 10))
        .help(file.displayPath)
    }

    private func permissionRow(_ grant: AppPermissionItem) -> some View {
        HStack(spacing: 12) {
            if grant.canAutoReset {
                Toggle("", isOn: Binding(get: { grant.isSelected }, set: { value in
                    guard let i = model.result?.permissions.firstIndex(where: { $0.id == grant.id }) else { return }
                    model.result?.permissions[i].isSelected = value
                })).labelsHidden().toggleStyle(.checkbox)
            }
            Label(grant.displayName, systemImage: grant.symbolName)
            Spacer()
            if grant.canAutoReset && grant.requiresAdmin {
                Text(tr("需管理员"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.12), in: Capsule())
            } else if grant.canAutoReset {
                Text(tr("重置授权")).foregroundStyle(.secondary)
            }
            if !grant.systemSettingsURLString.isEmpty {
                Button(tr("打开设置")) { openSettings(grant.systemSettingsURLString) }.foregroundStyle(tint)
            }
        }.padding(14).background(.primary.opacity(0.032), in: RoundedRectangle(cornerRadius: 10))
    }

    private func openSettings(_ string: String) { if let url = URL(string: string) { NSWorkspace.shared.open(url) } }

    private var footer: some View {
        HStack(spacing: 12) {
            if model.working { ProgressView().controlSize(.small) }
            else if model.cleanupFailed && !model.message.isEmpty && selected.isEmpty && selectedPermissions.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else if !model.message.isEmpty || model.selection != nil {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(tint)
            }
            if !model.message.isEmpty && selected.isEmpty && selectedPermissions.isEmpty {
                Text(model.message).lineLimit(2).help(model.message)
            } else if model.selection != nil {
                Text(summary).lineLimit(2)
            }
            Spacer()
            if !selected.isEmpty {
                Text(sizeLabel(selected.reduce(0) { $0 + $1.sizeBytes })).font(.headline.monospacedDigit())
            }
            Button(tr("清理所选项目…")) { uninstallReview = nil; confirmation = true }
                .buttonStyle(.borderedProminent).tint(tint).controlSize(.large)
                .disabled(selected.isEmpty && selectedPermissions.isEmpty)
        }.padding(.horizontal, 28).frame(height: 66)
    }
}

private struct ManagedIcon: View {
    let row: ManagedApplication
    let size: CGFloat
    @State private var icon: NSImage?
    var body: some View {
        Group {
            if let icon { Image(nsImage: icon).resizable() }
            else if row.removed {
                Text(row.title.prefix(1).uppercased())
                    .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.teal).frame(width: size, height: size)
                    .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: size * 0.23))
                    .accessibilityHidden(true)
            } else { Image(systemName: "app").font(.title2).foregroundStyle(.secondary) }
        }.frame(width: size, height: size)
        .task(id: row.url) {
            icon = nil
            await Task.yield()
            guard !Task.isCancelled else { return }
            let loaded = await ApplicationCatalog.shared.icon(for: row)
            if !Task.isCancelled { icon = loaded }
        }.onDisappear { icon = nil }
    }
}

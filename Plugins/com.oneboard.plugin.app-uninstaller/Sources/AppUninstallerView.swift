import AppKit
import SwiftUI

@MainActor
public final class AppUninstallerWindowManager: NSObject, NSWindowDelegate {
    static let shared = AppUninstallerWindowManager()

    private var panel: NSPanel?

    private override init() {
        super.init()
    }

    func show(result: AppUninstallScanResult) {
        close(restoreFocus: false)

        let contentView = AppUninstallerPopupView(result: result) { [weak self] in
            self?.close()
        }
        let hosting = NSHostingView(rootView: contentView)
        let window = PluginManagedPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 560),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = PluginHostBridge.localize("应用卸载残留清理")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isFloatingPanel = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = hosting
        window.center()
        self.panel = window
        PluginAuxiliaryWindowFocus.registerWindow(window, role: .persistent, windowID: "AppUninstallerPanel")
        PluginAuxiliaryWindowFocus.beginPresentation(window: window, role: .persistent, activateApp: true)
    }

    func close(restoreFocus: Bool = true) {
        guard let current = panel else { return }
        panel = nil
        current.delegate = nil
        current.orderOut(nil)
        current.contentView = nil
        PluginAuxiliaryWindowFocus.endPresentation(window: current, restoreFocus: restoreFocus)
        PluginAuxiliaryWindowFocus.unregisterWindow(current)
    }

    public func windowWillClose(_ notification: Notification) {
        guard let current = panel, (notification.object as? NSWindow) === current else { return }
        panel = nil
        current.delegate = nil
        current.contentView = nil
        PluginAuxiliaryWindowFocus.endPresentation(window: current, restoreFocus: true)
        PluginAuxiliaryWindowFocus.unregisterWindow(current)
    }
}

struct AppUninstallerPopupView: View {
    @State private var result: AppUninstallScanResult
    @State private var isCleaning = false
    @State private var report: AppCleanupReport?
    let onClose: () -> Void

    init(result: AppUninstallScanResult, onClose: @escaping () -> Void) {
        _result = State(initialValue: result)
        self.onClose = onClose
    }

    private var selectedFilesCount: Int {
        result.leftovers.filter(\.isSelected).count
    }

    private var selectedTotalBytes: Int64 {
        result.leftovers.filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    private var selectedPermissionsCount: Int {
        result.permissions.filter { $0.canAutoReset && $0.isSelected }.count
    }

    @State private var appIcon: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: appIcon ?? NSImage(named: NSImage.applicationIconName) ?? NSImage())
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 42, height: 42)
                    .task(id: result.app.bundleID) {
                        let app = result.app
                        appIcon = await ApplicationCatalog.shared.icon(for: ManagedApplication(url: app.bundleURL,
                            bundleID: app.bundleID, title: app.primaryTitle, version: "", removable: false, removed: true))
                    }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("\(result.app.primaryTitle).app")
                            .font(.system(size: 14.5, weight: .semibold))
                            .lineLimit(1)
                        Text(PluginHostBridge.localize("已移入废纸篓"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.12), in: Capsule())
                    }
                    Text(scanSummaryText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 1) {
                    Text(ByteCountFormatter.string(fromByteCount: selectedTotalBytes, countStyle: .file))
                        .font(.system(size: 15, weight: .bold).monospacedDigit())
                        .foregroundStyle(PluginPalette.accent)
                    Text(PluginHostBridge.localize("可释放空间"))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 28)
            .padding(.bottom, 12)

            Divider().opacity(0.5)

            if result.missingFullDiskAccess, report == nil {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    Text(PluginHostBridge.localize("未获得完全磁盘访问权限，可能漏扫最近文档、容器体积与系统隐私权限"))
                        .font(.system(size: 11))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button(PluginHostBridge.localize("重新扫描")) {
                        rescanLeftovers()
                    }
                    .buttonStyle(PluginActionStyle())
                    .controlSize(.small)
                    Button(PluginHostBridge.localize("去授权")) {
                        PluginHostBridge.openFullDiskAccessSettings()
                    }
                    .buttonStyle(PluginActionStyle(prominent: true))
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.10))

                Divider().opacity(0.5)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(AppLeftoverCategory.allCases) { category in
                        let indices = result.leftovers.indices.filter { result.leftovers[$0].category == category }
                        if !indices.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(category.title)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(PluginHostBridge.format("%@ 项", String(indices.count)))
                                        .font(.system(size: 10))
                                        .foregroundStyle(.tertiary)
                                }
                                VStack(spacing: 0) {
                                    ForEach(Array(indices.enumerated()), id: \.element) { offset, idx in
                                        if offset > 0 {
                                            Divider().opacity(0.35).padding(.leading, 30)
                                        }
                                        leftoverRow(index: idx)
                                    }
                                }
                                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(PluginPalette.border))
                            }
                        }
                    }

                    if !result.permissions.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(PluginHostBridge.localize("系统隐私权限（TCC）"))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(PluginHostBridge.format("%@ 项", String(result.permissions.count)))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                            }
                            VStack(spacing: 0) {
                                ForEach(Array(result.permissions.indices), id: \.self) { idx in
                                    if idx > 0 {
                                        Divider().opacity(0.35).padding(.leading, 30)
                                    }
                                    permissionRow(index: idx)
                                }
                            }
                            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(PluginPalette.border))
                        }
                    }

                    if let report {
                        HStack(spacing: 6) {
                            Image(systemName: report.failedPaths.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(report.failedPaths.isEmpty ? .green : .orange)
                            Text(report.summaryText)
                            .font(.system(size: 11.5))
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            

            Divider().opacity(0.5)

            HStack(spacing: 8) {
                Button(selectedFilesCount == result.leftovers.count ? PluginHostBridge.localize("取消全选") : PluginHostBridge.localize("全选文件")) {
                    let target = selectedFilesCount != result.leftovers.count
                    for idx in result.leftovers.indices {
                        result.leftovers[idx].isSelected = target
                    }
                }
                .buttonStyle(PluginActionStyle())
                .disabled(isCleaning || report != nil)

                Text(footerSelectionText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Spacer()

                Button(report == nil ? PluginHostBridge.localize("忽略") : PluginHostBridge.localize("完成")) {
                    onClose()
                }
                .buttonStyle(PluginActionStyle())

                if report == nil {
                    Button(primaryActionTitle) {
                        performCleanup()
                    }
                    .buttonStyle(PluginActionStyle(prominent: true))
                    .disabled(isCleaning || (selectedFilesCount == 0 && selectedPermissionsCount == 0))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
        }
        .frame(width: 560, height: 560)
        .background(PluginPalette.elevated)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
    }

    private var scanSummaryText: String {
        let identifier = result.app.bundleID.isEmpty ? result.app.appName : result.app.bundleID
        let fileCount = result.leftovers.count
        let permCount = result.permissions.count
        if fileCount > 0 && permCount > 0 {
            return PluginHostBridge.format("%@ · 检测到 %@ 处残留文件与 %@ 项权限", identifier, String(fileCount), String(permCount))
        }
        if fileCount > 0 {
            return PluginHostBridge.format("%@ · 检测到 %@ 处残留文件", identifier, String(fileCount))
        }
        if permCount > 0 {
            return PluginHostBridge.format("%@ · 检测到 %@ 项权限", identifier, String(permCount))
        }
        return PluginHostBridge.format("%@ · 未检测到残留文件与权限", identifier)
    }

    private var footerSelectionText: String {
        if selectedPermissionsCount > 0 {
            return PluginHostBridge.format("已选 %@ 文件 · %@ 权限", String(selectedFilesCount), String(selectedPermissionsCount))
        }
        return PluginHostBridge.format("已选 %@ 文件", String(selectedFilesCount))
    }

    private var primaryActionTitle: String {
        if isCleaning {
            return PluginHostBridge.localize("清理中…")
        }
        if selectedFilesCount > 0 && selectedPermissionsCount > 0 {
            return PluginHostBridge.localize("移入废纸篓并重置权限")
        }
        if selectedFilesCount > 0 {
            return PluginHostBridge.localize("移入废纸篓")
        }
        return PluginHostBridge.localize("重置权限")
    }

    private func leftoverRow(index: Int) -> some View {
        let item = result.leftovers[index]
        return HStack(spacing: 8) {
            Toggle("", isOn: $result.leftovers[index].isSelected)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(isCleaning || report != nil)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(item.title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    if item.isSystemLevel {
                        Text(PluginHostBridge.localize("需管理员"))
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.12), in: Capsule())
                    }
                }
                Text(item.displayPath)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            Text(item.formattedSize)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(PluginHostBridge.localize("在访达中显示"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private func permissionRow(index: Int) -> some View {
        let item = result.permissions[index]
        return HStack(spacing: 8) {
            if item.canAutoReset {
                Toggle("", isOn: $result.permissions[index].isSelected)
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .disabled(isCleaning || report != nil)
            } else {
                Image(systemName: "lock.shield")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
                    .frame(width: 14)
            }

            Image(systemName: item.symbolName)
                .font(.system(size: 11.5))
                .foregroundStyle(item.canAutoReset ? PluginPalette.accent : .orange)
                .frame(width: 16)

            Text(item.displayName)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)

            Spacer(minLength: 6)

            Text(item.scopeLabel)
                .font(.system(size: 10))
                .foregroundStyle(item.canAutoReset ? Color.secondary : Color.orange)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background((item.canAutoReset ? Color.primary.opacity(0.06) : Color.orange.opacity(0.12)), in: Capsule())

            if !item.systemSettingsURLString.isEmpty, let url = URL(string: item.systemSettingsURLString) {
                Button(PluginHostBridge.localize("打开设置")) {
                    NSWorkspace.shared.open(url)
                }
                .font(.system(size: 10.5, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(PluginPalette.accent)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private func performCleanup() {
        isCleaning = true
        let snapshot = result
        let includeSystem = UserDefaults.standard.bool(forKey: "app_uninstaller_include_system_library")
        Task {
            let cleanupReport = await Task.detached(priority: .userInitiated) {
                AppLeftoverCleaner.clean(result: snapshot, removedHome: FileManager.default.homeDirectoryForCurrentUser)
            }.value
            await ApplicationCatalog.shared.finishCleanup(snapshot, report: cleanupReport, includeSystem: includeSystem)
            await MainActor.run {
                self.isCleaning = false
                self.report = cleanupReport
                refreshPermissions()
            }
        }
    }

    private func rescanLeftovers() {
        let appInfo = result.app
        let includeSystem = UserDefaults.standard.bool(forKey: "app_uninstaller_include_system_library")
        Task {
            let refreshed = await Task.detached(priority: .userInitiated) {
                let installed = InstalledComponents(home: FileManager.default.homeDirectoryForCurrentUser)
                var scan = AppLeftoverScanner.scan(app: appInfo, includeSystemLibrary: includeSystem)
                scan.leftovers.removeAll { installed.contains(appInfo.bundleID) || installed.protects($0.url) }
                return scan
            }.value
            await MainActor.run {
                self.result = refreshed
            }
        }
    }

    private func refreshPermissions() {
        guard !isCleaning, !result.app.bundleID.isEmpty else { return }
        let bundleID = result.app.bundleID
        Task {
            let refreshed = await Task.detached(priority: .utility) {
                AppLeftoverScanner.scanTCCPermissions(for: bundleID)
            }.value
            guard !isCleaning, result.app.bundleID == bundleID else { return }
            let previous = result
            result.permissions = refreshed
            result.restoreSelections(from: previous)
            if result.isEmpty && !result.missingFullDiskAccess && report == nil {
                await ApplicationCatalog.shared.discardIfEmpty(result)
                onClose()
            }
        }
    }
}

/// 嵌入「设置 → 文件与 Finder」中的应用卸载残留清理设置卡片。
public struct AppUninstallerSettingsCard: View {
    public init() {}
    @AppStorage("app_uninstaller_sentinel_enabled") private var sentinelEnabled = true
    @AppStorage("app_uninstaller_include_system_library") private var includeSystemLibrary = false

    public var body: some View {
        PluginSettingsCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    PluginBadgeIcon(symbol: "trash.circle.fill", color: .red, size: 28)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(PluginHostBridge.localize("应用卸载残留清理"))
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(PluginHostBridge.localize("应用移入废纸篓时自动扫描关联残留"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Button(PluginHostBridge.localize("应用管理…")) { ApplicationManager.shared.show() }
                        .controlSize(.small)
                    Text(sentinelEnabled ? PluginHostBridge.localize("监听中") : PluginHostBridge.localize("已暂停"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(sentinelEnabled ? Color(nsColor: .systemTeal) : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background((sentinelEnabled ? Color(nsColor: .systemTeal) : Color.primary).opacity(0.08), in: Capsule())
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider().opacity(0.5)

                VStack(spacing: 0) {
                    compactToggleRow(PluginHostBridge.localize("移入废纸篓时自动检测残留"), isOn: $sentinelEnabled)
                    Divider().opacity(0.4).padding(.horizontal, 16)
                    compactToggleRow(PluginHostBridge.localize("包含系统目录残留（清理需管理员授权）"), isOn: $includeSystemLibrary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: sentinelEnabled) { _, newValue in
            if newValue {
                AppTrashSentinel.shared.start()
            } else {
                AppTrashSentinel.shared.stop()
            }
        }
    }

    private func compactToggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12.5))
                .lineLimit(1)
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

/// 设置侧栏「应用管理」对应的常规设置页，保留独立应用管理窗口入口。
public struct AppUninstallerSettingsPage: View {
    public init() {}
    @AppStorage("app_uninstaller_sentinel_enabled") private var sentinelEnabled = true
    @AppStorage("app_uninstaller_include_system_library") private var includeSystemLibrary = false

    public var body: some View {
        PluginSettingsForm {
            Section {
                HStack(spacing: 12) {
                    PluginBadgeIcon(symbol: "square.grid.2x2.fill", color: .teal, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(PluginHostBridge.localize("应用管理"))
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(PluginHostBridge.localize("查看应用、卸载与扫描残留"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Text(sentinelEnabled ? PluginHostBridge.localize("监听中") : PluginHostBridge.localize("已暂停"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(sentinelEnabled ? Color(nsColor: .systemTeal) : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background((sentinelEnabled ? Color(nsColor: .systemTeal) : Color.primary).opacity(0.08), in: Capsule())
                    Button(PluginHostBridge.localize("打开应用管理…")) {
                        ApplicationManager.shared.show()
                    }
                    .buttonStyle(PluginActionStyle(prominent: true))
                    .controlSize(.regular)
                }

                Toggle(PluginHostBridge.localize("移入废纸篓时自动检测残留"), isOn: $sentinelEnabled)
                    .onChange(of: sentinelEnabled) { _, newValue in
                        if newValue {
                            AppTrashSentinel.shared.start()
                        } else {
                            AppTrashSentinel.shared.stop()
                        }
                    }

                Toggle(PluginHostBridge.localize("包含系统目录残留（清理需管理员授权）"), isOn: $includeSystemLibrary)
            } header: {
                Text(PluginHostBridge.localize("卸载监听与扫描"))
            }
        }
    }
}

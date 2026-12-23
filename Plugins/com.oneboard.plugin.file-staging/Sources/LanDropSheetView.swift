import AppKit
import SwiftUI

private final class LanDropPanel: PluginManagedPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class LanDropWindowManager: NSObject, NSWindowDelegate {
    static let shared = LanDropWindowManager()
    private var window: LanDropPanel?

    private override init() {
        super.init()
    }

    func show(files: [URL] = [], text: String? = nil) {
        guard LanDropServer.enabled else { return }
        LanDropServer.shared.updateDestination()
        LanDropServer.shared.start(files: files, text: text)

        if let window {
            PluginAuxiliaryWindowFocus.beginPresentation(window: window, role: .persistent, activateApp: true)
            return
        }

        let panel = LanDropPanel(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 268),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.identifier = NSUserInterfaceItemIdentifier("LanDropWindow")
        panel.title = L10n.tr("扫码互传")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: LanDropSheetView(server: .shared, onClose: { [weak self] in
            self?.close()
        }))
        panel.center()
        self.window = panel
        PluginAuxiliaryWindowFocus.registerWindow(panel, role: .persistent, windowID: "LanDropWindow")
        PluginAuxiliaryWindowFocus.beginPresentation(window: panel, role: .persistent, activateApp: true)
    }

    func toggleFromShortcut() {
        if let window, window.isVisible, NSApp.isActive, window.isKeyWindow {
            close()
            return
        }
        show()
    }

    func confirmReceive(_ name: String, completion: @escaping (Bool) -> Void) {
        guard let window, window.isVisible, window.attachedSheet == nil else { completion(false); return }
        let alert = NSAlert()
        alert.messageText = L10n.tr("接收来自局域网的内容？")
        alert.informativeText = name
        alert.addButton(withTitle: L10n.tr("拒绝"))
        alert.addButton(withTitle: L10n.tr("接收"))
        alert.beginSheetModal(for: window) { completion($0 == .alertSecondButtonReturn) }
    }

    func close() {
        LanDropServer.shared.stop()
        guard let current = window else { return }
        window = nil
        if let sheet = current.attachedSheet { current.endSheet(sheet, returnCode: .cancel) }
        current.delegate = nil
        current.orderOut(nil)
        current.close()
        PluginAuxiliaryWindowFocus.endPresentation(window: current, restoreFocus: true)
        PluginAuxiliaryWindowFocus.unregisterWindow(current)
    }

    func windowWillClose(_ notification: Notification) {
        LanDropServer.shared.stop()
        guard let current = window, (notification.object as? NSWindow) === current else { return }
        current.orderOut(nil)
        window = nil
        PluginAuxiliaryWindowFocus.endPresentation(window: current, restoreFocus: true)
        PluginAuxiliaryWindowFocus.unregisterWindow(current)
    }
}

struct LanDropSheetView: View {
    private enum Tab {
        case send
        case received
    }

    @ObservedObject var server: LanDropServer
    let onClose: () -> Void
    @State private var activeTab: Tab = .send
    @State private var copiedURL = false
    @State private var qrImage: NSImage?
    @State private var dropTargeted = false

    private var countdownText: String {
        let mins = server.remainingSeconds / 60
        let secs = server.remainingSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    private var hostPortLabel: String {
        guard server.isRunning, server.port > 0 else { return "--" }
        let host = server.selectedInterface?.ip ?? server.interfaces.first?.ip ?? "127.0.0.1"
        return "\(host):\(server.port)"
    }

    private var sharedCount: Int {
        server.sharedFiles.count + (server.sharedText == nil ? 0 : 1)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.35)
            HStack(spacing: 0) {
                leftQRColumn
                Divider().opacity(0.35)
                rightTransferColumn
            }
        }
        .frame(width: 500, height: 268, alignment: .topLeading)
        .background(SettingsPalette.canvas)
        .tint(SettingsPalette.accent)
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.isFileURL else { return }
                    Task { @MainActor in
                        server.appendSharedFiles([url])
                        activeTab = .send
                    }
                }
            }
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(SettingsPalette.accent.opacity(0.75), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .onAppear {
            activeTab = sharedCount > 0 ? .send : .received
            regenerateQR()
        }
        .onChange(of: server.shareURLString) { _, _ in regenerateQR() }
        .onChange(of: server.receivedItems.count) { oldCount, newCount in
            if newCount > oldCount { activeTab = .received }
        }
        .onExitCommand { onClose() }
    }

    private var headerBar: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(server.isRunning ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 6.5, height: 6.5)
            Text(L10n.tr("扫码互传"))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(SettingsPalette.ink)

            Spacer(minLength: 4)

            if server.isRunning {
                Button {
                    server.extendFiveMinutes()
                } label: {
                    HStack(spacing: 4) {
                        Text(server.activeTransfers > 0 ? L10n.tr("传输中") : countdownText)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text("+5m")
                            .fontWeight(.semibold)
                            .foregroundStyle(SettingsPalette.accent)
                    }
                    .font(.system(size: 10.5))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(L10n.tr("延长 5 分钟有效期"))
            }
        }
        .padding(.leading, 72)
        .padding(.trailing, 14)
        .frame(height: 36)
    }

    private var leftQRColumn: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)

            Group {
                if let qrImage {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 126, height: 126)
                } else {
                    ProgressView()
                        .frame(width: 126, height: 126)
                }
            }
            .padding(10)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.08), radius: 12, y: 4)

            if let urlStr = server.shareURLString {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(urlStr, forType: .string)
                    copiedURL = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copiedURL = false }
                } label: {
                    HStack(spacing: 4) {
                        Text(copiedURL ? L10n.tr("已复制链接") : hostPortLabel)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(copiedURL ? .green : .primary.opacity(0.82))
                        Image(systemName: copiedURL ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9))
                            .foregroundStyle(copiedURL ? .green : .secondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.055), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(urlStr)
            } else if let err = server.errorMessage {
                Text(err)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
            }

            if server.interfaces.isEmpty {
                Text(L10n.tr("未检测到局域网 IP，请确认已连接 Wi-Fi 或有线网络"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 10)
            } else if server.interfaces.count > 1 {
                HStack(spacing: 4) {
                    ForEach(server.interfaces) { iface in
                        let selected = server.selectedInterface?.id == iface.id
                        Button(iface.isWiFi ? "Wi-Fi" : iface.name) {
                            server.selectedInterface = iface
                        }
                        .buttonStyle(FeatureSelectionStyle(selected: selected, horizontalPadding: 6))
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .frame(width: 192)
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.025))
    }

    private var rightTransferColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 2) {
                segmentButton(L10n.format("发往手机 %@", String(sharedCount)), tab: .send)
                segmentButton(L10n.format("已接收 %@", String(server.receivedItems.count)), tab: .received)
            }
            .padding(2)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 6) {
                    if activeTab == .send {
                        if sharedCount == 0 {
                            emptyHint(L10n.tr("拖入文件或点击下方按钮添加到待发列表"))
                        } else {
                            if let sharedText = server.sharedText {
                                itemRow(
                                    icon: "doc.text.fill",
                                    tint: SettingsPalette.accent,
                                    title: L10n.tr("剪贴板文本"),
                                    subtitle: sharedText.replacingOccurrences(of: "\n", with: " "),
                                    actionIcon: nil
                                ) {}
                            }
                            ForEach(server.sharedFiles) { file in
                                itemRow(
                                    icon: iconForFile(file.name),
                                    tint: .blue,
                                    title: file.name,
                                    subtitle: "\(LanDropServer.formatByteCount(file.size)) · \(L10n.tr("已就绪"))",
                                    actionIcon: nil
                                ) {}
                            }
                        }
                    } else {
                        if server.receivedItems.isEmpty {
                            emptyHint(L10n.tr("手机扫码后发送的文件与文本将显示在这里"))
                        } else {
                            ForEach(server.receivedItems) { item in
                                receivedRow(item)
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .hideAppKitScrollIndicators()

            // 固定紧凑底栏
            HStack(spacing: 6) {
                Button {
                    pickFilesToSend()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsPalette.accent)
                        Text(L10n.tr("拖入或选择文件发给手机"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    )
                }
                .buttonStyle(.plain)

                Button {
                    try? FileManager.default.createDirectory(at: server.receiveDirectoryURL, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(server.receiveDirectoryURL)
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(L10n.tr("打开接收目录"))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func segmentButton(_ title: String, tab: Tab) -> some View {
        let selected = activeTab == tab
        return Button {
            activeTab = tab
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? .primary : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(
                    selected ? SettingsPalette.surface : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .shadow(color: selected ? .black.opacity(0.06) : .clear, radius: 2, y: 1)
        }
        .buttonStyle(.plain)
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 42)
            .padding(.horizontal, 12)
    }

    private func receivedRow(_ item: LanDropReceivedItem) -> some View {
        switch item.kind {
        case .file(let url, _):
            return itemRow(
                icon: iconForFile(item.title),
                tint: .green,
                title: item.title,
                subtitle: "\(item.subtitle) · \(L10n.tr("已入暂存区"))",
                actionIcon: "folder"
            ) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        case .text(let text):
            return itemRow(
                icon: "doc.on.clipboard.fill",
                tint: .teal,
                title: item.title,
                subtitle: item.subtitle,
                actionIcon: "doc.on.doc"
            ) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
    }

    private func itemRow(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        actionIcon: String?,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let actionIcon {
                Button(action: action) {
                    Image(systemName: actionIcon)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func iconForFile(_ name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        if ["png", "jpg", "jpeg", "heic", "webp", "gif"].contains(ext) { return "photo.fill" }
        if ["mp4", "mov", "mkv", "avi"].contains(ext) { return "film.fill" }
        return "doc.fill"
    }

    private func regenerateQR() {
        guard let urlStr = server.shareURLString else {
            qrImage = nil
            return
        }
        qrImage = LanDropServer.generateQRCodeImage(for: urlStr, dimension: 240)
    }

    private func pickFilesToSend() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.begin { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            Task { @MainActor in
                server.appendSharedFiles(panel.urls)
                activeTab = .send
            }
        }
    }
}

import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

@MainActor
struct RemoteEmbeddedSheetChrome<Content: View>: View {
    let title: String
    var closeTitle: String = "完成"
    var showClose: Bool = true
    var width: CGFloat = 500
    var onClose: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.system(size: 15.5, weight: .semibold))
                Spacer()
                if showClose, let onClose {
                    Button(closeTitle, action: onClose)
                        .buttonStyle(PluginActionStyle(prominent: false))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            Divider()
            ScrollView {
                content()
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
        }
        .frame(width: width)
        .background(PluginPalette.canvas)
    }
}

@MainActor
struct RemoteEmbeddedAddDeviceSheet: View {
    @ObservedObject var launcher: RemoteDesktopLauncher
    let snap: RemoteEngineSnapshot
    let onClose: () -> Void

    @State private var nearby = false
    @State private var concealed = false
    @State private var pairingCode = ""
    @State private var awaitingInvite = true
    @State private var inviteRequestToken = UUID()

    var body: some View {
        RemoteEmbeddedSheetChrome(title: "添加设备", closeTitle: "完成", onClose: onClose) {
            VStack(spacing: 16) {
                RemoteSegmentedControl(
                    selection: $nearby,
                    options: [
                        PluginPickerOption(false, "连接本机"),
                        PluginPickerOption(true, "附近的 Mac")
                    ]
                )
                .onChange(of: nearby) { _, isNearby in
                    if isNearby {
                        awaitingInvite = false
                        launcher.send(.browseNearby)
                    } else {
                        concealed = false
                        triggerInvite()
                    }
                }

                if nearby {
                    nearbyCard
                } else {
                    invitationCard
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(minHeight: 310, maxHeight: 440)
        .onAppear {
            if !nearby && snap.invitationExpiresAt == nil {
                awaitingInvite = true
                inviteRequestToken = UUID()
            } else {
                awaitingInvite = false
            }
        }
        .onChange(of: snap.invitationExpiresAt) { _, exp in
            if exp != nil { awaitingInvite = false }
        }
        .onChange(of: snap.statusNotice) { _, notice in
            if !notice.isEmpty && snap.invitationExpiresAt == nil {
                awaitingInvite = false
            }
        }
        .task(id: inviteRequestToken) {
            guard awaitingInvite else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            awaitingInvite = false
        }
    }

    private func triggerInvite() {
        awaitingInvite = true
        inviteRequestToken = UUID()
        launcher.send(.startInvite)
    }

    private var invitationCard: some View {
        PluginSettingsCard {
            if let end = snap.invitationExpiresAt, !snap.invitationCode.isEmpty {
                HStack(spacing: 28) {
                    Spacer(minLength: 0)
                    if concealed {
                        Image(systemName: "qrcode")
                            .font(.system(size: 54))
                            .foregroundStyle(.tertiary)
                            .frame(width: 168, height: 168)
                    } else {
                        EmbeddedQRCodeView(code: snap.invitationCode)
                            .privacySensitive()
                            .accessibilityLabel("配对二维码")
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text(snap.shortPIN.isEmpty ? "扫码连接" : "扫码或输入六位码")
                            .font(.system(size: 14, weight: .medium))
                        if !snap.shortPIN.isEmpty {
                            Text(verbatim: concealed ? "••• •••" :
                                 String(snap.shortPIN.prefix(3)) + " " + snap.shortPIN.suffix(3))
                                .font(.system(size: 26, weight: .semibold, design: .monospaced))
                                .tracking(2)
                                .foregroundStyle(PluginPalette.accent)
                                .privacySensitive()
                        }
                        HStack(spacing: 5) {
                            Image(systemName: "clock")
                            Text(end, style: .timer).monospacedDigit().fixedSize()
                            Text("后过期")
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        if !concealed && !snap.invitationServiceName.isEmpty {
                            Text(snap.invitationServiceName)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Button(concealed ? "显示配对码" : "隐藏配对码") {
                            concealed.toggle()
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 12.5))
                    }
                    Spacer(minLength: 0)
                }
                .padding(18)
            } else if snap.invitationExpiresAt != nil || awaitingInvite {
                ProgressView("正在生成配对码…")
                    .frame(maxWidth: .infinity)
                    .padding(32)
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "qrcode")
                        .font(.system(size: 20))
                        .foregroundStyle(PluginPalette.accent)
                    Text(snap.statusNotice.isEmpty ? "暂时无法邀请设备" : snap.statusNotice)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("刷新") {
                        concealed = false
                        triggerInvite()
                    }
                    .buttonStyle(PluginActionStyle(prominent: true))
                    .disabled(!(snap.canSwitch || snap.mayInvite))
                }
                .padding(18)
            }
        }
    }

    @ViewBuilder
    private var nearbyCard: some View {
        if snap.hosting {
            PluginSettingsCard {
                HStack(spacing: 12) {
                    Image(systemName: "display")
                        .foregroundStyle(PluginPalette.accent)
                    Text(snap.connected ? "停止共享后可连接其他 Mac" : "暂停待命后可连接其他 Mac")
                        .font(.system(size: 13))
                    Spacer()
                    if snap.away.running || snap.away.powerActive {
                        Text("请先结束待机")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    } else if snap.waiting && !snap.connected {
                        Button("暂停待命") {
                            launcher.send(.pauseStandbyAndBrowse)
                        }
                        .buttonStyle(PluginActionStyle(prominent: false))
                    }
                }
                .padding(18)
            }
        } else {
            let trimmed = pairingCode.trimmingCharacters(in: .whitespacesAndNewlines)
            let is6Digit = trimmed.count == 6 && trimmed.allSatisfy(\.isNumber)
            let canConnect = !trimmed.isEmpty && (!is6Digit || snap.nearbyTargets.count <= 1)
            PluginSettingsCard {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        SecureField("6 位配对码", text: $pairingCode)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                if canConnect {
                                    launcher.send(.quickConnect(code: trimmed, targetID: nil))
                                }
                            }
                        Button("连接") {
                            launcher.send(.quickConnect(code: trimmed, targetID: nil))
                        }
                        .buttonStyle(PluginActionStyle(prominent: true))
                        .disabled(!canConnect)
                    }
                    .padding(16)
                    if snap.nearbyTargets.isEmpty {
                        Divider()
                        Text("在另一台 Mac 上打开「添加设备」")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    } else {
                        ForEach(snap.nearbyTargets) { target in
                            Divider()
                            HStack(spacing: 12) {
                                RemoteDeviceArt(.mini, size: 42)
                                Text(target.name).font(.system(size: 13.5, weight: .medium))
                                Spacer()
                                Button("连接") {
                                    launcher.send(.quickConnect(code: trimmed, targetID: target.id))
                                }
                                .buttonStyle(PluginActionStyle(prominent: false))
                                .disabled(!is6Digit)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        }
                    }
                }
            }
        }
    }
}

private struct EmbeddedQRCodeView: View {
    let code: String
    private var matrix: CGImage? {
        let qr = CIFilter.qrCodeGenerator()
        qr.message = Data(("oneboard-remote:v1:" + code).utf8)
        qr.correctionLevel = "M"
        guard let image = qr.outputImage?.samplingNearest().transformed(by: .init(scaleX: 6, y: 6)) else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }

    var body: some View {
        if let image = matrix {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: 146, height: 146)
                .padding(11)
                .background(.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

@MainActor
struct RemoteEmbeddedPeerAccessSheet: View {
    @ObservedObject var launcher: RemoteDesktopLauncher
    let snap: RemoteEngineSnapshot
    let peerID: String
    let onClose: () -> Void

    @State private var editing = false
    @State private var displayID = ""
    @State private var autoReceiveFiles = false
    @State private var wideArea = true
    @State private var hours = 0
    @State private var confirmRevoke = false
    @State private var confirmForget = false

    private var peer: RemotePeerDTO? { snap.savedPeers.first { $0.id == peerID } }

    private func hasChanges(for peer: RemotePeerDTO) -> Bool {
        if !peer.accessLive { return true }
        let initialDisplay = peer.accessDisplayID ?? snap.displays.first?.id ?? ""
        let initialHours = peer.accessTimed ? -1 : 0
        return displayID != initialDisplay ||
            autoReceiveFiles != peer.autoReceiveFiles ||
            wideArea != peer.wideArea ||
            hours != initialHours
    }

    private func validityOptions(for peer: RemotePeerDTO) -> [PluginPickerOption<Int>] {
        var opts: [PluginPickerOption<Int>] = []
        if let exp = peer.accessExpiresAt {
            opts.append(PluginPickerOption(-1, "至 \(exp.formatted(date: .omitted, time: .shortened))"))
        }
        opts.append(PluginPickerOption(0, "直到撤销"))
        for h in [1, 8, 24] {
            opts.append(PluginPickerOption(h, "\(h) 小时"))
        }
        return opts
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("设备权限")
                    .font(.system(size: 15.5, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            Divider()

            if let peer {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // Device summary card
                        PluginSettingsCard {
                            HStack(spacing: 14) {
                                RemoteDeviceArt(name: peer.name, size: peer.host ? 46 : 50)
                                    .frame(width: 48, height: 48)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(peer.displayName)
                                        .font(.system(size: 15, weight: .semibold))
                                        .lineLimit(1)
                                    Text(peer.host
                                         ? (peer.accessLive ? "连接时自动验证身份" : "每次连接需在 Mac 上确认")
                                         : peer.statusText)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                if peer.host {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(peer.accessLive ? Color.green : Color.secondary.opacity(0.6))
                                            .frame(width: 6, height: 6)
                                        Text(peer.accessLive ? "已信任" : "每次确认")
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(peer.accessLive ? .primary : .secondary)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(
                                        (peer.accessLive ? Color.green : Color.secondary).opacity(0.10),
                                        in: Capsule()
                                    )
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        }

                        if peer.host {
                            if editing || peer.accessLive {
                                PluginSettingsCard {
                                    VStack(spacing: 0) {
                                        HStack(spacing: 12) {
                                            sheetRowIcon("display")
                                            Text("共享显示器").font(.system(size: 13.5))
                                            Spacer(minLength: 12)
                                            if snap.displays.count == 1, let only = snap.displays.first {
                                                Text(only.name)
                                                    .font(.system(size: 12.5))
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            } else {
                                                PluginDropdownPicker(
                                                    selection: $displayID,
                                                    options: snap.displays.map { PluginPickerOption($0.id, $0.name) },
                                                    width: 190
                                                )
                                            }
                                        }
                                        .padding(.horizontal, 16)
                                        .frame(minHeight: 48)

                                        Divider().padding(.leading, 56)

                                        HStack(spacing: 12) {
                                            sheetRowIcon("cursorarrow")
                                            Text("控制桌面").font(.system(size: 13.5))
                                            Spacer(minLength: 12)
                                            Text(peer.canControlDesktop ? "允许" : "待确认")
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(.secondary)
                                        }
                                        .padding(.horizontal, 16)
                                        .frame(minHeight: 48)

                                        Divider().padding(.leading, 56)

                                        HStack(spacing: 12) {
                                            sheetRowIcon("tray.and.arrow.down")
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text("自动接收文件").font(.system(size: 13.5))
                                                Text("保存到下载/OneBoard Remote")
                                                    .font(.system(size: 11.5))
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer(minLength: 12)
                                            Toggle("自动接收文件", isOn: $autoReceiveFiles)
                                                .labelsHidden()
                                                .toggleStyle(.switch)
                                                .controlSize(.small)
                                        }
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 10)

                                        Divider().padding(.leading, 56)

                                        HStack(spacing: 12) {
                                            sheetRowIcon("clock")
                                            Text("有效期").font(.system(size: 13.5))
                                            Spacer(minLength: 12)
                                            PluginDropdownPicker(
                                                selection: $hours,
                                                options: validityOptions(for: peer),
                                                width: 136
                                            )
                                        }
                                        .padding(.horizontal, 16)
                                        .frame(minHeight: 48)
                                    }
                                }

                                if !snap.canResumeRecording || !snap.hasAccessibility {
                                    Button(!snap.canResumeRecording ? "允许屏幕录制…" : "允许辅助功能…") {
                                        launcher.send(!snap.canResumeRecording ? .requestRecordingPermission : .requestAccessibilityPermission)
                                    }
                                    .buttonStyle(PluginActionStyle(prominent: false))
                                }
                            } else {
                                PluginSettingsCard {
                                    HStack(spacing: 12) {
                                        sheetRowIcon("checkmark.shield")
                                        Text("信任后验证身份即可控制桌面。")
                                            .font(.system(size: 13))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Button("信任此设备") {
                                            displayID = snap.displays.first?.id ?? ""
                                            autoReceiveFiles = false
                                            wideArea = snap.crossNetwork.builtInReady || snap.crossNetwork.iCloudConfigured || peer.hasWorker
                                            hours = 0
                                            editing = true
                                        }
                                        .buttonStyle(PluginActionStyle(prominent: true))
                                    }
                                    .padding(16)
                                }
                            }
                        } else if let wake = peer.wakeOnDemand {
                            PluginSettingsCard {
                                HStack(spacing: 12) {
                                    sheetRowIcon("bolt.horizontal")
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("按需唤醒").font(.system(size: 13.5))
                                        Text("同网连接时尝试唤醒睡眠中的 Mac")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 12)
                                    Toggle("按需唤醒", isOn: Binding(
                                        get: { wake },
                                        set: { launcher.send(.configureWake(peerID: peer.id, enabled: $0)) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                            }
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.hidden)

                Divider()

                // Fixed single-row bottom action bar
                HStack(spacing: 8) {
                    if peer.host && peer.accessLive {
                        SheetDestructiveButton(title: "撤销信任") {
                            confirmRevoke = true
                        }
                    }
                    SheetDestructiveButton(title: "忘记设备") {
                        confirmForget = true
                    }

                    Spacer(minLength: 8)

                    if peer.canListenCloud10Min {
                        Button("允许跨网 10 分钟") {
                            launcher.send(.listenCloud10Min(peerID: peer.id))
                            onClose()
                        }
                        .buttonStyle(PluginActionStyle(prominent: false))
                        .disabled(!snap.mayInvite)
                    }

                    if peer.host && (editing || peer.accessLive) {
                        let dirty = hasChanges(for: peer)
                        Button("取消", action: onClose)
                            .buttonStyle(PluginActionStyle(prominent: false))
                            .keyboardShortcut(.cancelAction)
                        Button(dirty ? "保存" : "完成") {
                            if dirty {
                                launcher.send(.savePeerAccess(
                                    peerID: peer.id,
                                    displayID: displayID,
                                    autoReceiveFiles: autoReceiveFiles,
                                    wideArea: wideArea,
                                    hours: hours
                                ))
                            }
                            onClose()
                        }
                        .buttonStyle(PluginActionStyle(prominent: true))
                        .disabled(dirty && (displayID.isEmpty || !snap.canResumeRecording || !snap.hasAccessibility))
                    } else {
                        Button("完成", action: onClose)
                            .buttonStyle(PluginActionStyle(prominent: true))
                            .keyboardShortcut(.cancelAction)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(PluginPalette.canvas)
            } else {
                Text("设备已移除")
                    .foregroundStyle(.secondary)
                    .padding(32)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        .background(PluginPalette.canvas)
        .onAppear {
            guard let peer else { return }
            displayID = peer.accessDisplayID ?? snap.displays.first?.id ?? ""
            autoReceiveFiles = peer.autoReceiveFiles
            wideArea = peer.wideArea
            hours = peer.accessTimed ? -1 : 0
        }
        .alert("撤销对「\(peer?.name ?? "")」的信任？", isPresented: $confirmRevoke) {
            Button("撤销信任", role: .destructive) {
                if let peer { launcher.send(.revokeTrust(peerID: peer.id)) }
                onClose()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将断开连接，下次需要重新确认。")
        }
        .alert("忘记「\(peer?.name ?? "")」？", isPresented: $confirmForget) {
            Button("忘记设备", role: .destructive) {
                if let peer { launcher.send(.forgetPeer(peerID: peer.id)) }
                onClose()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将断开连接并移除这台设备的配对。")
        }
    }

    private func sheetRowIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(PluginPalette.accent)
            .frame(width: 28, height: 28)
            .background(PluginPalette.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct SheetDestructiveButton: View {
    let title: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.red.opacity(0.9))
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(hovered ? Color.red.opacity(0.10) : .clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

@MainActor
struct RemoteEmbeddedApprovalSheet: View {
    @ObservedObject var launcher: RemoteDesktopLauncher
    let approval: RemotePendingApprovalDTO

    var body: some View {
        RemoteEmbeddedSheetChrome(title: "连接请求", showClose: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    RemoteDeviceArt(name: approval.name, size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(approval.name)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(2)
                        Text(approval.identityText)
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("拒绝", role: .destructive) {
                        launcher.send(.declineLink(linkID: approval.id))
                    }
                    .buttonStyle(PluginActionStyle(prominent: false))
                }
                .padding(.horizontal, 4)

                Text("允许此设备查看屏幕并控制整个 Mac 桌面。")
                    .font(.system(size: 13))

                PluginSettingsCard {
                    VStack(spacing: 0) {
                        choiceRow(
                            symbol: "display",
                            title: "仅本次连接",
                            caption: approval.displaysEmpty ? "在系统窗口选择屏幕，断开后结束" : "控制当前桌面，断开后结束",
                            prominent: false
                        ) {
                            launcher.send(.approveLink(linkID: approval.id, trust: false))
                        }
                        if approval.canSave {
                            Divider()
                            choiceRow(
                                symbol: "checkmark.shield.fill",
                                title: approval.saveTitle,
                                caption: approval.saveDetail,
                                prominent: true
                            ) {
                                launcher.send(.approveLink(linkID: approval.id, trust: true))
                            }
                        }
                    }
                }
                .disabled(approval.busyText != nil)

                if let busy = approval.busyText {
                    Label(busy, systemImage: "clock")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else if let note = approval.footnote {
                    Label(note, systemImage: "lock")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(minHeight: 270, maxHeight: 460)
    }

    private func choiceRow(symbol: String, title: String, caption: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 20))
                    .frame(width: 30)
                    .foregroundStyle(prominent ? PluginPalette.accent : Color.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(prominent ? PluginPalette.accent : Color.primary)
                    Text(caption)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

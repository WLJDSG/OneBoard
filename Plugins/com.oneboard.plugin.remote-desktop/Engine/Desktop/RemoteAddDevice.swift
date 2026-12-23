import SwiftUI
import CoreImage.CIFilterBuiltins

@MainActor
struct RemoteAddDevice: View {
    @ObservedObject var session: RemoteSession
    @Binding var nearby: Bool
    let onInvite: () -> Void
    let onNearby: () -> Void
    @State private var concealed = false

    var body: some View {
        VStack(spacing: 18) {
            Picker("连接方式", selection: $nearby) {
                Text("连接本机").tag(false)
                Text("附近的 Mac").tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 242)
                .onChange(of: nearby) { _, isNearby in
                    if isNearby { onNearby() }
                    else { concealed = false; onInvite() }
                }
            if nearby { neighbors } else { invitation }
        }
        .frame(maxWidth: .infinity)
        .onDisappear {
            if session.expires != nil { session.endInvitation() }
        }
    }

    @ViewBuilder private var invitation: some View {
        RemoteCard {
            if let end = session.expires, !session.invitation.isEmpty {
                HStack(spacing: 36) {
                    Spacer(minLength: 0)
                    if concealed {
                        Image(systemName: "qrcode").font(.system(size: 60)).foregroundStyle(.tertiary)
                            .frame(width: 178, height: 178)
                    } else {
                        CodeImage(code: session.invitation).privacySensitive()
                            .accessibilityLabel("配对二维码")
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text(session.shortPIN.isEmpty ? "扫码连接" : "扫码或输入六位码")
                            .font(.system(size: 15, weight: .medium))
                        if !session.shortPIN.isEmpty {
                            Text(verbatim: concealed ? "••• •••" :
                                 String(session.shortPIN.prefix(3)) + " " + session.shortPIN.suffix(3))
                                .font(.system(size: 29, weight: .semibold, design: .monospaced))
                                .tracking(2).foregroundStyle(RemotePalette.accent).privacySensitive()
                        }
                        HStack(spacing: 5) {
                            Image(systemName: "clock")
                            Text(end, style: .timer).monospacedDigit().fixedSize()
                            Text("后过期")
                        }.font(.callout).foregroundStyle(.secondary)
                        if !concealed, let pair = PairingMaterial(session.invitation) {
                            Text(pair.invitationServiceName).font(.caption).foregroundStyle(.secondary)
                        }
                        Button(concealed ? "显示配对码" : "隐藏配对码") { concealed.toggle() }
                            .buttonStyle(.link).font(.callout)
                    }
                    Spacer(minLength: 0)
                }.padding(20)
            } else if session.expires != nil {
                ProgressView("正在准备邀请…").frame(maxWidth: .infinity).padding(32)
            } else {
                HStack(spacing: 12) {
                    RemoteIcon("qrcode")
                    Text(session.status.isEmpty ? "暂时无法邀请设备" : session.status)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("刷新配对码") { concealed = false; onInvite() }
                        .buttonStyle(RemotePrimaryButton()).disabled(!session.mayInvite)
                }.padding(18)
            }
        }
    }

    @ViewBuilder private var neighbors: some View {
        if session.hosting {
            RemoteCard {
                HStack {
                    RemoteIcon("display")
                    Text(session.connected ? "停止共享后可连接其他 Mac" : "暂停待命后可连接其他 Mac")
                    Spacer()
                    if session.power.awayUntil != nil || session.power.active {
                        Text("请先结束待机").foregroundStyle(.secondary)
                    } else if session.waiting && !session.connected {
                        Button("暂停待命") {
                            session.pauseStandby(userInitiated: true)
                            onNearby()
                        }
                        .buttonStyle(RemoteSecondaryButton())
                    }
                }.padding(18)
            }
        } else {
            RemoteCard {
                HStack(spacing: 12) {
                    Image(systemName: "number").foregroundStyle(RemotePalette.accent).frame(width: 24)
                    SecureField("6 位配对码", text: $session.pairingCode)
                        .textFieldStyle(.roundedBorder).controlSize(.large)
                        .onSubmit { if canConnect { session.quickConnect() } }
                        .onChange(of: session.pairingCode) { _, value in
                            if value.count > 64 { session.pairingCode = "" }
                        }
                    Button("连接") { session.quickConnect() }.buttonStyle(RemotePrimaryButton())
                        .controlSize(.large).disabled(!canConnect)
                }.padding(18)
                if session.pinTargets.isEmpty {
                    Divider().padding(.horizontal, 18)
                    Text("在另一台 Mac 上打开「添加设备」")
                        .font(.callout).foregroundStyle(.secondary).padding(18)
                }
                ForEach(session.pinTargets) { device in
                    Divider().padding(.horizontal, 18)
                    HStack(spacing: 12) {
                        RemoteDeviceArt(.mini, size: 52)
                        Text("OneBoard · " + device.name.suffix(6)).fontWeight(.medium)
                        Spacer()
                        Button("连接") { session.quickConnect(device) }
                            .buttonStyle(RemoteSecondaryButton())
                            .disabled(!RemoteShortCode.valid(session.pairingCode))
                    }.padding(.horizontal, 18).padding(.vertical, 5)
                }
            }
            if !session.status.isEmpty && session.status != "邀请已关闭" && session.status != "邀请已到期" {
                Text(session.status).foregroundStyle(.secondary).font(.callout)
            }
        }
    }

    private var canConnect: Bool {
        session.isValidPairingCode && (!RemoteShortCode.valid(session.pairingCode) || session.pinTargets.count <= 1)
    }
}

private struct CodeImage: View {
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
            Image(decorative: image, scale: 1).interpolation(.none).resizable()
                .frame(width: 154, height: 154).padding(12).background(.white, in: .rect(cornerRadius: 10))
        }
    }
}

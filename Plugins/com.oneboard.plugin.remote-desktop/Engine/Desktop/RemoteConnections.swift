import Foundation
import SwiftUI

/// Only a new invitation carrying the viewer's pairing key can request trust.
/// Older invitations and verified peers set to ask every time use one-time approval.
@MainActor
struct RemoteApproval: View {
    @ObservedObject var session: RemoteSession
    let link: RemoteLink

    private var canSave: Bool { link.cloudID == nil && link.pairing.key != nil }
    private var saved: SavedRemote? {
        session.savedPeers.first { $0.host && link.pairing.matches($0) }
    }

    private var busy: String? {
        if session.receiving != nil { return "文件接收完成后可允许连接。" }
        if session.display == nil && session.links.contains(where: { $0.approved && !$0.connected }) {
            return "请先完成当前的屏幕选择。"
        }
        return nil
    }

    private var identity: String {
        let fingerprint = link.pairing.identifier
        if !fingerprint.isEmpty {
            return "设备标识  " + String(fingerprint.prefix(4)) + " " + String(fingerprint.suffix(4))
        }
        if let peer = session.known(link) { return "已配对设备 · " + String(peer.id.suffix(4)) }
        return "连接请求 " + String(link.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                RemoteDeviceArt(name: link.name, size: 66).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(link.name).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                    Text(identity).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                }.accessibilityElement(children: .combine)
                Spacer()
                Button("拒绝", role: .destructive) {
                    session.declineInvitation(link)
                }.buttonStyle(.bordered).tint(.red)
            }.padding(.horizontal, 9)

            Label("允许此设备查看屏幕并控制整个 Mac 桌面。", systemImage: "cursorarrow")
                .font(.callout)
            RemoteCard {
                choice(false, "仅本次连接", session.display == nil
                       ? "在系统窗口选择共享屏幕，断开后结束"
                       : "控制当前桌面，断开后结束")
                if canSave {
                    Divider().padding(.leading, 65)
                    saveChoice
                }
            }
            .disabled(busy != nil)

            if let busy {
                Label(busy, systemImage: "clock")
                    .font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 4)
            } else if canSave {
                Label(footnote, systemImage: "lock")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
        }
    }

    @ViewBuilder private var saveChoice: some View {
        if let existing = saved?.access {
            if existing.live {
                choice(true, "沿用授权", "本次控制整个桌面，已保存权限和有效期不变")
            } else {
                choice(true, "保留设备", "授权已到期，可在设备权限中重新授权")
            }
        } else {
            choice(true, "保存并信任", trustDetail)
        }
    }

    // Screen recording access can change during the system picker. The trust
    // decision stays explicit even when the host can initially only save a peer.
    private var trustDetail: String {
        if !session.capture.canResume {
            return "允许屏幕录制才能开启待命，否则仅保存设备"
        }
        if session.savedPeers.filter({ $0.access?.live == true }).count >= 3 {
            return "已有三台设备获准待命，名额已满时仅保存设备"
        }
        return RemoteMacInput.hasAccess
            ? "以后验证身份即可控制整个桌面，随时可撤销"
            : "仅可观看，控制桌面需允许辅助功能"
    }

    private var footnote: String {
        let lock = link.name == "Mac" ? "锁屏可试同网屏幕共享。" : "需在 Mac 上解锁。"
        if saved?.access != nil { return "授权可在「设备权限」调整。" + lock }
        if WorkerTransport.defaultEndpoint != nil {
            return "信任后可自动待命，同网与蜂窝网络均可直连。接收文件需确认。" + lock
        }
        let configured = RemoteSession.hasCrossNetworkSignaling || saved?.worker != nil
        let network = configured ? "跨网与唤醒待验证。" : "仅限同网，唤醒待验证。"
        return "信任后可自动待命。接收文件需确认。" + network + lock
    }

    private func choice(_ trust: Bool, _ title: String, _ caption: String) -> some View {
        Button {
            guard busy == nil, link.uuid != nil, !link.approved, !trust || canSave else { return }
            session.approve(link, trust: trust)
        } label: {
            HStack(spacing: 13) {
                Image(systemName: trust ? "checkmark.shield.fill" : "display")
                    .font(.system(size: 22)).frame(width: 34)
                    .foregroundStyle(trust ? RemotePalette.accent : Color.secondary)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(trust ? RemotePalette.accent : Color.primary)
                    Text(caption).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                RemoteChevron()
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title).accessibilityHint(caption)
    }
}

@MainActor
struct RemoteActiveConnection: View {
    @ObservedObject var session: RemoteSession
    let link: RemoteLink

    private var controls: Bool { session.controller == link.id }
    private var state: String {
        guard link.connected else {
            if link.uuid == nil { return "等待连接" }
            if !link.approved { return "正在验证身份" }
            if session.display == nil && link.automatic == nil { return "请在系统窗口选择共享屏幕" }
            return "正在连接"
        }
        return link.route + (controls ? " · 正在控制桌面" : " · 正在观看")
    }

    var body: some View {
        RemoteCard {
            HStack(spacing: 14) {
                RemoteDeviceArt(name: link.name, size: 48).frame(width: 52).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(link.name + (session.links.filter { $0.name == link.name }.count > 1 ? " · " + String(link.id) : ""))
                        .font(.system(size: 15, weight: .medium)).lineLimit(2)
                    Text(state).font(.system(size: 12)).foregroundStyle(controls ? RemotePalette.accent : Color.secondary)
                }
                Spacer(minLength: 4)
                if controls {
                    Button("收回操作") { if controls { session.revoke() } }.buttonStyle(.bordered)
                }
                Button(link.connected ? "断开" : "取消", role: .destructive) {
                    session.remove(link, "已断开")
                }.buttonStyle(.bordered)
            }
            .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 70)

            if link.connected && link.requesting {
                Divider().padding(.leading, 16)
                controlRequest
            }
            if link.connected, let key = link.binding {
                Divider().padding(.leading, 16)
                legacyBinding(key)
            }
            if link.connected && link.pairing.choice == .trust {
                Divider().padding(.leading, 16)
                if let result = link.pairing.result {
                    receipt(result)
                } else {
                    Label("正在等待设备确认保存", systemImage: "clock")
                        .font(.callout).foregroundStyle(.secondary).padding(16)
                }
            }
        }
    }

    private var controlRequest: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("允许控制整个桌面？").font(.headline)
            Text(link.automatic.map { $0.grants & 8 == 0 } == true
                 ? "更新这台设备的授权，以后验证身份即可控制整个桌面。原有效期不变。"
                 : "允许这台设备在本次连接中操作整个桌面。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if session.controller != nil && !controls {
                Text("允许后将收回另一台设备的操作权限。").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                if session.granting == link.id {
                    Button("取消授权") { if session.granting == link.id { session.cancelGrant() } }
                        .buttonStyle(.bordered)
                } else {
                    Button("拒绝") { session.denyControl(link) }.buttonStyle(.bordered)
                    Button("允许控制整个桌面") { session.grant(link) }
                        .buttonStyle(RemotePrimaryButton())
                        .disabled(session.granting != nil || session.receiving != nil || !session.invitation.isEmpty)
                }
            }
        }.padding(16)
    }

    private func legacyBinding(_ key: Data) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("允许此设备以后通过身份验证重新连接？").font(.headline)
            HStack {
                Spacer()
                Button("拒绝") {
                    guard link.binding == key else { return }
                    link.binding = nil
                    link.send(.init(kind: .denied))
                    session.objectWillChange.send()
                }.buttonStyle(.bordered)
                Button("记住设备") {
                    guard link.binding == key, session.active(link) else { return }
                    session.storeBinding(link, key)
                }.buttonStyle(RemotePrimaryButton())
            }
        }.padding(16)
    }

    private func receipt(_ result: PairingResult) -> some View {
        let peer = session.savedPeers.first { $0.host && link.pairing.matches($0) }
        let wideArea = RemoteSession.allowsCrossNetwork(peer?.access) &&
            (RemoteSession.hasCrossNetworkSignaling || peer?.worker != nil)
        return VStack(alignment: .leading, spacing: 5) {
            Text(receiptTitle(result))
                .font(.headline)
            if result == .view || result == .document || result == .desktop {
                Text(wideArea ? "同网与蜂窝网络均已支持自动直连。" : "当前授权仅限同网连接。")
                Text(link.name == "Mac" ? "同网唤醒和系统屏幕共享解锁需试连。" : "同网唤醒需试连。锁屏后请在 Mac 上解锁。")
            } else if result == .saved {
                Text("请在设备权限中检查待命条件。")
            } else {
                Text(result.detail)
            }
        }
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        .padding(16)
    }

    private func receiptTitle(_ result: PairingResult) -> String {
        switch result {
        case .view: "已授权无人值守观看"
        case .document: "已保留原设备授权"
        case .desktop: "已允许验证身份后控制整个桌面"
        case .saved: "已保存设备"
        case .failed, .unconfirmed: result.title
        }
    }
}

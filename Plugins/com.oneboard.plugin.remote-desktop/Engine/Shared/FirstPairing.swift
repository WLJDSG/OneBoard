import CryptoKit
import Foundation

enum PairingResult: UInt16 {
    case saved = 0, view = 1, document = 3, desktop = 11, unconfirmed = 254, failed = 255
    var title: String {
        switch self {
        case .failed: return "设备未保存"
        case .unconfirmed: return "尚未收到保存确认"
        default: return "已保存这台 Mac"
        }
    }
    var detail: String {
        switch self {
        case .saved: return "请在 Mac 的「设备权限」中检查待命权限。"
        case .view: return "下次验证身份即可观看。控制桌面需要 Mac 允许辅助功能。"
        case .document: return "需在 Mac 上确认桌面授权。"
        case .desktop: return "下次验证身份即可控制整个桌面。"
        case .unconfirmed: return "请核对 Mac 的设备列表。本次可继续观看。"
        case .failed: return "请检查两端的钥匙串和设备数量。本次可继续观看。"
        }
    }
}

/// Only the host's local approval can enter trust mode. A receipt is distinct
/// from the interactive proof needed on every subsequent unattended connection.
@MainActor
final class FirstPairing {
    enum Choice: String { case once, trust }
    private(set) var key: Data?
    private(set) var choice: Choice?
    let nonce = UUID().uuidString
    var offer: RemoteEvent?
    var channel: String?
    var supportsCloud = false
    var processing = false
    var finished = false
    var timeout: Task<Void,Never>?
    var result: PairingResult?
    var identifier: String {
        guard let key else { return "" }
        return SHA256.hash(data: key).prefix(4).map { String(format: "%02X", $0) }.joined()
    }
    func identify(_ bytes: Data?) {
        guard key == nil, let bytes, bytes.count == 64 else { return }
        key = bytes
    }
    func decide(_ value: String?) {
        guard choice == nil, key != nil, let value else { return }
        choice = Choice(rawValue: value)
    }
    func matches(_ device: SavedRemote) -> Bool {
        channel == device.id || (device.host && key == device.remotePublic + device.signingPublic)
    }
    nonisolated static func receipt(channel: String, session: UUID, nonce: String) -> Data {
        Data("OneBoard/save/v1\n\(channel)\n\(session.uuidString)\n\(nonce)".utf8)
    }
    func cancel() {
        finished = true
        timeout?.cancel()
        timeout = nil
        offer = nil
    }
}

extension RemoteSession {
    func configureWake(_ peer: SavedRemote, enabled: Bool) {
        guard !peer.host, savedPeers.contains(where: { $0.id == peer.id && !$0.host }) else { return }
        vaultTask?.cancel()
        vaultTask = Task { [weak self,pairingVault] in
            do {
                let list = try await pairingVault.setWake(peer, enabled: enabled)
                guard !Task.isCancelled else { return }
                self?.savedPeers = list
            } catch {
                if !Task.isCancelled { self?.status = "未能保存按需唤醒设置" }
            }
        }
    }

    func markFirstFrameDisplayed() {
        guard !hosting, let link = viewer, link.connected else { return }
        let now = ContinuousClock.now
        link.timing.mark(.firstFrameDecoded, attemptID: link.attemptID, at: now)
        link.timing.mark(.firstFrameDisplayed, attemptID: link.attemptID, at: now)
    }

    func sendInvitation(_ link: RemoteLink, session: UUID, name: String) {
        link.timing.begin(attemptID: link.attemptID, hosting: false)
        let packet = SignalPacket(session: session, kind: .invite, value: name)
        guard link.cloudID == nil else { link.pipe.send(packet); return }
        link.savingTask = Task { [weak self,weak link,pairingVault] in
            let key = try? await pairingVault.identity().invitation
            guard let self, let link, self.active(link), !Task.isCancelled else { return }
            link.pairing.identify(key)
            if key != nil { self.status = "等待 Mac 确认 · 本机标识 \(link.pairing.identifier)" }
            var invitation = packet
            invitation.pairingKey = key
            invitation.supportsCloud = CloudMailbox.isConfigured
            link.pipe.send(invitation)
        }
    }

    func startPairingTimeout(_ link: RemoteLink) {
        let state = link.pairing
        guard state.choice == .trust, !state.finished, state.timeout == nil else { return }
        state.timeout = Task { [weak self,weak link] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard let self, let link, self.active(link), !link.pairing.finished else { return }
            link.savingTask?.cancel()
            self.completePairing(link, .unconfirmed)
        }
    }

    // The channels may open in either order. Advertise the same challenge
    // again when the viewer first requests its video quality.
    func offerPairing(_ link: RemoteLink) {
        let state = link.pairing
        guard hosting, link.connected, link.approved, link.cloudID == nil, state.choice == .trust,
              !state.finished, !state.processing, let key = state.key else { return }
        if let offer = state.offer { link.send(offer); return }
        state.processing = true
        link.savingTask = Task { [weak self,weak link,pairingVault] in
            do {
                let local = try await pairingVault.identity()
                let channel = try local.pair(with: key).channel
                guard let self, let link, self.active(link), !Task.isCancelled, !state.finished else { return }
                let offer = try RemoteEvent(kind: .pairOffer, value: state.nonce, identity: local.invitation)
                state.channel = channel
                state.offer = offer
                state.processing = false
                link.send(offer)
            } catch { if let link { self?.completePairing(link, .failed) } }
        }
    }

    func receivePairing(_ event: RemoteEvent, _ link: RemoteLink) {
        let state = link.pairing
        guard active(link), link.connected, link.approved, link.cloudID == nil, state.choice == .trust,
              !state.finished, let key = state.key, let session = link.uuid else { return }
        if hosting {
            #if os(macOS)
            guard event.kind == .pairReceipt, !state.processing, state.offer != nil, let channel = state.channel,
                  DeviceProof.verify(event.value, publicKey: key.suffix(32), challenge:
                    FirstPairing.receipt(channel: channel, session: session, nonce: state.nonce)) else { return }
            state.processing = true
            persistApproval(link, key: key, channel: channel)
            #endif
            return
        }
        if event.kind == .pairResult, let result = PairingResult(rawValue: event.code),
           result == .failed || state.channel != nil {
            guard let channel = state.channel else { completePairing(link, .failed); return }
            guard state.result == nil else { return }
            state.result = result
            link.savingTask = Task { [weak self,weak link,pairingVault] in
                do {
                    let list = try await pairingVault.resolveReceipt(channel: channel, session: session, result: result)
                    guard let self, let link, self.active(link), !Task.isCancelled, !state.finished else { return }
                    self.savedPeers = list
                    self.completePairing(link, result)
                    if result == .view || result == .document || result == .desktop,
                       let peer = list.first(where: { !$0.host && $0.id == channel }) {
                        self.recovery.watch(session: self, link: link, device: peer)
                    }
                } catch { if let link { self?.completePairing(link, .unconfirmed) } }
            }
            return
        }
        guard event.kind == .pairOffer, !state.processing, let remote = event.identity, remote.count == 64,
              UUID(uuidString: event.value)?.uuidString == event.value else { return }
        state.processing = true
        let name = link.name
        link.savingTask = Task { [weak self,weak link,pairingVault] in
            do {
                let local = try await pairingVault.identity()
                guard try local.invitation == key else { throw MailboxFailure.invalidBinding }
                let channel = try local.pair(with: remote).channel
                let proof = FirstPairing.receipt(channel: channel, session: session, nonce: event.value)
                let signature = try local.signer.signature(for: proof)
                let list = try await pairingVault.remember(remote: remote, name: name, host: false, pending: session)
                guard let self, let link, self.active(link), !Task.isCancelled, !state.finished else { return }
                self.vaultTask?.cancel()
                self.savedPeers = list
                state.channel = channel
                if !link.send(.init(kind: .pairReceipt, value: signature.base64EncodedString())) {
                    self.completePairing(link, .unconfirmed)
                }
            } catch { if let link { self?.completePairing(link, .failed) } }
        }
    }

    #if os(macOS)
    private func persistApproval(_ link: RemoteLink, key: Data, channel: String) {
        let name = link.name
        let known = savedPeers.first { $0.host && $0.id == channel }
        let displayID = display.flatMap(RemoteMacSession.identifier)
        let policy = Self.firstAccess(display: displayID, capture: capture.canResume && RemoteMacSession.usable,
                                      input: RemoteMacInput.hasAccess,
                                      wideArea: (link.pairing.supportsCloud && CloudMailbox.isConfigured) || WorkerTransport.defaultEndpoint != nil || known?.worker != nil)
        link.savingTask = Task { [weak self,weak link,pairingVault] in
            do {
                let list = try await pairingVault.remember(remote: key, name: name, host: true, firstGrant: policy)
                guard let self, let link, self.active(link), !Task.isCancelled, !link.pairing.finished else { return }
                self.vaultTask?.cancel()
                self.savedPeers = list
                guard let access = list.first(where: { $0.id == channel && $0.host })?.access,
                      access.live, policy != nil, access.display == displayID,
                      (known?.access == nil || self.waiting) else {
                    self.completePairing(link, .saved)
                    return
                }
                self.resumeStandby()
                self.completePairing(link, access.grants & 8 != 0 && RemoteMacInput.hasAccess ? .desktop : .view)
            } catch { if let link { self?.completePairing(link, .failed) } }
        }
    }

    static func firstAccess(display: String?, capture: Bool, input: Bool, wideArea: Bool) -> DeviceAccess? {
        guard capture, let display, UUID(uuidString: display) != nil else { return nil }
        return DeviceAccess(mode: .trusted, grants: input ? 11 : 1, display: display,
                            issued: DeviceAccess.now, expires: 0, wideArea: wideArea, resumeOnLaunch: true)
    }
    #endif

    private func completePairing(_ link: RemoteLink, _ result: PairingResult) {
        guard active(link), !link.pairing.finished else { return }
        link.pairing.cancel()
        link.pairing.result = result
        if hosting {
            guard link.send(.init(kind: .pairResult, code: result.rawValue)) else {
                status = "保存结果未送达，请在两端核对设备。"
                return
            }
            switch result {
            case .view, .document, .desktop: status = "已保存并授权，连接能力可在出门前自检中查看。"
            case .saved: status = "已保存设备，请在「设备权限」中检查待命条件。"
            default: status = result.title
            }
        } else {
            pairingResult = result
        }
    }
}

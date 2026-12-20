import Combine
import Foundation

extension PairingMaterial {
    var invitationServiceName: String { "OneBoard · " + String(channel.prefix(6)) }
}

private enum DiscoveryFailure: Error {
    case ambiguous, unavailable, rejected, changed

    var message: String {
        switch self {
        case .ambiguous: return "找到多台 Mac，请点选要连接的设备。"
        case .unavailable: return "未找到对应的邀请，请确认两台设备在同一网络、已允许本地网络访问且邀请仍有效。"
        case .rejected: return "配对码不正确或连接已中断，请核对后重试。"
        case .changed: return "配对码已更改，请重新连接。"
        }
    }
}

extension RemoteSession {
    var pinTargets: [RemoteDevice] {
        nearby.filter { RemoteShortCode.isService($0.name) }
    }

    var isValidPairingCode: Bool {
        RemoteShortCode.valid(pairingCode) || PairingMaterial(pairingCode) != nil
    }

    func quickConnect(_ target: RemoteDevice? = nil) {
        guard !hosting, !connecting, !connected, links.isEmpty, quickWork == nil else { return }
        guard isValidPairingCode else {
            status = "请输入 6 位配对码或扫描 Mac 上的二维码。"
            return
        }
        let code = pairingCode
        #if !REMOTE_POLICY_TESTS
        ensureQuickBrowser()
        #endif
        connecting = true
        status = "正在查找同网邀请"
        quickWork = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                let material: PairingMaterial
                if let scanned = PairingMaterial(code) {
                    material = scanned
                } else {
                    let pinDevice = try await self.findInvitation(settle: target == nil) { candidate in
                        guard RemoteShortCode.isService(candidate.name) else { return false }
                        guard let target else { return true }
                        if RemoteShortCode.isService(target.name) { return target == candidate }
                        return target.name == "OneBoard · " + String(candidate.name.suffix(6))
                    }
                    try self.checkQuickRequest(code)
                    self.status = "正在验证配对码"
                    material = try await self.exchangeShortCode(code, with: pinDevice)
                    try self.checkQuickRequest(code)
                    self.status = "正在连接 Mac"
                }
                // PIN discovery and the ordinary TLS listener can appear in either order.
                // Never forward the PIN to a TLS endpoint or try it on multiple devices.
                let name = material.invitationServiceName
                let peer = try await self.findInvitation { candidate in
                    #if ONEBOARD_REMOTE_UI_TESTS && os(iOS)
                    if PairingMaterial(code) != nil {
                        return target.map { $0 == candidate } ?? (candidate.id == "fixture")
                    }
                    #endif
                    guard candidate.name == name else { return false }
                    guard let target, !RemoteShortCode.isService(target.name) else { return true }
                    return candidate == target
                }
                try self.checkQuickRequest(code)
                self.quickWork = nil
                // connect consumes and clears the original material synchronously before TLS.
                self.pairingCode = material.code
                self.connect(peer)
            } catch {
                guard !Task.isCancelled else { return }
                self.quickWork = nil
                self.shortCode.stop()
                guard !self.hosting, self.links.isEmpty else { return }
                self.status = (error as? DiscoveryFailure ?? .unavailable).message
                self.connecting = false
            }
        }
    }

    func cancelQuickConnect() {
        guard let work = quickWork else { return }
        quickWork = nil
        work.cancel()
        shortCode.stop()
        if links.isEmpty && !hosting {
            pairingCode = ""
            connecting = false
            status = ""
        }
    }

    private func checkQuickRequest(_ code: String) throws {
        try Task.checkCancellation()
        guard !hosting, connecting, !connected, links.isEmpty, pairingCode == code else {
            throw DiscoveryFailure.changed
        }
    }

    // Wait for the initial Bonjour batch before selecting a unique PIN service.
    // A single deadline covers the whole search, including repeated empty batches.
    private func findInvitation(settle: Bool = false, matching: @escaping (RemoteDevice) -> Bool) async throws -> RemoteDevice {
        let candidates = $nearby.map { $0.filter(matching) }
            .removeDuplicates()
            .debounce(for: .milliseconds(settle ? 400 : 20), scheduler: DispatchQueue.main)
            .filter { !$0.isEmpty }
            .first()
            .timeout(.seconds(7), scheduler: DispatchQueue.main)
        for await batch in candidates.values {
            try Task.checkCancellation()
            guard batch.count == 1, let device = batch.first else { throw DiscoveryFailure.ambiguous }
            return device
        }
        throw DiscoveryFailure.unavailable
    }

    private func exchangeShortCode(_ code: String, with device: RemoteDevice) async throws -> PairingMaterial {
        // The stream also terminates when cancellation suppresses the terminal callback.
        let (stream, reply) = AsyncStream<PairingMaterial>.makeStream(bufferingPolicy: .bufferingNewest(1))
        shortCode.request(code, from: device) { material in
            if let material { reply.yield(material) }
            reply.finish()
        }
        for await material in stream { return material }
        throw DiscoveryFailure.rejected
    }
}

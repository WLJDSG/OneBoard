import AppKit
import Network

/// Batch only adjacent motion packets already waiting in the same main queue turn.
/// Clicks, gesture boundaries and changes of controller never share a batch.
struct RemoteMotionBuffer {
    private var pending: RemoteEvent?

    mutating func take() -> RemoteEvent? {
        defer { pending = nil }
        return pending
    }

    mutating func append(_ packet: RemoteEvent) -> RemoteEvent? {
        var next = packet
        let previous = take()
        defer { pending = next }
        guard let previous, previous.epoch == packet.epoch, previous.kind == packet.kind,
              previous.code == packet.code, previous.sequence < packet.sequence else { return previous }
        if packet.kind == .move { return nil }
        let x = previous.x + packet.x, y = previous.y + packet.y
        guard abs(x) <= 2048, abs(y) <= 2048 else { return previous }
        next.x = x
        next.y = y
        return nil
    }
}

extension RemoteSession {
    // An idle mailbox has no request or media yet. A manually opened, time-limited
    // invitation must stay visible and must never be cancelled as a background poll.
    func isIdleMailbox(_ link: RemoteLink) -> Bool {
        hosting && waiting && link.cloudID != nil && link.uuid == nil && !link.approved &&
            !link.connected && known(link)?.access?.live == true
    }
    var mayInvite: Bool {
        let busy = links.filter { !isIdleMailbox($0) }
        return hosting && busy.count < 3 && busy.allSatisfy { $0.connected } && expires == nil && receiving == nil
    }
    func invite() {
        guard mayInvite else { return }
        for link in links where isIdleMailbox(link) { remove(link, "") }
        revoke()
        capture.setLocallyPaused(true)
        let material = PairingMaterial()
        do {
            let parameters = material.parameters()
            parameters.acceptLocalOnly = true
            let listener = try NWListener(using: parameters)
            self.listener = listener
            var service = NWListener.Service(name: material.invitationServiceName, type: "_ob-remote._tcp")
            service.noAutoRename = true
            listener.service = service
            listener.stateUpdateHandler = { [weak self,weak listener] state in
                DispatchQueue.main.async {
                    guard let self, let listener, self.listener === listener else { return }
                    switch state {
                    case .ready:
                        guard self.invitation.isEmpty else { return }
                        self.invitation = material.code
                        self.status = "请在另一台设备上扫码连接。"
                        do {
                            try self.shortCode.publish(material) { [weak self, weak listener] pin in
                                guard let self, let listener, self.listener === listener else { return }
                                self.shortPIN = pin
                                self.status = pin.isEmpty ? "可扫描二维码连接。" :
                                    "扫码或输入 6 位配对码连接 \(material.invitationServiceName)"
                            }
                        } catch {
                            self.status = "暂时无法使用短码，请扫码连接。"
                        }
                    case .failed, .waiting:
                        self.endInvitation()
                        self.status = "请允许本地网络访问后重试。"
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self,weak listener] connection in
                DispatchQueue.main.async {
                    guard let self, let listener, self.listener === listener, self.links.count < 3,
                          self.links.allSatisfy({ $0.connected }) else { connection.cancel(); return }
                    let link = self.add(name: "正在验证设备", cloudID: nil)
                    link.pipe.start(connection)
                }
            }
            expires = Date().addingTimeInterval(90)
            inviteExpiry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(90))
                guard !Task.isCancelled, let self else { return }
                self.endInvitation()
                self.status = "邀请已到期"
            }
            listener.start(queue: .main)
        } catch {
            endInvitation()
            status = "无法创建局域网邀请"
        }
    }
    func listenCloud(_ device: SavedRemote) {
        guard mayInvite, links.count < 3, (CloudMailbox.isConfigured || resolvedWorkerURL(for: device) != nil), device.host else { return }
        revoke()
        let link = add(name: device.name, cloudID: device.id)
        status = "等待已配对的设备，10 分钟后关闭。"
        startCloud(link,device: device)
    }
    func endInvitation() {
        let hadInvitation = expires != nil
        inviteExpiry?.cancel()
        inviteExpiry = nil
        listener?.cancel()
        listener = nil
        shortCode.stop()
        shortPIN = ""
        for link in links where link.cloudID == nil && link.uuid == nil { remove(link,"邀请已关闭") }
        invitation = ""
        expires = nil
        if hadInvitation { status = "邀请已关闭" }
        capture.setLocallyPaused(receiving != nil)
    }
    func declineInvitation(_ link: RemoteLink) {
        guard hosting, active(link), !link.approved, let id = link.uuid else { return }
        link.pipe.send(.init(session: id, kind: .cancel, value: "declined"))
        remove(link, "已拒绝连接")
    }

    func approve(_ link: RemoteLink, trust: Bool = false) {
        guard hosting, receiving == nil, RemoteMacSession.usable, active(link), !link.approved,
              link.cloudID == nil || link.verified && known(link)?.access == nil else { return }
        guard authorize(link) else { remove(link,"无法批准观看"); return }
        link.localDesktopConsent = true
        if link.cloudID == nil, link.pairing.key != nil {
            link.pairing.decide(trust ? "trust" : "once")
        }
        if display != nil { startMedia(link); return }
        let source = RemoteFrames()
        attachFrameTimingCallbacks(source, for: link)
        frames = source
        status = "请在系统选择器中选择要共享的显示器"
        capture.present(onFrame: { [weak source] pixel, time in source?.push(pixel,time: time) },
            onReady: { [weak self,weak link] id in
                guard let self, let link, self.active(link) else { return }
                self.display = id
                link.timing.mark(.pickerCompleted, attemptID: link.attemptID)
                self.syncPrivacyCurtain()
                self.startMedia(link)
            }, onStop: { [weak self] _ in
                self?.sharingInterrupted("共享已停止，请检查屏幕录制权限或重新选择显示器。")
            })
    }

    /// A system interruption ends the entire shared display, including every peer
    /// that joined it. It never starts standby or changes the user's pause choice.
    func sharingInterrupted(_ reason: String) {
        guard hosting else { return }
        privacyCurtain.hide()
        privacyCurtain.resetDismissal()
        capture.stop()
        revoke()
        endInvitation()
        for peer in links { remove(peer, reason) }
        frames = nil
        display = nil
        receiving = nil
        relayAuthorization = nil
        if waiting { _ = pruneStandby() }
        status = reason
    }
    func configureReceiver(_ link: RemoteLink) {
        link.transfer.unattendedInbox = { [weak self,weak link] in
            guard let self, let link else { return false }
            return self.permitted(link,4)
        }
        link.transfer.canReceive = { [weak self,weak link] in
            guard let self, let link, self.active(link) else { return false }
            return (link.automatic == nil || self.permitted(link,4)) && self.hosting && link.connected && self.invitation.isEmpty &&
                (self.receiving == nil || self.receiving == link.id) && RemoteMacSession.usable
        }
        link.transfer.prepareToReceive = { [weak self,weak link] in
            guard let self, let link else { return }
            self.revoke()
            self.receiving = link.id
            self.capture.setLocallyPaused(true)
        }
        link.transfer.finishedReceiving = { [weak self,weak link] in
            guard let self, let link, self.receiving == link.id else { return }
            self.receiving = nil
            self.capture.setLocallyPaused(!self.invitation.isEmpty)
        }
    }
    func releaseControl() {
        capture.clearPanel()
        capture.canFollowSpace = nil
        input.revoke()
        if let link = links.first(where: { $0.id == controller }) {
            link.iconTask?.cancel()
            link.panelDeadline = nil
            link.applicationTask?.cancel()
            link.applicationTask = nil
            link.allowedApplications.removeAll()
            link.advertisedKeys.removeAll()
            link.send(.init(kind: .revoke,epoch: link.epoch))
        }
        controller = nil
    }
    func cancelGrant() {
        let pending = links.first { $0.id == granting }
        grantTask?.cancel()
        grantTask = nil
        granting = nil
        if let pending, pending.requesting {
            denyControl(pending, .cancelled)
            status = "已取消桌面授权"
        }
    }
    func denyControl(_ link: RemoteLink, _ reason: ControlDenial = .declined) {
        guard active(link) else { return }
        link.requesting = false
        objectWillChange.send()
        if !link.send(.init(kind: .denied, code: reason.rawValue)) {
            remove(link, "无法发送授权结果，连接已结束。")
        }
    }
    func revoke() {
        cancelGrant()
        event(OB_REMOTE_REVOKE_CONTROL)
        releaseControl()
    }
    func grant(_ link: RemoteLink) {
        guard hosting, active(link), link.connected, link.requesting, granting != link.id else { return }
        guard display != nil, receiving == nil, invitation.isEmpty else {
            denyControl(link, .unavailable)
            return
        }
        guard RemoteMacInput.hasAccess else {
            denyControl(link, .permission)
            status = "控制整个桌面需要在 Mac 上允许辅助功能。"
            return
        }
        link.requesting = false
        if let policy = link.automatic, policy.grants & 8 == 0 {
            guard permitted(link, 1), let device = known(link), accessWork == nil, granting == nil else {
                denyControl(link, .unavailable)
                return
            }
            granting = link.id
            grantTask = Task { [weak self, weak link, pairingVault] in
                do {
                    let list = try await pairingVault.upgradeDesktop(device)
                    guard let self, !Task.isCancelled else { return }
                    self.granting = nil
                    self.grantTask = nil
                    guard let link, self.active(link), self.known(link)?.access == policy,
                          let updated = list.first(where: { $0.host && $0.id == device.id }),
                          let index = self.savedPeers.firstIndex(where: { $0.id == device.id && $0.host })
                    else { return }
                    self.savedPeers[index] = updated
                    link.automatic = updated.access
                    guard self.desktopAllowed(link) else { self.denyControl(link, .unavailable); return }
                    if self.controller != nil { self.revoke() }
                    self.automaticControl(link)
                } catch {
                    guard let self, let link, !Task.isCancelled else { return }
                    self.granting = nil
                    self.grantTask = nil
                    self.denyControl(link, .unavailable)
                }
            }
        } else {
            guard desktopAllowed(link) else { denyControl(link, .unavailable); return }
            if controller != nil { revoke() }
            automaticControl(link)
        }
    }

    func sendBoardKeys(_ link: RemoteLink, icons: Bool = false) {
        guard controller == link.id, desktopAllowed(link) else { return }
        link.iconTask?.cancel()
        let bindings = RemoteHostBridge.registeredKeys()
        link.advertisedKeys = bindings.map(\.item)
        let epoch = link.epoch
        guard link.send(.init(kind: .boardKeys, epoch: epoch, bindings: link.advertisedKeys)), icons else { return }
        link.iconTask = Task { [weak link, weak self] in
            for (index, binding) in bindings.enumerated() {
                guard let path = binding.localApp, path.hasSuffix(".app"),
                      path.hasPrefix("/Applications/") || path.hasPrefix("/System/Applications/"),
                      !path.contains("/../") else { continue }
                guard !Task.isCancelled else { return }
                let pixels = await Task.detached(priority: .utility) { Self.iconPixels(path) }.value
                guard !Task.isCancelled, let self, let link, link.epoch == epoch, self.controller == link.id,
                      self.desktopAllowed(link) else { return }
                guard let pixels else { continue }
                var packet = Data([0xFE])
                withUnsafeBytes(of: epoch.bigEndian) { packet.append(contentsOf: $0) }
                packet.append(UInt8(index))
                packet.append(pixels)
                guard link.peer?.send(packet) == true else { return }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    nonisolated private static func iconPixels(_ path: String) -> Data? {
        let side = RemoteBoardKey.iconSide
        guard let image = NSWorkspace.shared.icon(forFile: path).cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: 4 * side, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return Data(bytes: bytes, count: RemoteBoardKey.iconBytes)
    }

    func receiveInput(_ message: RemoteEvent, _ link: RemoteLink) {
        let continuousScroll = message.kind == .scroll &&
            [RemoteScrollPhase.wheel, .changed, .momentumChanged].contains { $0.rawValue == message.code }
        if controller == link.id, message.epoch == link.epoch,
           (message.kind == .move || continuousScroll) {
            if let previous = link.motion.append(message) { applyInput(previous, link) }
            guard !link.motionScheduled else { return }
            link.motionScheduled = true
            DispatchQueue.main.async { [weak self, weak link] in
                guard let self, let link else { return }
                link.motionScheduled = false
                guard let packet = link.motion.take(), self.active(link) else { return }
                self.applyInput(packet, link)
            }
            return
        }
        if let previous = link.motion.take(), message.kind != .revoke && message.kind != .viewerState {
            applyInput(previous, link)
        }
        applyInput(message, link)
    }

    private func applyInput(_ message: RemoteEvent, _ link: RemoteLink) {
        switch message.kind {
        case .viewerState:
            guard active(link), link.approved, link.connected, message.code <= 2 else { return }
            receiveDeviceName(message.value, from: link)
            link.suspended = message.code == 2
            if link.suspended && controller == link.id { input.releaseAll() }
            link.videoPaused = message.code != 0
            capture.refreshHostVisibility()
            refreshDetail()
            link.peer?.setVideoPaused(link.videoPaused)
            beginDesktop(link)
        case .request:
            guard controller != link.id else { return }
            if link.automatic != nil { denyControl(link); return }
            guard !link.requesting else { return }
            link.requesting = true
            status = "\(link.name) 申请操作"
            NSApp?.requestUserAttention(.informationalRequest)
        case .revoke:
            guard controller == link.id, message.epoch == link.epoch else { return }
            revoke()
            status = "\(link.name) 已交还操作权限"
        case .bind:
            guard link.pairing.choice == nil, let key = message.identity, key.count == 64, link.binding == nil,
                  !link.saving, link.cloudID == nil else { link.send(.init(kind: .denied)); return }
            link.binding = key
            status = "请核对请求记住的设备"
        case .heartbeat: event(OB_REMOTE_HEARTBEAT, link, message)
        case .boardRefresh,.boardRun,.quickSearch,.move,.button,.key,.text,.scroll,.release,.openDocumentApp,.presentationAction,.desktopAction,.openLaunchpad:
            guard receiving == nil, controller == link.id,
                  desktopAllowed(link), RemoteMacInput.hasAccess,
                  event(OB_REMOTE_INPUT,link,message) == 1 else { return }
            if message.kind == .quickSearch || message.kind == .boardRun || message.kind == .openLaunchpad ||
                (message.kind == .key && message.down) {
                link.panelDeadline = .now.advanced(by: .seconds(3))
            }
            switch message.kind {
            case .openDocumentApp: launchDocumentApp(link,message:message)
            case .quickSearch: RemoteHostBridge.openLaunchpad(search: true)
            case .boardRefresh: sendBoardKeys(link, icons: true)
            case .boardRun:
                guard let item = link.advertisedKeys.first(where: { $0.id == message.value }),
                      let current = RemoteHostBridge.registeredKeys().first(where: { $0.item == item }) else {
                    sendBoardKeys(link)
                    return
                }
                input.releaseAll()
                if current.search { RemoteHostBridge.openLaunchpad(search: true) }
                else if current.launchpad { RemoteHostBridge.openLaunchpad() }
                else { input.runBinding(current) }
            case .openLaunchpad:
                RemoteHostBridge.openLaunchpad()
            case .desktopAction:
                guard let action = DesktopAction(rawValue: message.value),
                      input.perform(.desktop(action)) else { return }
            case .presentationAction:
                guard let action = PresentationAction(rawValue: message.value),
                      input.perform(.presentation(action)) else { return }
            case .move: input.move(x: message.x,y: message.y)
            case .button: input.button(x: message.x,y: message.y,button: Int(message.code),down: message.down)
            case .key: input.key(code: message.code,down: message.down)
            case .text: input.text(message.value)
            case .scroll:
                guard abs(message.x) <= 4096, abs(message.y) <= 4096 else { return }
                guard let phase = RemoteScrollPhase(rawValue: message.code) else { return }
                input.scroll(dx: Int(message.x), dy: Int(message.y), phase: phase)
            case .release: input.releaseAll()
            default: break
            }
        default: break
        }
    }
}

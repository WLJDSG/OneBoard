import AppKit
import Network
import CryptoKit

struct AccessRecord: Identifiable, Codable, Equatable {
    var id = UUID()
    var timestamp = Date()
    var name: String
    var action: String
    var peerID: String? = nil
    var endedAt: Date? = nil
    var controlled: Bool? = nil
    var recordKind: String? = nil // "session" for merged connection records
    static let key = "remote.connectionHistory.v1"

    static func stripLegacySuffix(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = trimmed.range(of: #" · [0-9a-fA-F]{4}$"#, options: .regularExpression) else {
            return trimmed
        }
        return String(trimmed[..<range.lowerBound])
    }

    static func collapseLegacyIfNeeded(_ rows: [AccessRecord]) -> [AccessRecord] {
        // Input is newest-first (as stored).
        var result: [AccessRecord] = []
        let sortedOldestFirst = rows.sorted { $0.timestamp < $1.timestamp }
        var openLegacyByName: [String: Int] = [:]

        for raw in sortedOldestFirst {
            if raw.recordKind == "session" {
                var clean = raw
                clean.name = stripLegacySuffix(raw.name)
                result.append(clean)
                continue
            }
            let cleanName = stripLegacySuffix(raw.name)
            switch raw.action {
            case "已验证无人值守授权":
                continue
            case "已连接":
                let entry = AccessRecord(
                    id: raw.id,
                    timestamp: raw.timestamp,
                    name: cleanName,
                    action: "仅观看",
                    peerID: raw.peerID,
                    endedAt: nil,
                    controlled: false,
                    recordKind: "session"
                )
                result.append(entry)
                openLegacyByName[cleanName] = result.count - 1
            case "已授予整个桌面操作":
                if let idx = openLegacyByName[cleanName],
                   raw.timestamp.timeIntervalSince(result[idx].timestamp) <= 180 {
                    result[idx].controlled = true
                    result[idx].action = "远程控制"
                } else {
                    let entry = AccessRecord(
                        id: raw.id,
                        timestamp: raw.timestamp,
                        name: cleanName,
                        action: "远程控制",
                        peerID: raw.peerID,
                        endedAt: nil,
                        controlled: true,
                        recordKind: "session"
                    )
                    result.append(entry)
                    openLegacyByName[cleanName] = result.count - 1
                }
            case "已断开":
                if let idx = openLegacyByName[cleanName] {
                    result[idx].endedAt = raw.timestamp
                    openLegacyByName.removeValue(forKey: cleanName)
                }
            default:
                var clean = raw
                clean.name = cleanName
                result.append(clean)
            }
        }
        return Array(result.sorted { $0.timestamp > $1.timestamp }.prefix(80))
    }

    static func durationSeconds(for record: AccessRecord, isActive: Bool, now: Date = Date()) -> Int? {
        guard record.recordKind == "session" else { return nil }
        if let endedAt = record.endedAt {
            return max(0, Int(endedAt.timeIntervalSince(record.timestamp).rounded()))
        }
        if isActive {
            return max(0, Int(now.timeIntervalSince(record.timestamp).rounded()))
        }
        return nil
    }

    static func displaySummary(for record: AccessRecord, isActive: Bool = true) -> String {
        guard record.recordKind == "session" else { return record.action }
        let label = record.controlled == true ? "远程控制" : "仅观看"
        guard let endedAt = record.endedAt else {
            if isActive {
                return record.controlled == true ? "正在控制桌面" : "正在观看屏幕"
            }
            return "\(label) · 已结束"
        }
        let seconds = max(0, Int(endedAt.timeIntervalSince(record.timestamp).rounded()))
        let duration: String
        if seconds < 60 {
            duration = "不足 1 分钟"
        } else if seconds < 3600 {
            duration = "\(seconds / 60) 分钟"
        } else {
            let h = seconds / 3600
            let m = (seconds % 3600) / 60
            duration = m > 0 ? "\(h) 小时 \(m) 分钟" : "\(h) 小时"
        }
        return "\(label) · \(duration)"
    }

    static func displayTime(_ date: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        let clock = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        if cal.isDate(date, inSameDayAs: now) {
            return "今天 \(clock)"
        }
        if let yesterday = cal.date(byAdding: .day, value: -1, to: now),
           cal.isDate(date, inSameDayAs: yesterday) {
            return "昨天 \(clock)"
        }
        return date.formatted(.dateTime.month().day().hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    static func disambiguator(for record: AccessRecord, savedPeers: [SavedRemote]) -> String? {
        guard let peerID = record.peerID, !peerID.isEmpty else { return nil }
        let sameNameCount = savedPeers.filter { $0.name == record.name }.count
        guard sameNameCount > 1 else { return nil }
        return String(peerID.suffix(4))
    }

    static func load() -> [Self] {
        guard let data = UserDefaults.standard.data(forKey: key), data.count <= 65536,
              let rows = try? JSONDecoder().decode([Self].self,from:data) else { return [] }
        let recent = Array(rows.filter { $0.timestamp.timeIntervalSinceNow > -30 * 86400 }.prefix(80))
        return collapseLegacyIfNeeded(recent)
    }
}

extension RemoteSession {
    private func persistHistory() {
        history = Array(history.filter { $0.timestamp.timeIntervalSinceNow > -30 * 86400 }.prefix(80))
        if let bytes = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(bytes, forKey: AccessRecord.key)
        }
    }

    func record(_ link: RemoteLink, _ action: String) {
        history.insert(AccessRecord(name: String(link.name.prefix(32)), action: action, peerID: link.cloudID), at: 0)
        persistHistory()
    }

    func recordSessionStart(_ link: RemoteLink) {
        let entry = AccessRecord(
            name: String(link.name.prefix(32)),
            action: "仅观看",
            peerID: link.cloudID,
            endedAt: nil,
            controlled: false,
            recordKind: "session"
        )
        link.historyID = entry.id
        history.insert(entry, at: 0)
        persistHistory()
    }

    func recordSessionControl(_ link: RemoteLink) {
        if let id = link.historyID, let idx = history.firstIndex(where: { $0.id == id }) {
            history[idx].controlled = true
            history[idx].action = "远程控制"
            persistHistory()
            return
        }
        let entry = AccessRecord(
            name: String(link.name.prefix(32)),
            action: "远程控制",
            peerID: link.cloudID,
            endedAt: nil,
            controlled: true,
            recordKind: "session"
        )
        link.historyID = entry.id
        history.insert(entry, at: 0)
        persistHistory()
    }

    func recordSessionEnd(_ link: RemoteLink) {
        if let id = link.historyID, let idx = history.firstIndex(where: { $0.id == id }) {
            history[idx].endedAt = Date()
            link.historyID = nil
            persistHistory()
        }
    }

    func clearHistory() {
        history = []
        UserDefaults.standard.removeObject(forKey: AccessRecord.key)
    }

    /// Returning from device settings can precede the Keychain write that starts standby.
    func browseIfIdle() {
        guard accessWork == nil, !waiting, expires == nil, links.isEmpty, !connected, !connecting else { return }
        hosting = false
        ensureQuickBrowser()
    }

    func setAccess(_ peer: SavedRemote, policy: DeviceAccess?) {
        guard hosting, peer.host else { return }
        if let policy {
            guard policy.live, RemoteMacSession.usable, RemoteMacSession.display(for: policy.display) != nil,
                  capture.canResume else {
                status = "请先允许屏幕录制，再选择可用的显示器。"
                return
            }
            guard policy.grants & 2 == 0 || RemoteMacInput.hasAccess else {
                status = "请先在系统设置中授予辅助功能权限。"
                return
            }
        }
        if policy != nil && savedPeers.filter({ $0.id != peer.id && $0.access?.live == true }).count >= 3 {
            status = "已为三台设备开启待命，请先关闭一台。"
            return
        }
        if powerOwner == peer.id { stopPowerLease() }
        cancelStandby(peer.id)
        savedPeers = savedPeers.map { value in
            var updated = value
            if updated.id == peer.id { updated.access = nil }
            return updated
        }
        for link in links where link.cloudID == peer.id || link.pairing.matches(peer) { remove(link,"授权已变更") }
        accessWork?.cancel()
        accessWork = Task { [weak self,pairingVault] in
            defer { if !Task.isCancelled { self?.accessWork = nil } }
            do {
                let updated = try await pairingVault.update(peer.id, access: policy)
                guard !Task.isCancelled, let self else { return }
                self.savedPeers = updated
                if policy != nil {
                    guard self.hosting else { return }
                    self.status = "待命已开启，请保持 Mac 已登录且未锁定。"
                    self.resumeStandby()
                    if let policy, let limit = policy.awayDeadline {
                        self.status = Self.allowsCrossNetwork(policy) ? "外出模式已开启，锁屏后需在 Mac 上解锁。" : "外出模式已开启，当前只允许同网连接。"
                        if policy.preventIdle == true { self.keepAwake(owner:peer.id,until:limit) }
                    }
                } else {
                    self.status = "已恢复每次确认"
                    if !updated.contains(where: { $0.access?.live == true }) { self.pauseStandby() }
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.pauseStandby()
                self?.status = "授权更新未写入钥匙串，本次待命已关闭。"
            }
        }
    }

    func keepAwake(owner id:String,until end:Date) {
        stopPowerLease()
        if power.start(until:end) { powerOwner = id }
        else { status = "已开启待命，防睡眠未生效，请接通电源。" }
    }

    func stopPowerLease() {
        power.stop()
        powerOwner = nil
    }

    private func syncStandbyRestoreMarker() {
        let hasLive = savedPeers.contains { $0.host && $0.access?.live == true }
        let paused = UserDefaults.standard.bool(forKey: "remote.standbyPaused")
        StandbyRestoreMarker.update { marker in
            marker.hasLiveStandby = hasLive
            marker.standbyPaused = paused
        }
    }

    func resumeStandby() {
        guard hosting, savedPeers.contains(where: { $0.host && $0.access?.live == true }) else { return }
        UserDefaults.standard.set(false,forKey:"remote.standbyPaused")
        waiting = true
        syncStandbyRestoreMarker()
        refreshStandby()
        guard waitingTask == nil else { return }
        waitingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled, self.waiting else { return }
                self.refreshStandby()
            }
        }
    }

    func pauseStandby(userInitiated: Bool = false) {
        if userInitiated { UserDefaults.standard.set(true,forKey:"remote.standbyPaused") }
        waiting = false
        syncStandbyRestoreMarker()
        if links.contains(where: { $0.id == controller && $0.pairing.choice == .trust }) { revoke() }
        waitingTask?.cancel()
        waitingTask = nil
        for id in Set(standby.keys).union(standbyWork.keys) { cancelStandby(id) }
        for link in links where link.automatic != nil || link.cloudID != nil && !link.approved {
            remove(link,"待命已关闭")
        }
        stopPowerLease()
    }

    func cancelStandby(_ id: String) {
        standbyWork.removeValue(forKey: id)?.cancel()
        standby.removeValue(forKey: id)?.cancel()
    }

    /// Prune existing leases without creating listeners or initiating connections.
    func pruneStandby() -> [SavedRemote] {
        guard waiting else { return [] }
        let allowed = savedPeers.filter { $0.host && $0.access?.live == true }
        if let powerOwner, !allowed.contains(where:{ $0.id == powerOwner }) { stopPowerLease() }
        guard !allowed.isEmpty else { pauseStandby(); status = "授权已到期"; return [] }
        for id in Set(standby.keys).union(standbyWork.keys) where !allowed.contains(where: { $0.id == id }) {
            cancelStandby(id)
        }
        return allowed
    }

    private func refreshStandby() {
        let allowed = pruneStandby()
        guard !allowed.isEmpty else { return }
        guard RemoteMacSession.usable else {
            for link in links where link.cloudID != nil { remove(link,"Mac 暂不可用") }
            return
        }
        for device in allowed.prefix(3) {
            if standby[device.id] == nil && standbyWork[device.id] == nil { listenSaved(device) }
            guard expires == nil, Self.allowsCrossNetwork(device.access), links.count < 3, !links.contains(where: { $0.cloudID == device.id })
            else { continue }
            if resolvedWorkerURL(for: device) != nil || CloudMailbox.isConfigured {
                let link = add(name: device.name, cloudID: device.id)
                startCloud(link,device:device)
            }
        }
    }

    private func listenSaved(_ device: SavedRemote) {
        standbyWork[device.id] = Task { [weak self,pairingVault] in
            defer { self?.standbyWork[device.id] = nil }
            do {
                let material = try await pairingVault.material(for: device)
                guard let self, self.waiting, !Task.isCancelled else { return }
                let listener = try NWListener(using: material.parameters())
                self.standby[device.id] = listener
                listener.service = .init(name: device.serviceName,type: "_ob-remote._tcp")
                listener.stateUpdateHandler = { [weak self,weak listener] state in
                    DispatchQueue.main.async {
                        guard let self, let listener, self.standby[device.id] === listener else { return }
                        if case .failed = state {
                            self.cancelStandby(device.id)
                            self.status = "待命连接失败，请检查本地网络权限。"
                        }
                    }
                }
                listener.newConnectionHandler = { [weak self,weak listener] connection in
                    DispatchQueue.main.async {
                        guard let self, let listener, self.standby[device.id] === listener,
                              self.waiting, RemoteMacSession.usable, device.access?.live == true,
                              !self.links.contains(where: { $0.cloudID == device.id && $0.uuid != nil }) else {
                            connection.cancel()
                            return
                        }
                        if let idle = self.links.first(where: { $0.cloudID == device.id }) {
                            self.remove(idle,"正在尝试局域网直连")
                        }
                        guard self.links.count < 3 else { connection.cancel(); return }
                        let link = self.add(name:device.name,cloudID:device.id)
                        self.deadline(link, seconds: 12)
                        link.pipe.start(connection)
                    }
                }
                listener.start(queue:.main)
            } catch { self?.status = "无法读取待命设备的身份" }
        }
    }

    func challenge(_ packet: SignalPacket,_ link: RemoteLink) {
        guard let device = known(link), RemoteMacSession.usable else { remove(link,"设备不可用"); return }
        let nonce = UUID().uuidString
        link.challenge = DeviceProof.message(channel:device.id,session:packet.session,nonce:nonce)
        link.pipe.send(.init(session:packet.session,kind:.binding,value:nonce))
        status = "等待主控设备验证身份"
    }

    func validateAccess(_ packet: SignalPacket,_ link: RemoteLink) {
        guard let challenge = link.challenge, packet.session == link.uuid, !link.verified,
              let device = known(link) else { return }
        link.challenge = nil
        guard RemoteMacSession.usable,
              DeviceProof.verify(packet.value,publicKey:device.signingPublic,challenge:challenge)
        else { remove(link,"设备身份验证失败"); return }
        link.verified = true
        guard let policy = device.access else {
            status = "已验证身份，请确认本次共享"
            NSApp?.requestUserAttention(.informationalRequest)
            return
        }
        guard waiting, !link.wan || Self.allowsCrossNetwork(policy), policy.permissions(verified:link.verified) & 1 != 0,
              let id = RemoteMacSession.display(for:policy.display), capture.canResume,
              display == nil || display == id, !links.contains(where: { $0.approved && !$0.connected }),
              authorize(link) else { remove(link,"授权已失效或共享显示器不可用"); return }
        link.automatic = policy
        if policy.mode == .timed {
            let now = DeviceAccess.now
            guard policy.expires > now else { remove(link,"授权已到期"); return }
            link.accessDeadline = Task { [weak self,weak link] in
                try? await Task.sleep(for:.milliseconds(policy.expires - now))
                guard !Task.isCancelled, let self,let link,self.active(link) else { return }
                if self.powerOwner == link.cloudID { self.stopPowerLease() }
                self.remove(link,"授权已到期")
            }
        }
        if display == id { startMedia(link); return }
        let source = RemoteFrames()
        attachFrameTimingCallbacks(source, for: link)
        frames = source
        capture.resume(displayID:id,onFrame:{ [weak source] pixel,time in source?.push(pixel,time:time) },
            onReady:{ [weak self,weak link] actual in
                guard let self, let link, self.active(link), actual == id, self.permitted(link,1) else {
                    self?.capture.stop()
                    if let link { self?.remove(link,"授权失效") }
                    return
                }
                self.display = actual
                link.timing.mark(.pickerCompleted, attemptID: link.attemptID)
                self.syncPrivacyCurtain()
                self.startMedia(link)
            }, onStop:{ [weak self] _ in
                self?.sharingInterrupted("系统已停止共享")
            })
    }

    func permitted(_ link: RemoteLink,_ requested: UInt32) -> Bool {
        guard let policy = link.automatic, waiting, link.verified, known(link)?.access == policy,
              policy.permissions(verified:link.verified) & requested == requested else { return false }
        return RemoteMacSession.usable && capture.canResume
    }

    func enforceAccess() {
        for link in links where link.automatic != nil && !permitted(link,1) {
            remove(link,"授权已失效")
        }
    }
    func desktopAllowed(_ link: RemoteLink) -> Bool {
        guard hosting, active(link), link.connected, link.approved, !link.suspended,
              let display else { return false }
        // permitted checks the same console state for trusted sessions.
        if let policy = link.automatic {
            return permitted(link, 8) && RemoteMacSession.identifier(display) == policy.display
        }
        return link.localDesktopConsent && RemoteMacSession.usable
    }

    // A legacy grant remains view-only until this Mac explicitly upgrades it.
    func beginDesktop(_ link: RemoteLink) {
        guard !link.beganControl, !link.suspended, active(link), link.connected, link.approved,
              link.localDesktopConsent || link.automatic != nil else { return }
        link.beganControl = true
        if !desktopAllowed(link) || controller != nil {
            link.requesting = true
            objectWillChange.send()
            link.send(.init(kind: .denied, code: ControlDenial.pending.rawValue))
            return
        }
        automaticControl(link)
    }

    func mayFollowSpace(_ link: RemoteLink) -> Bool {
        guard hosting, active(link), link.approved, link.connected, controller == link.id,
              receiving == nil, !links.contains(where: { $0 !== link && $0.approved }),
              desktopAllowed(link) else { return false }
        return true
    }

    func automaticControl(_ link: RemoteLink) {
        guard controller == nil, granting == nil, receiving == nil, desktopAllowed(link),
              let display, invitation.isEmpty else { denyControl(link, .unavailable); return }
        guard RemoteMacInput.hasAccess else {
            denyControl(link, .permission)
            status = "控制整个桌面需要在 Mac 上允许辅助功能。"
            return
        }
        guard input.authorize(displayID: display, scope: .desktop, onRevoke: { [weak self] in self?.revoke() }) else {
            denyControl(link, .unavailable)
            return
        }
        let epoch = event(OB_REMOTE_GRANT_CONTROL,link)
        guard epoch > 0 else { input.revoke(); denyControl(link, .unavailable); return }
        controller = link.id
        link.epoch = UInt64(epoch)
        guard link.send(.init(kind:.grant,epoch:link.epoch,code:2)) else {
            revoke()
            remove(link, "无法发送授权结果，连接已结束。")
            return
        }
        sendApplicationList(link)
        sendBoardKeys(link)
        do {
            capture.canFollowSpace = { [weak self, weak link] in
                guard let self, let link, self.input.scope == .desktop else { return false }
                return self.mayFollowSpace(link)
            }
        }
        recordSessionControl(link)
    }
}

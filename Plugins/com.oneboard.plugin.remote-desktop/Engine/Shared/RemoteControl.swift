import Foundation

// A zero code is the original, unscoped denial. Never display remote-provided strings.
enum ControlDenial: UInt16 {
    case declined = 1, cancelled = 2, permission = 3, document = 4, unavailable = 5, pending = 6

    var message: String {
        switch self {
        case .pending: return "请在 Mac 上确认控制整个桌面。"
        case .declined: return "Mac 未允许此操作"
        case .cancelled: return "Mac 已取消授权。"
        case .permission: return "请在 Mac 上允许辅助功能后重新连接。"
        case .document: return "请在 Mac 上确认桌面授权。"
        case .unavailable: return "暂时无法控制，请检查 Mac 的共享状态。"
        }
    }
}

// Zero preserves the wheel behavior of previous peers.
enum RemoteScrollPhase: UInt16 {
    case wheel, began, changed, ended, cancelled, momentumBegan, momentumChanged, momentumEnded
}

enum PresentationAction: String, Codable, CaseIterable {
    case play, black, exit

    static let keynoteBundleID = "com.apple.iWork.Keynote"

    var keyCodes: [UInt16] {
        switch self {
        case .play: return [58, 55, 35] // ⌥⌘P
        case .black: return [11]        // B
        case .exit: return [53]         // Esc
        }
    }

    static func isAllowed(bundleID: String?) -> Bool {
        bundleID == keynoteBundleID
    }
}

enum DesktopAction: String, Codable, CaseIterable {
    case missionControl, appWindows, showDesktop, spaceLeft, spaceRight, appSwitcher

    var keyCodes: [UInt16] {
        switch self {
        case .missionControl: return [59, 126] // ⌃↑
        case .appWindows: return [59, 125]   // ⌃↓
        case .showDesktop: return [103]       // F11
        case .spaceLeft: return [59, 123]      // ⌃←
        case .spaceRight: return [59, 124]     // ⌃→
        case .appSwitcher: return [55, 48]     // ⌘Tab
        }
    }

    var title: String {
        switch self {
        case .missionControl: return "调度中心"
        case .appWindows: return "应用窗口"
        case .showDesktop: return "显示桌面"
        case .spaceLeft: return "上一桌面"
        case .spaceRight: return "下一桌面"
        case .appSwitcher: return "切换应用"
        }
    }
}

struct RemoteBoardKey: Identifiable, Codable, Equatable {
    let id: String
    let title: String
    let legend: String
    var icon: UInt8? = nil
    enum CodingKeys: String, CodingKey { case id = "i", title = "t", legend = "l", icon = "s" }

    // Append only. The wire ID carries no path, URL or user content.
    static let visuals: [(kind: String, symbol: String, color: String)] = [
        ("clipboard", "doc.on.clipboard.fill", "indigo"),
        ("screenshot", "viewfinder", "blue"),
        ("screenshotHistory", "clock.arrow.circlepath", "indigo"),
        ("screenRecording", "record.circle.fill", "red"),
        ("screenMemory", "sparkles", "blue"),
        ("knowledgeBase", "brain.head.profile", "purple"),
        ("fileIndex", "doc.text.magnifyingglass", "orange"),
        ("webArchive", "doc.richtext.fill", "teal"),
        ("translate", "character.bubble.fill", "teal"),
        ("gateway", "network", "cyan"),
        ("networkCapture", "antenna.radiowaves.left.and.right", "teal"),
        ("fileProcessing", "square.stack.3d.up.fill", "blue"),
        ("todo", "calendar.badge.clock", "green"),
        ("addTodo", "plus.circle.fill", "mint"),
        ("calendar", "calendar", "red"),
        ("status", "cpu.fill", "purple"),
        ("textTools", "wrench.and.screwdriver.fill", "blue"),
        ("polish", "wand.and.stars", "pink"),
        ("openPolish", "pencil.and.outline", "pink"),
        ("summarize", "text.quote", "indigo"),
        ("openSummarize", "doc.text.magnifyingglass", "indigo"),
        ("explainError", "ladybug.fill", "orange"),
        ("openExplainError", "exclamationmark.bubble.fill", "orange"),
        ("localIP", "wifi", "teal"),
        ("json", "curlybraces", "blue"),
        ("jwt", "key.fill", "purple"),
        ("timestamp", "clock.fill", "cyan"),
        ("crypto", "lock.fill", "gray"),
        ("diff", "arrow.left.arrow.right.square", "blue"),
        ("regex", "textformat.abc", "purple"),
        ("cron", "clock.arrow.2.circlepath", "orange"),
        ("uuidUlid", "number.square", "teal"),
        ("qrGen", "qrcode", "indigo"),
        ("qrScan", "qrcode.viewfinder", "green"),
        ("commandPalette", "magnifyingglass", "blue"),
        ("launchpad", "square.grid.3x3.fill", "indigo"),
        ("app", "app.fill", "blue"),
        ("file", "doc.fill", "gray"),
        ("folder", "folder.fill", "blue"),
        ("web", "globe", "cyan"),
        ("shortcut", "sparkles", "pink")
    ]
    static func iconID(_ kind: String) -> UInt8? {
        visuals.firstIndex { $0.kind == kind }.map { UInt8($0) }
    }
    var visual: (kind: String, symbol: String, color: String) {
        guard let icon, Int(icon) < Self.visuals.count else { return ("", "square.grid.2x2.fill", "indigo") }
        return Self.visuals[Int(icon)]
    }
    static let iconSide = 30
    static let iconBytes = iconSide * iconSide * 4

}

struct RemoteApplication: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let symbol: String
}

extension RemoteSession {
    func openApplication(_ application:RemoteApplication) {
        guard controlling, applications.contains(application) else { return }
        releaseAll()
        submit(.init(kind:.openDocumentApp,value:application.id))
    }
    func sendPresentationAction(_ action: PresentationAction) {
        guard controlling else { return }
        submit(.init(kind: .presentationAction, value: action.rawValue))
    }
    func sendDesktopAction(_ action: DesktopAction) {
        guard controlling, desktopControl else { return }
        submit(.init(kind: .desktopAction, value: action.rawValue))
    }
    func refreshBoardKeys() {
        guard controlling && desktopControl else { return }
        submit(.init(kind: .boardRefresh))
    }

    func runBoardKey(_ item: RemoteBoardKey) {
        guard controlling && desktopControl, boardKeys.contains(item) else { return }
        releaseAll()
        submit(.init(kind: .boardRun, value: item.id))
    }

    func quickSearch() {
        guard controlling && desktopControl else { return }
        releaseAll()
        submit(.init(kind: .quickSearch))
    }

    func openLaunchpad() {
        guard controlling else { return }
        submit(.init(kind: .openLaunchpad))
    }
    #if os(macOS)
    func sendApplicationList(_ link:RemoteLink) {
        link.applicationTask?.cancel()
        let epoch = link.epoch
        link.applicationTask = Task { [weak self,weak link] in
            let apps = await RemoteApplications.installed()
            guard let self, let link, !Task.isCancelled, self.active(link),
                  self.controller == link.id, link.epoch == epoch else { return }
            link.allowedApplications = Set(apps.map(\.id))
            link.send(.init(kind:.applicationList,epoch:epoch,applications:apps))
            link.applicationTask = nil
        }
    }

    func launchDocumentApp(_ link:RemoteLink, message:RemoteEvent) {
        guard link.applicationTask == nil, link.allowedApplications.contains(message.value) else { return }
        let epoch = link.epoch
        let valid: @MainActor () -> Bool = { [weak self,weak link] in
            guard let self, let link, self.active(link), self.controller == link.id, link.epoch == epoch,
                  RemoteMacSession.usable, RemoteMacInput.hasAccess, self.receiving == nil else { return false }
            return self.desktopAllowed(link)
        }
        input.releaseAll()
        link.applicationTask = Task { [weak self, weak link] in
            let ok = await RemoteApplications.open(message.value,allowed:valid)
            guard let self, let link, self.active(link), link.epoch == epoch, !Task.isCancelled else { return }
            link.applicationTask = nil
            if !ok { link.send(.init(kind:.denied)) }
        }
    }
    #endif
    func requestControl() {
        guard let link = viewer, link.connected, !controlling, link.send(RemoteEvent(kind: .request)) else { return }
        status = "等待 Mac 授予操作权限"
    }
    func move(x: Double,y: Double) { submit(.init(kind: .move,x: x,y: y)) }
    func button(x: Double,y: Double,button: Int,down: Bool) {
        guard (0...1).contains(button) else { return }
        submit(.init(kind: .button,x: x,y: y,code: UInt16(button),down: down))
    }
    func scroll(dx: Int, dy: Int, phase: RemoteScrollPhase = .wheel) {
        submit(.init(kind: .scroll, x: Double(dx), y: Double(dy), code: phase.rawValue))
    }
    func key(code: UInt16,down: Bool) { submit(.init(kind: .key,code: code,down: down)) }
    func text(_ value: String) {
        guard !value.isEmpty, value.utf16.count <= 256 else { status = "一次最多输入 256 个字符"; return }
        submit(.init(kind: .text,value: value))
    }
    func releaseAll() { submit(.init(kind: .release)) }
    /// Releases held inputs first, then explicitly hands control back while staying in view-only mode.
    func relinquishControl() {
        guard !hosting, controlling, let link = viewer, link.connected, link.epoch > 0 else { return }
        releaseAll()
        let epoch = link.epoch
        _ = link.send(.init(kind: .revoke, epoch: epoch))
        applications = []
        searchRegion = nil
        boardKeys = []
        controlling = false
        desktopControl = false
        status = "已切回观看"
    }
    func sendFile(_ url: URL) {
        guard let link = viewer, link.connected else { return }
        link.transfer.sendFile(url)
    }
    func submit(_ event: RemoteEvent) {
        guard !suspended, controlling, let link = viewer, link.connected, link.epoch > 0 else { return }
        link.sequence += 1
        var packet = event
        packet.epoch = link.epoch
        packet.sequence = link.sequence
        if packet.kind == .move, link.peer?.hasMotionChannel == true, let binary = packet.encodeMotionBinary() {
            _ = link.peer?.sendMotion(binary)
            return
        }
        if !link.send(packet), event.kind != .move { remove(link, "输入通道拥堵，连接已结束。") }
    }
    func handle(_ event: RemoteEvent, _ link: RemoteLink) {
        if hosting {
            #if os(macOS)
            receiveInput(event,link)
            #endif
            return
        }
        switch event.kind {
        case .grant where event.epoch > link.epoch:
            link.epoch = event.epoch
            controlling = true
            desktopControl = (event.code == 2)
            status = desktopControl ? "可操作整个桌面" : "可操作已授权文稿"
        case .searchRegion where desktopControl && controlling && event.epoch == link.epoch:
            if let area = event.region {
                guard area.width > 0.02, area.height > 0.02,
                      CGRect(x: 0, y: 0, width: 1, height: 1).contains(area) else { return }
            }
            searchRegion = event.region
        case .boardKeys where desktopControl && controlling && event.epoch == link.epoch:
            guard let list = event.bindings, list.count <= 49, Set(list.map(\.id)).count == list.count,
                  list.allSatisfy({ $0.id.utf8.count <= 12 && $0.title.utf8.count <= 48 && $0.legend.utf8.count <= 16 })
            else { return }
            boardKeys = list
        case .applicationList where controlling && event.epoch == link.epoch:
            guard let items = event.applications, items.count <= 5,
                  Set(items.map(\.id)).count == items.count,
                  items.allSatisfy({ $0.name.utf8.count <= 60 && $0.symbol.utf8.count <= 50 && $0.id.utf8.count <= 70 })
            else { return }
            applications = items
        case .revoke where event.epoch == link.epoch:
            applications = []
            searchRegion = nil
            boardKeys = []
            controlling = false
            desktopControl = false
            status = "已切回观看"
        case .bound where link.saving && link.cloudID == nil:
            guard let bytes = event.identity, bytes.count == 64 else { return }
            storeBinding(link, bytes)
        case .worker:
            if let url = URL(string: event.value) { saveWorker(url,link: link,publish: false) }
        case .denied:
            if let denial = ControlDenial(rawValue: event.code) {
                status = denial.message
                return
            }
            link.saving = false
            status = "Mac 未允许此操作"
        default: return
        }
    }
    func saveForCloud() {
        guard let link = viewer, link.pairing.choice == nil, link.connected, !link.saving, link.cloudID == nil else { return }
        link.saving = true
        link.savingTask = Task { [weak self,weak link] in
            do {
                let bytes = try await RemoteVault.shared.identity().invitation
                guard let self, let link, self.active(link), !Task.isCancelled else { return }
                link.saving = link.send(RemoteEvent(kind: .bind, identity: bytes))
                self.status = link.saving ? "等待 Mac 确认配对" : "配对请求未发出"
            } catch {
                link?.saving = false
                self?.status = "无法读取本机设备身份"
            }
        }
    }

    func storeBinding(_ link: RemoteLink, _ bytes: Data) {
        let isHost = hosting
        link.saving = true
        link.binding = nil
        objectWillChange.send()
        link.savingTask = Task { [weak self,weak link] in
            defer { link?.saving = false }
            do {
                let local = try await RemoteVault.shared.identity().invitation
                guard let self, let link, self.active(link), !Task.isCancelled else { return }
                let list = try await RemoteVault.shared.remember(remote: bytes, name: link.name, host: isHost)
                guard self.active(link), !Task.isCancelled else { return }
                self.savedPeers = list
                if isHost { link.send(.init(kind: .bound, identity: local)) }
                self.status = "已记住这台设备"
            } catch {
                link?.send(.init(kind: .denied))
                self?.status = "配对未保存，请检查钥匙串或已记住的设备。"
            }
        }
    }
}

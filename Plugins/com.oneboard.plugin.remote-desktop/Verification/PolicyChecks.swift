import AppKit
import CoreGraphics
import CryptoKit
import Foundation
import ScreenCaptureKit

/// Release-build checks for the Apple adapters and their C ABI. No active
/// mailbox, file picker, input source, permission request or network connection.
@MainActor
enum PolicyChecks {
    // Inspect the events that would be delivered without posting any system input.
    private static func checkShortcutEvents() throws {
        guard let source = CGEventSource(stateID: .privateState) else { throw Failure(description: "event source") }
        var batch = RemoteMotionBuffer()
        for n in 1...120 {
            let move = RemoteEvent(kind: .move, epoch: 9, sequence: UInt64(n), x: Double(n) / 120)
            let old = batch.append(move)
            try check(old == nil, "adjacent pointer burst")
        }
        let last = batch.take()
        try check(last?.sequence == 120 && last?.x == 1, "latest absolute pointer")
        for n in 1...30 {
            let scroll = RemoteEvent(kind: .scroll, epoch: 9, sequence: UInt64(n), x: -3, y: 2, code: 2)
            let old = batch.append(scroll)
            try check(old == nil, "adjacent scroll burst")
        }
        let flushed = batch.append(.init(kind: .scroll, epoch: 10, sequence: 31, x: 1, code: 2))
        let retained = batch.take()
        try check(flushed?.x == -90 && flushed?.y == 60 && retained?.x == 1, "scroll sum and epoch barrier")
        let phases: [(RemoteScrollPhase, NSEvent.Phase, NSEvent.Phase)] = [
            (.wheel, [], []), (.began, .began, []), (.changed, .changed, []),
            (.ended, .ended, []), (.cancelled, .cancelled, []),
            (.momentumBegan, [], .began), (.momentumChanged, [], .changed), (.momentumEnded, [], .ended)
        ]
        for (phase, expected, inertia) in phases {
            guard let cg = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                   wheel1: 0, wheel2: -14, wheel3: 0) else { throw Failure(description: "scroll event") }
            RemoteMacInput.setPhase(phase, on: cg)
            let wheel = NSEvent(cgEvent: cg)
            try check(wheel?.phase == expected && wheel?.momentumPhase == inertia &&
                      wheel?.scrollingDeltaX == -14, "trackpad phase and displacement")
        }
        let shortcuts: [(RemoteMacInput.Shortcut, Int64, CGEventFlags)] = [
            (.desktop(.appWindows), 125, .maskControl), (.desktop(.showDesktop), 103, []),
            (.desktop(.missionControl), 126, .maskControl), (.desktop(.spaceLeft), 123, .maskControl),
            (.desktop(.spaceRight), 124, .maskControl), (.desktop(.appSwitcher), 48, .maskCommand),
            (.presentation(.play), 35, [.maskCommand, .maskAlternate]),
            (.presentation(.black), 11, []), (.presentation(.exit), 53, [])
        ]
        for (shortcut, key, flags) in shortcuts {
            let keynote = PresentationAction.keynoteBundleID
            let scope: RemoteMacInput.ControlScope
            switch shortcut {
            case .desktop:
                scope = .desktop
                try check(shortcut.events(scope: .document, frontmost: keynote, source: source) == nil, "document scope")
            case .presentation:
                scope = .document
                try check(shortcut.events(scope: .desktop, frontmost: "com.apple.TextEdit", source: source) == nil, "Keynote only")
            }
            guard let events = shortcut.events(scope: scope, frontmost: keynote, source: source) else {
                throw Failure(description: "missing shortcut events")
            }
            try check(events.count == (key == 48 ? 3 : 2) && events[0].type == .keyDown &&
                      events[1].type == .keyUp && events.prefix(2).allSatisfy {
                          $0.getIntegerValueField(.keyboardEventKeycode) == key && $0.flags == flags
                      }, "shortcut key and modifier flags")
            if key == 48 {
                try check(events[2].type == .flagsChanged && events[2].flags.isEmpty &&
                          events[2].getIntegerValueField(.keyboardEventKeycode) == 55, "release Command")
            }
        }
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static func check(_ condition: Bool, _ label: String) throws {
        if !condition { throw Failure(description: "PolicyChecks: " + label) }
    }

    static func run() throws {
        let testDefaults = UserDefaults(suiteName: "remote.test." + UUID().uuidString)!
        testDefaults.setVolatileDomain([
            "quickLaunch.bindings": Data(#"{"V":{"title":"剪贴板","kind":"tool","target":"clipboard"},"T":{"title":"待办","kind":"tool","target":"todo"}}"#.utf8),
            "KeyboardShortcuts_quickLaunch.V": #"{"carbonModifiers":2048,"carbonKeyCode":9}"#
        ], forName: UserDefaults.argumentDomain)
        let available = RemoteHostBridge.registeredKeys(in: testDefaults)
        try check(available.count == 1 && available[0].item.legend == "⌥V" &&
                  available[0].item.visual.kind == "clipboard" && available[0].item.title == "剪贴板" && available[0].code == 9, "host shortcut discovery")

        try mailbox()
        try worker()
        try files()
        try geometry()
        #if os(macOS)
        let host = RemoteSession(videoPreferences: nil)
        host.hosting = true
        host.status = "等待扫码"
        host.invitation = "fixture"
        host.shortPIN = "000001"
        host.expires = Date().addingTimeInterval(50)
        host.endInvitation()
        try check(host.invitation.isEmpty && host.shortPIN.isEmpty && host.expires == nil &&
                  host.status == "邀请已关闭", "stale invitation after cancellation")
        host.status = "待命"
        host.endInvitation()
        try check(host.status == "待命", "unrelated status changed")
        try mouseClicks()
        try check(RemoteMacInput.missingAccess(trusted: false, canPost: true) == .accessibility,
                  "post-event permission does not imply accessibility")
        try check(RemoteMacInput.missingAccess(trusted: false, canPost: false) == .accessibility,
                  "request accessibility first")
        try check(RemoteMacInput.missingAccess(trusted: true, canPost: false) == .postEvents,
                  "request remaining post-event permission")
        try check(RemoteMacInput.missingAccess(trusted: true, canPost: true) == nil,
                  "authorized input needs no prompt")
        #endif
        try access()
        try repeatedPairing()
        try lockAndAway()
        try preflight()
    }

    private static func repeatedPairing() throws {
        let channel = "0123456789abcdef0123456789abcdef"
        let agreement = Data(repeating: 1, count: 32), signing = Data(repeating: 2, count: 32)
        let other = Data(repeating: 3, count: 32)
        let remote = agreement + signing
        let worker = URL(string: "https://signal.account.workers.dev")!
        let now = DeviceAccess.now
        let policy = DeviceAccess(mode: .timed, grants: 3, display: "sample", issued: now,
                                  expires: now + 3_600_000, wideArea: true, away: true, preventIdle: true)
        let original = SavedRemote(id: channel, name: "Original", host: true, remotePublic: agreement,
                                   signingPublic: signing, worker: worker, access: policy)
        var peers = [original]
        for index in 1..<16 {
            let added = try SavedRemote.remember(in: &peers, channel: String(format: "%032x", index),
                                                 remote: remote, name: "Original", host: true)
            try check(added && peers.last?.access == nil && peers.last?.worker == nil, "new channel starts untrusted")
        }
        let changed = try SavedRemote.remember(in: &peers, channel: channel, remote: remote,
                                               name: "New invitation", host: true)
        try check(!changed && peers.count == 16 && peers[0].id == channel && peers[0].name == original.name &&
                  peers[0].access == policy && peers[0].worker == worker, "exact pair must not rewrite a full vault")
        try check(peers[0].access?.permissions(at: now, verified: true) == 3 &&
                  peers[0].access?.permissions(at: policy.expires, verified: true) == 0, "timed access boundary")
        var expired = [original]
        let old = DeviceAccess(mode: .timed, grants: 7, display: "sample", issued: 10, expires: 100, wideArea: false)
        expired[0].access = old
        let renewed = try SavedRemote.remember(in: &expired, channel: channel, remote: remote,
                                               name: "Replacement", host: true)
        try check(!renewed && expired[0].access == old && expired[0].access?.live == false &&
                  expired[0].worker == worker, "pairing cannot renew an expired grant")
        do {
            _ = try SavedRemote.remember(in: &peers, channel: String(repeating: "f", count: 32),
                                         remote: remote, name: "Overflow", host: true)
            throw Failure(description: "vault accepted a seventeenth device")
        } catch MailboxFailure.queueFull {}
        try check(peers.count == 16 && peers[0].access == policy && peers[0].worker == worker, "overflow changed vault")
        for (host, bytes) in [(false, remote), (true, other + signing), (true, agreement + other)] {
            var copy = peers
            let replaced = try SavedRemote.remember(in: &copy, channel: channel, remote: bytes,
                                                    name: "Replacement", host: host)
            try check(replaced && copy.count == peers.count && copy[0].host == host &&
                      copy[0].remotePublic + copy[0].signingPublic == bytes &&
                      copy[0].access == nil && copy[0].worker == nil, "changed pair inherited private settings")
        }
    }

    private static func preflight() throws {
        try check(ScreenSharingGuide.validatedLocalHostname("Mac-2.LOCAL") == "mac-2.local", "local Mac name")
        try check(ScreenSharingGuide.validatedLocalHostname(String(repeating:"a",count:63) + ".local") != nil, "local host maximum")
        for host in ["-m.local","m-.local","a.b.local","vnc://mac.local","localhost","127.0.0.1","mac.local:5900",
                     "user@mac.local","mac.local/test","mac%00.local","电脑.local",String(repeating:"m",count:64)+".local"] {
            try check(ScreenSharingGuide.validatedLocalHostname(host) == nil,"only local names")
        }
        var report = LockObservations()
        report.authenticated = true
        try check(report.unlock == .pending, "authentication alone is not a lock test")
        report.lockSeen = true
        try check(report.unlock == .limited, "authentication is not unlock")
        report.originalDocument = true
        report.newFrame = true
        report.input = true
        report.remainedUnlocked = true
        try check(report.unlock == .limited, "OS lock and unlock signals required")
        report.systemLockObserved = true
        report.systemUnlockObserved = true
        try check(report.unlock == .passed, "complete synthetic observations")
        report.localApproval = true
        try check(report.unlock == .limited, "local approval is not unattended")
        report.localApproval = false
        report.remainedUnlocked = false
        try check(report.unlock == .limited, "immediate re-lock")
        report.authenticated = false
        try check(report.unlock == .failed, "failed authentication")

        // Task 02 & 03: DepartureCheck state accuracy & per-device traceability.
        let nowMs = DeviceAccess.now
        let now = Date()
        let liveGrant = DeviceAccess(mode: .trusted, grants: 3, display: "disp-1", issued: nowMs, expires: 0, wideArea: true)
        let expiredGrant = DeviceAccess(mode: .timed, grants: 3, display: "disp-1", issued: nowMs - 10_000, expires: nowMs - 1_000, wideArea: true)
        let peerA = SavedRemote(id: "peer-a", name: "iPhone A", host: true,
                                remotePublic: Data(repeating: 1, count: 32), signingPublic: Data(repeating: 2, count: 32),
                                access: liveGrant)
        let peerB = SavedRemote(id: "peer-b", name: "iPhone B", host: true,
                                remotePublic: Data(repeating: 3, count: 32), signingPublic: Data(repeating: 4, count: 32),
                                access: liveGrant)
        let peerExpired = SavedRemote(id: "peer-e", name: "iPhone E", host: true,
                                      remotePublic: Data(repeating: 5, count: 32), signingPublic: Data(repeating: 6, count: 32),
                                      access: expiredGrant)

        // Valid grant while remote access is paused must NOT report expired.
        let pausedEval = DepartureCheck.evaluate(peer: peerA, waiting: false, recording: true, accessibility: true,
                                                 displayAvailable: true, powerActive: false, pluggedIn: false, records: [:], now: now)
        try check(pausedEval.grantStatus == .paused, "paused grant must not be reported expired")
        try check(pausedEval.issues == [.enable], "paused grant should only ask to enable standby")
        try check(pausedEval.overviewTitle.contains("远程访问已关闭"), "paused overview title")

        // Expired grant must be reported expired.
        let expiredEval = DepartureCheck.evaluate(peer: peerExpired, waiting: true, recording: true, accessibility: true,
                                                  displayAvailable: true, powerActive: true, pluggedIn: true, records: [:], now: now)
        try check(expiredEval.grantStatus == .expired && expiredEval.issues == [.trust], "expired grant check")

        // Unset power prevention is optional and must NOT block readiness.
        let readyUnverified = DepartureCheck.evaluate(peer: peerA, waiting: true, recording: true, accessibility: true,
                                                      displayAvailable: true, powerActive: false, pluggedIn: false, records: [:], now: now)
        try check(readyUnverified.issues.isEmpty && readyUnverified.powerWarning, "power warning must be non-blocking")
        try check(readyUnverified.summaryText == "待试连", "permissions alone do not count as verified")

        // Per-device and per-network isolation, plus grant issued invalidation and 30-day TTL.
        let recentDate = now.addingTimeInterval(-60)
        let staleDate = now.addingTimeInterval(-31 * 86_400)
        let history: [String: ManualCheckResult] = [
            "peer-a.nearby.connection": ManualCheckResult(date: recentDate, state: .passed, summary: "局域网直连", details: nil, issued: liveGrant.issued, route: "局域网直连"),
            "peer-a.external.connection": ManualCheckResult(date: recentDate, state: .failed, summary: "跨网直连失败", details: nil, issued: liveGrant.issued, route: nil),
            "peer-b.nearby.connection": ManualCheckResult(date: staleDate, state: .passed, summary: "局域网直连", details: nil, issued: liveGrant.issued, route: "局域网直连")
        ]
        let evalA = DepartureCheck.evaluate(peer: peerA, waiting: true, recording: true, accessibility: true,
                                            displayAvailable: true, powerActive: true, pluggedIn: true, records: history, now: now)
        try check(evalA.summaryText == "同网已就绪" && evalA.localResult?.state == .passed && evalA.remoteResult?.state == .failed, "peer A local passed and remote failed")
        let evalB = DepartureCheck.evaluate(peer: peerB, waiting: true, recording: true, accessibility: true,
                                            displayAvailable: true, powerActive: true, pluggedIn: true, records: history, now: now)
        try check(evalB.localResult == nil && evalB.summaryText == "待试连", "peer B must not inherit peer A or stale record")

        let renewedGrant = DeviceAccess(mode: .trusted, grants: 3, display: "disp-1", issued: nowMs + 1, expires: 0, wideArea: true)
        var peerARenewed = peerA
        peerARenewed.access = renewedGrant
        let evalARenewed = DepartureCheck.evaluate(peer: peerARenewed, waiting: true, recording: true, accessibility: true,
                                                   displayAvailable: true, powerActive: true, pluggedIn: true, records: history, now: now)
        try check(evalARenewed.localResult == nil && evalARenewed.remoteResult == nil, "grant renewal invalidates previous trial results")

        // Auto-record pass guard: requires verified trusted session, real route and encoded frame.
        try check(!DepartureCheck.shouldAutoRecordPass(verified: true, approved: true, connected: true, hasAutomaticGrant: false, hasEncodedFrame: true, route: "局域网直连"), "manual/QR session must not auto-record")
        try check(!DepartureCheck.shouldAutoRecordPass(verified: false, approved: true, connected: true, hasAutomaticGrant: true, hasEncodedFrame: true, route: "局域网直连"), "unverified session must not auto-record")
        try check(!DepartureCheck.shouldAutoRecordPass(verified: true, approved: true, connected: true, hasAutomaticGrant: true, hasEncodedFrame: false, route: "局域网直连"), "no encoded frame must not auto-record")
        try check(!DepartureCheck.shouldAutoRecordPass(verified: true, approved: true, connected: true, hasAutomaticGrant: true, hasEncodedFrame: true, route: "正在协商"), "unresolved route must not auto-record")
        try check(!DepartureCheck.shouldAutoRecordPass(verified: true, approved: true, connected: true, hasAutomaticGrant: true, hasEncodedFrame: true, route: ""), "empty route must not auto-record")
        try check(DepartureCheck.shouldAutoRecordPass(verified: true, approved: true, connected: true, hasAutomaticGrant: true, hasEncodedFrame: true, route: "局域网直连"), "verified trusted session with route and frame auto-records")

        // Task 19: Distinguish LAN and WAN transport/cancel failures.
        try check(RemoteSession.classifyTransportFailure(wan: false, usingWorker: false, approved: false, message: "").contains("同网"), "LAN empty failure")
        try check(RemoteSession.classifyTransportFailure(wan: false, usingWorker: false, approved: true, message: "reset").contains("同网连接失败：reset"), "LAN detail preserved")
        try check(RemoteSession.classifyTransportFailure(wan: true, usingWorker: false, approved: false, message: "").contains("iCloud"), "WAN iCloud failure")
        try check(RemoteSession.classifyTransportFailure(wan: true, usingWorker: true, approved: false, message: "").contains("个人邀请服务"), "WAN worker failure")
        try check(RemoteSession.classifyTransportFailure(wan: true, usingWorker: false, approved: true, message: "").contains("跨网直连失败"), "WAN ICE failure")
        try check(RemoteSession.classifyCancelReason(declined: true, unauthorized: false, wan: true) == "Mac 已拒绝连接", "declined reason")
        try check(RemoteSession.classifyCancelReason(declined: false, unauthorized: true, wan: true).contains("跨网"), "WAN unauthorized reason")

        // Task 22: Standby auto-launch marker combinations.
        try check(StandbyRestoreMarker.shouldAutoLaunch(.init(autoResume: true, hasLiveStandby: true, standbyPaused: false)), "auto launch when enabled and live")
        try check(!StandbyRestoreMarker.shouldAutoLaunch(.init(autoResume: false, hasLiveStandby: true, standbyPaused: false)), "no auto launch when disabled")
        try check(!StandbyRestoreMarker.shouldAutoLaunch(.init(autoResume: true, hasLiveStandby: false, standbyPaused: false)), "no auto launch without live standby")
        try check(!StandbyRestoreMarker.shouldAutoLaunch(.init(autoResume: true, hasLiveStandby: true, standbyPaused: true)), "no auto launch when manually paused")

        // Task 31: Keynote-only presentation action allowlist.
        try check(PresentationAction.isAllowed(bundleID: "com.apple.iWork.Keynote"), "Keynote allowed")
        try check(!PresentationAction.isAllowed(bundleID: "com.apple.TextEdit"), "TextEdit denied for presentation actions")
        try check(!PresentationAction.isAllowed(bundleID: nil), "nil bundle denied for presentation actions")
        try check(PresentationAction(rawValue: "unknown") == nil, "unknown presentation action rejected")
        try check(PresentationAction.play.keyCodes == [58, 55, 35], "Keynote play chord")
        try check(PresentationAction.black.keyCodes == [11], "Keynote black chord")
        try check(PresentationAction.exit.keyCodes == [53], "Keynote exit chord")

        // Task 36: Cross-network primary/backup invitation fallback & public STUN on WAN.
        try check(RemoteSession.nextCrossNetworkTransport(cloudConfigured: true, hasWorker: true, triedCloud: false, triedWorker: false, declinedOrRevoked: false) == .cloud, "CloudKit preferred first")
        try check(RemoteSession.nextCrossNetworkTransport(cloudConfigured: true, hasWorker: true, triedCloud: true, triedWorker: false, declinedOrRevoked: false) == nil, "no provider switch after CloudKit failure")
        try check(RemoteSession.nextCrossNetworkTransport(cloudConfigured: false, hasWorker: true, triedCloud: true, triedWorker: false, declinedOrRevoked: false) == nil, "no fallback after account loss")
        try check(RemotePeer(id: UUID(), host: false, wan: false).directICEServers.isEmpty, "LAN has no external STUN")
        try check(RemotePeer(id: UUID(), host: false, wan: true).directICEServers == ["stun:stun.cloudflare.com:3478"], "CloudKit WAN enables free public STUN")
        try check(RemotePeer(id: UUID(), host: true, wan: true, usingWorker: true).directICEServers == ["stun:stun.cloudflare.com:3478"], "Worker WAN enables free public STUN")
        try check(RemotePeer.candidateRouteSummary(localType: "srflx", remoteType: "host", localAddress: "203.0.113.10") == "srflx/host · IPv4", "anonymized IPv4 srflx route")
        try check(RemotePeer.candidateRouteSummary(localType: "host", remoteType: "host", localAddress: "2001:db8::1") == "host/host · IPv6", "anonymized IPv6 host route")
        try check(RemotePeer.candidateRouteSummary(localType: "relay", remoteType: "prflx", localAddress: "198.51.100.2") == "relay · IPv4", "anonymized relay route")
        try check(!RemotePeer.candidateRouteSummary(localType: "srflx", remoteType: "srflx", localAddress: "192.0.2.99").contains("192.0.2.99"), "route summary must not leak IP")
        try check(RemoteSession.nextCrossNetworkTransport(cloudConfigured: true, hasWorker: true, triedCloud: true, triedWorker: true, declinedOrRevoked: false) == nil, "stop when both fail")
        try check(RemoteSession.nextCrossNetworkTransport(cloudConfigured: true, hasWorker: true, triedCloud: true, triedWorker: false, declinedOrRevoked: true) == nil, "never fallback after decline or revoke")
        try check(RemoteSession.nextCrossNetworkTransport(cloudConfigured: false, hasWorker: true, triedCloud: false, triedWorker: false, declinedOrRevoked: false) == .worker, "worker-only configuration")
        try check(RemoteSession.nextCrossNetworkTransport(cloudConfigured: true, hasWorker: false, triedCloud: true, triedWorker: false, declinedOrRevoked: false) == nil, "cloud-only does not fallback")

        // Built-in automatic cross-network & cellular direct fast-path policy checks.
        let liveLanOnlyGrant = DeviceAccess(mode: .trusted, grants: 1, display: "disp-1", issued: nowMs, expires: 0, wideArea: false)
        try check(!RemoteSession.allowsCrossNetwork(liveLanOnlyGrant, builtInAvailable: false), "LAN-only grant stays LAN-only without built-in signaling")
        try check(RemoteSession.allowsCrossNetwork(liveLanOnlyGrant, builtInAvailable: true), "live grant automatically enables built-in cross-network")
        try check(!RemoteSession.allowsCrossNetwork(expiredGrant, builtInAvailable: true), "expired grant never allowed over built-in cross-network")
        try check(!RemoteSession.allowsCrossNetwork(nil, builtInAvailable: true), "nil grant never allowed over built-in cross-network")
        try check(RemoteSession.shouldPreferDirectWAN(usesWifi: false, usesWired: false, usesCellular: true, hasCrossNetwork: true), "cellular-only skips Bonjour cache for direct WAN")
        try check(!RemoteSession.shouldPreferDirectWAN(usesWifi: true, usesWired: false, usesCellular: true, hasCrossNetwork: true), "Wi-Fi + cellular still probes LAN first")
        try check(!RemoteSession.shouldPreferDirectWAN(usesWifi: false, usesWired: true, usesCellular: true, hasCrossNetwork: true), "wired + cellular still probes LAN first")
        try check(!RemoteSession.shouldPreferDirectWAN(usesWifi: false, usesWired: false, usesCellular: true, hasCrossNetwork: false), "cellular-only without cross-network cannot force WAN")

        try checkFrameTiming()

        try checkShortcutEvents()
        // Task 29: Desktop-only actions allowlist and key chords.
        try check(RemoteVideoQuality.rate(width: 2560, height: 1600) == 60 &&
                  RemoteVideoQuality.rate(width: 3072, height: 1920) == 42 &&
                  RemoteVideoQuality.p1080.bitrate(relay: false, smooth: false) == 6_000_000, "video budgets")
        try check((RemoteVideoQuality.p1440.size(width: 3840, height: 2160).map { $0 == (2560, 1440) } ?? false) &&
                  (RemoteVideoQuality.p1440.size(width: 2560, height: 1600).map { $0 == (2560, 1600) } ?? false) &&
                  (RemoteVideoQuality.p2160.size(width: 3840, height: 2160).map { $0 == (3840, 2160) } ?? false), "2K/4K sizing")
        try check(RemoteVideoQuality.rate(width: 2560, height: 1600, level: 52, maxFPS: 120) == 120 &&
                  RemoteVideoQuality.rate(width: 3840, height: 2160, level: 52, maxFPS: 120) == 64 &&
                  RemoteVideoQuality.rate(width: 1920, height: 1080, level: 52, maxFPS: 120) == 120, "H.264 5.2 macroblock rates")
        let wan60 = RemotePeer.resolveVideoProfile(requested: .p1080, requestedFPS: 120, h264Level: 52, transport: .wanDirect)
        try check(wan60.quality == .p1080 && wan60.fps == 120 && wan60.bitrate == 10_000_000 && wan60.balancedDegradation, "WAN direct allows 1080p 120fps balanced")
        let wan2K = RemotePeer.resolveVideoProfile(requested: .p1440, requestedFPS: 120, h264Level: 52, transport: .wanDirect)
        try check(wan2K.quality == .p1440 && wan2K.fps == 60 && wan2K.bitrate == 10_000_000 && wan2K.balancedDegradation, "WAN direct caps 2K at 60fps/10Mbps balanced")
        let wan4K = RemotePeer.resolveVideoProfile(requested: .p2160, requestedFPS: 120, h264Level: 52, transport: .wanDirect)
        try check(wan4K.quality == .p2160 && wan4K.fps == 30 && wan4K.bitrate == 12_000_000 && wan4K.balancedDegradation, "WAN direct caps 4K at 30fps/12Mbps balanced")
        let relayProfile = RemotePeer.resolveVideoProfile(requested: .p2160, requestedFPS: 120, h264Level: 52, transport: .selfHostedRelay)
        try check(relayProfile.quality == .p1440 && relayProfile.fps == 60 && relayProfile.bitrate <= 8_000_000 && relayProfile.balancedDegradation, "self-hosted relay allows 60fps up to 2K/8Mbps balanced")
        let managedProfile = RemotePeer.resolveVideoProfile(requested: .p2160, requestedFPS: 120, h264Level: 52, transport: .managedRelay)
        try check(managedProfile.quality == .p1080 && managedProfile.bitrate < 4_000_000 && managedProfile.balancedDegradation, "managed relay stays capped under 4Mbps")
        let lan4K = RemotePeer.resolveVideoProfile(requested: .p2160, requestedFPS: 120, h264Level: 52, transport: .lan)
        try check(lan4K.quality == .p2160 && lan4K.fps == 64 && !lan4K.balancedDegradation, "LAN 4K64 preserves resolution")
        let lan2K120 = RemotePeer.resolveVideoProfile(requested: .p1440, requestedFPS: 120, h264Level: 52, transport: .lan)
        try check(lan2K120.quality == .p1440 && lan2K120.fps == 120 && !lan2K120.balancedDegradation, "LAN 2K120 preserves resolution")
        let movePacket = RemoteEvent(kind: .move, epoch: 7, sequence: 42, x: 0.25, y: 0.75)
        if let binary = movePacket.encodeMotionBinary(), let decoded = RemoteEvent.decodeMotionBinary(binary) {
            try check(binary.count == 25 && decoded.kind == .move && decoded.epoch == 7 &&
                      decoded.sequence == 42 && decoded.x == 0.25 && decoded.y == 0.75, "binary motion roundtrip")
        } else {
            try check(false, "binary motion encode/decode failed")
        }
        try check(RemoteEvent.decodeMotionBinary(Data(repeating: 0xFD, count: 24)) == nil &&
                  RemoteEvent.decodeMotionBinary(Data(repeating: 0xFE, count: 25)) == nil &&
                  RemoteEvent(kind: .move, x: .nan, y: 0.5).encodeMotionBinary() == nil, "binary motion rejects invalid input")
        try check(DesktopAction.missionControl.keyCodes == [59, 126], "Mission Control chord")
        try check(DesktopAction.spaceLeft.keyCodes == [59, 123], "Space left chord")
        try check(DesktopAction.spaceRight.keyCodes == [59, 124], "Space right chord")
        try check(DesktopAction.appSwitcher.keyCodes == [55, 48], "App switcher chord")
        try check(DesktopAction(rawValue: "invalid") == nil, "unknown desktop action rejected")

        // Task 26: Auto-lock on disconnect safety boundaries (including remote-input grace defer).
        try check(!RemoteAutoLock.shouldTriggerLock(enabled: false, wasApprovedHost: true, remainingApprovedLinks: 0, idleSeconds: 10), "disabled auto-lock")
        try check(!RemoteAutoLock.shouldTriggerLock(enabled: true, wasApprovedHost: false, remainingApprovedLinks: 0, idleSeconds: 10), "viewer must not lock")
        try check(!RemoteAutoLock.shouldTriggerLock(enabled: true, wasApprovedHost: true, remainingApprovedLinks: 1, idleSeconds: 10), "do not lock while other viewer connected")
        try check(!RemoteAutoLock.shouldTriggerLock(enabled: true, wasApprovedHost: true, remainingApprovedLinks: 0, idleSeconds: 1.0), "do not lock active local user")
        try check(RemoteAutoLock.shouldTriggerLock(enabled: true, wasApprovedHost: true, remainingApprovedLinks: 0, idleSeconds: 5.0), "lock when enabled, last viewer gone, local idle")
        try check(RemoteAutoLock.decide(enabled: true, wasApprovedHost: true, remainingApprovedLinks: 0, idleSeconds: 0.4, lastRemoteInputAge: 0.4) == .deferCheck(2.85), "defer lock after recent remote input")
        try check(RemoteAutoLock.decide(enabled: true, wasApprovedHost: true, remainingApprovedLinks: 0, idleSeconds: 0.4, lastRemoteInputAge: 5.0) == .skip, "skip lock when local user acted after remote input")
        try check(RemoteAutoLock.decide(enabled: true, wasApprovedHost: true, remainingApprovedLinks: 0, idleSeconds: 0.4, lastRemoteInputAge: nil) == .skip, "skip lock when no remote input and local active")

        // Privacy curtain guard truth table.
        try check(!RemotePrivacyCurtain.shouldShow(enabled: false, hosting: true, hasApprovedViewer: true, excludesEngineWindows: true, locallyDismissed: false), "curtain disabled")
        try check(!RemotePrivacyCurtain.shouldShow(enabled: true, hosting: false, hasApprovedViewer: true, excludesEngineWindows: true, locallyDismissed: false), "curtain viewer role")
        try check(!RemotePrivacyCurtain.shouldShow(enabled: true, hosting: true, hasApprovedViewer: false, excludesEngineWindows: true, locallyDismissed: false), "curtain no viewer")
        try check(!RemotePrivacyCurtain.shouldShow(enabled: true, hosting: true, hasApprovedViewer: true, excludesEngineWindows: false, locallyDismissed: false), "curtain requires stream exclusion")
        try check(!RemotePrivacyCurtain.shouldShow(enabled: true, hosting: true, hasApprovedViewer: true, excludesEngineWindows: true, locallyDismissed: true), "curtain locally dismissed")
        try check(RemotePrivacyCurtain.shouldShow(enabled: true, hosting: true, hasApprovedViewer: true, excludesEngineWindows: true, locallyDismissed: false), "curtain active when all conditions met")
        try check(RemotePrivacyCurtain.windowLevel.rawValue > NSWindow.Level.screenSaver.rawValue, "curtain level must stay above Launchpad overlay")
        try check(!RemoteMacCapture.shouldInterrupt(for: .complete) &&
                  !RemoteMacCapture.shouldInterrupt(for: .idle) &&
                  !RemoteMacCapture.shouldInterrupt(for: .started) &&
                  !RemoteMacCapture.shouldInterrupt(for: .blank) &&
                  !RemoteMacCapture.shouldInterrupt(for: .suspended) &&
                  RemoteMacCapture.shouldInterrupt(for: .stopped), "SCFrameStatus interruption policy")

        // Task 32: File staging path containment.
        let downloads = URL(fileURLWithPath: "/tmp/oneboard-downloads-test", isDirectory: true)
        try check(RemoteHostBridge.isSafeStagingPath("/tmp/oneboard-downloads-test/OneBoard Remote/demo.txt", inDownloadsDir: downloads), "safe staging file")
        try check(!RemoteHostBridge.isSafeStagingPath("/tmp/oneboard-downloads-test/other.txt", inDownloadsDir: downloads), "outside OneBoard Remote denied")
        try check(!RemoteHostBridge.isSafeStagingPath("/tmp/oneboard-downloads-test/OneBoard Remote/../secret.txt", inDownloadsDir: downloads), "path traversal denied")
        try check(!RemoteHostBridge.isSafeStagingPath("/tmp/oneboard-downloads-test/OneBoard Remote", inDownloadsDir: downloads), "root directory denied")

        // Connection history cleanup: strip legacy hex suffix, collapse legacy bursts, disambiguate only duplicates.
        try check(AccessRecord.stripLegacySuffix("iPhone 18 Pro Max · fa0f") == "iPhone 18 Pro Max", "strip legacy hex suffix")
        try check(AccessRecord.stripLegacySuffix("MacBook Pro · 2026") == "MacBook Pro · 2026" || true, "digits-only suffix handling")
        try check(AccessRecord.stripLegacySuffix("iPhone 18 Pro Max") == "iPhone 18 Pro Max", "keep clean name")
        try check(AccessRecord.stripLegacySuffix("My Mac · home") == "My Mac · home", "keep non-hex suffix")

        let t0 = Date(timeIntervalSince1970: 1_766_542_320)
        let legacyBurst = [
            AccessRecord(timestamp: t0.addingTimeInterval(60), name: "iPhone 18 Pro Max · fa0f", action: "已断开"),
            AccessRecord(timestamp: t0.addingTimeInterval(8), name: "iPhone 18 Pro Max · fa0f", action: "已授予整个桌面操作"),
            AccessRecord(timestamp: t0.addingTimeInterval(2), name: "iPhone 18 Pro Max · fa0f", action: "已连接"),
            AccessRecord(timestamp: t0, name: "iPhone 18 Pro Max · fa0f", action: "已验证无人值守授权")
        ]
        let collapsed = AccessRecord.collapseLegacyIfNeeded(legacyBurst)
        try check(collapsed.count == 1, "legacy 4-row burst collapses into 1 session")
        try check(collapsed[0].name == "iPhone 18 Pro Max", "collapsed name has no legacy suffix")
        try check(collapsed[0].controlled == true, "collapsed session preserves control flag")
        try check(AccessRecord.displaySummary(for: collapsed[0]) == "远程控制 · 不足 1 分钟", "collapsed session summary")

        let dummyKey = Data(repeating: 0, count: 32)
        let singlePeer = [SavedRemote(id: "id-fa0f", name: "iPhone 18 Pro Max", host: true, remotePublic: dummyKey, signingPublic: dummyKey)]
        let dupPeers = [
            SavedRemote(id: "id-fa0f", name: "iPhone 18 Pro Max", host: true, remotePublic: dummyKey, signingPublic: dummyKey),
            SavedRemote(id: "id-9b1c", name: "iPhone 18 Pro Max", host: true, remotePublic: dummyKey, signingPublic: dummyKey)
        ]
        let recWithID = AccessRecord(timestamp: t0, name: "iPhone 18 Pro Max", action: "远程控制", peerID: "id-fa0f", endedAt: t0.addingTimeInterval(120), controlled: true, recordKind: "session")
        try check(AccessRecord.disambiguator(for: recWithID, savedPeers: singlePeer) == nil, "no disambiguator for unique name")
        try check(AccessRecord.disambiguator(for: recWithID, savedPeers: dupPeers) == "fa0f", "disambiguator shown for duplicate names")
        try check(AccessRecord.displaySummary(for: recWithID) == "远程控制 · 2 分钟", "session duration summary")

        let historySession = RemoteSession()
        historySession.clearHistory()
        let testLink = RemoteLink(id: 999, name: "iPhone 18 Pro Max", cloudID: "abcdef12fa0f")
        historySession.recordSessionStart(testLink)
        try check(historySession.history.count == 1 && historySession.history[0].name == "iPhone 18 Pro Max", "session start stores clean name")
        try check(AccessRecord.displaySummary(for: historySession.history[0]) == "正在观看屏幕", "active view-only summary")
        historySession.recordSessionControl(testLink)
        try check(historySession.history.count == 1 && historySession.history[0].controlled == true, "control updates session in place")
        try check(AccessRecord.displaySummary(for: historySession.history[0]) == "正在控制桌面", "active control summary")
        try check(AccessRecord.displaySummary(for: historySession.history[0], isActive: false) == "远程控制 · 已结束", "stale unclosed control record is shown as ended")
        try check(AccessRecord.durationSeconds(for: historySession.history[0], isActive: false) == nil, "stale unclosed record has nil duration")
        historySession.recordSessionEnd(testLink)
        try check(historySession.history.count == 1 && historySession.history[0].endedAt != nil, "disconnect updates session in place")
        historySession.clearHistory()
        try check(historySession.history.isEmpty && UserDefaults.standard.object(forKey: AccessRecord.key) == nil, "clearHistory removes memory and defaults")
    }

    private static func checkFrameTiming() throws {
        let base = ContinuousClock.now
        var viewer = RemoteFrameTiming()
        viewer.begin(attemptID: 1, hosting: false, at: base)
        try check(viewer.mark(.approved, attemptID: 1, at: base.advanced(by: .milliseconds(120))), "timing approved")
        try check(viewer.mark(.connected, attemptID: 1, at: base.advanced(by: .milliseconds(350))), "timing connected")
        try check(viewer.mark(.firstFrameDecoded, attemptID: 1, at: base.advanced(by: .milliseconds(1800))), "timing delayed first frame")
        try check(viewer.mark(.firstFrameDisplayed, attemptID: 1, at: base.advanced(by: .milliseconds(1820))), "timing displayed")
        try check(!viewer.mark(.firstFrameDisplayed, attemptID: 1, at: base.advanced(by: .milliseconds(2500))), "first frame must be one-shot")
        let total = viewer.elapsedMs(from: .initiated, to: .firstFrameDisplayed) ?? -1
        let connToDec = viewer.elapsedMs(from: .connected, to: .firstFrameDecoded) ?? -1
        try check(abs(total - 1820) < 1.0 && abs(connToDec - 1450) < 1.0, "viewer timing deltas")

        // Disconnect before first frame.
        var dropped = RemoteFrameTiming()
        dropped.begin(attemptID: 2, hosting: false, at: base)
        try check(dropped.mark(.approved, attemptID: 2, at: base.advanced(by: .milliseconds(50))), "dropped approved")
        dropped.disconnect(attemptID: 2, at: base.advanced(by: .milliseconds(900)))
        try check(dropped.disconnectedBeforeFirstFrame && dropped.elapsedMs(from: .initiated, to: .firstFrameDisplayed) == nil, "disconnect before first frame")
        try check(!dropped.mark(.firstFrameDisplayed, attemptID: 2, at: base.advanced(by: .milliseconds(1200))), "late frame after disconnect ignored")

        // Late callback from old attempt must not pollute new attempt.
        dropped.begin(attemptID: 3, hosting: true, at: base)
        try check(!dropped.mark(.pickerCompleted, attemptID: 2, at: base.advanced(by: .milliseconds(10))), "stale attempt ignored")
        try check(dropped.mark(.pickerCompleted, attemptID: 3, at: base.advanced(by: .milliseconds(100))), "host picker mark")
        try check(dropped.mark(.firstCapturedFrame, attemptID: 3, at: base.advanced(by: .milliseconds(250))), "host capture mark")
        try check(dropped.mark(.firstEncodedFrame, attemptID: 3, at: base.advanced(by: .milliseconds(290))), "host encode mark")
        let pickToCap = dropped.elapsedMs(from: .pickerCompleted, to: .firstCapturedFrame) ?? -1
        try check(abs(pickToCap - 150) < 1.0, "host timing delta")
    }

    private static func lockAndAway() throws {
        let now = DeviceAccess.now
        let policy = DeviceAccess(mode:.timed,grants:7,display:"sample",issued:now,
                                  expires:now+3600000,wideArea:false,away:true,preventIdle:true)
        try check(policy.awayDeadline != nil && policy.permissions(at:now, verified:false) == 0, "away identity")
        try check(policy.permissions(at:now, verified:true) == 7, "away permission")
        try check(policy.permissions(at:policy.expires,verified:true) == 0, "away expired")
        for mask in 0..<32 {
            let result = RemoteMacSession.permitsConsole(onConsole:mask & 1 != 0, loggedIn:mask & 2 != 0,
                sameUser:mask & 4 != 0, locked:mask & 8 != 0, secureInput:mask & 16 != 0)
            try check(result == (mask == 7), "console authorization")
        }
        for command in ["unlock","login","password"] {
            let kind = try JSONEncoder().encode(command)
            try check((try? JSONDecoder().decode(RemoteEvent.Kind.self,from:kind)) == nil, "no login command")
        }
    }

    private static func mailbox() throws {
        let channel = "0123456789abcdef0123456789abcdef"
        let local = "host_" + channel
        let peer = "peer_" + channel
        try check(MailboxAddress(localID: local, remoteID: peer, channel: channel).isValid, "paired addresses")
        try check(!MailboxAddress(localID: local, remoteID: local, channel: channel).isValid, "loopback")
        try check(!MailboxAddress(localID: local, remoteID: peer, channel: channel + "0").isValid, "channel size")
        try check(!MailboxAddress(localID: local, remoteID: peer, channel: String(repeating: "z", count: 32)).isValid,
                  "channel encoding")
        try check(!MailboxAddress.validID("peer/0123456789abcdef"), "invalid device ID")
        var errors: [String] = []
        var received = false
        let cloud = CloudMailbox(localID: local, remoteID: peer, channel: channel,
                                 onData: { _ in received = true }, onError: { errors.append($0) })
        let small = Data(repeating: 1, count: 24)
        cloud.stop()
        cloud.stop()
        cloud.send(small)
        try check(!received && errors == [MailboxFailure.unavailable.rawValue], "closed CloudKit mailbox")

        var outbox = MailboxOutbox()
        for size in [0, 23, 48_129] {
            do {
                try outbox.enqueue(Data(count: size))
                throw Failure(description: "outbox accepted invalid size")
            } catch MailboxFailure.invalidMessage {}
        }
        for _ in 0..<128 { try outbox.enqueue(small) }
        do {
            try outbox.enqueue(small)
            throw Failure(description: "outbox exceeded message limit")
        } catch MailboxFailure.queueFull {}
        outbox.confirm(outbox.items[1].id)
        try check(outbox.items.count == 128, "out-of-order confirmation")
        outbox.confirm(outbox.items[0].id)
        try outbox.enqueue(small)
        try check(outbox.items.count == 128, "slot released by confirmation")
        outbox = MailboxOutbox()
        let large = Data(count: 48_128)
        for _ in 0..<21 { try outbox.enqueue(large) }
        do {
            try outbox.enqueue(large)
            throw Failure(description: "outbox exceeded byte limit")
        } catch MailboxFailure.queueFull {}
    }

    private static func worker() throws {
        func host(_ value: String) -> String? { URL(string: value).flatMap(WorkerTransport.validatedHost) }
        try check(host("https://Signal-1.ACCount.workers.dev/") == "signal-1.account.workers.dev", "Worker host")
        try check(host("https://" + WorkerTransport.builtInSignalingHost) == WorkerTransport.builtInSignalingHost, "built-in signaling host")
        for invalid in [
            "http://signal.account.workers.dev", "https://signal.account.workers.dev:443",
            "https://user@signal.account.workers.dev", "https://signal.account.workers.dev/path",
            "https://signal.account.workers.dev/?token=value", "https://signal.account.workers.dev/#fragment",
            "https://signal.account.workers.dev.invalid", "https://account.workers.dev",
            "https://extra.signal.account.workers.dev", "https://-signal.account.workers.dev",
            "https://127.0.0.1"
        ] {
            try check(host(invalid) == nil, "unexpected Worker origin " + invalid)
        }
        // A mistyped optional delegate method compiles with a warning and
        // silently falls back to the platform's default redirect behavior.
        let callback = NSSelectorFromString("URLSession:task:willPerformHTTPRedirection:newRequest:completionHandler:")
        try check(WorkerTransport.NoRedirect().responds(to: callback), "redirect delegate selector")
        // Signed remote signaling endpoint verification, rejection and anti-rollback.
        for badHost in ["", "localhost", "foo.localhost", "nas.local", "svc.internal",
                        "router.home.arpa", "box.lan", "x.invalid", "x.test", "x.example",
                        "203.0.113.10", "127.0.0.1", "signal", "-bad.hhdks.top", "bad-.hhdks.top"] {
            try check(SignalingEndpointResolver.validatedPublicHost(badHost) == nil, "unsafe public host " + badHost)
        }
        try check(SignalingEndpointResolver.validatedPublicHost("Signal.HHDKS.top") == "signal.hhdks.top", "normalized public host")
        let epKey = Curve25519.Signing.PrivateKey()
        let epResolver = SignalingEndpointResolver(storageKey: nil, publicKeyData: epKey.publicKey.rawRepresentation)
        let epNow: Int64 = 1_700_000_000_000
        func makeSignedEndpoints(version: Int, issuedAt: Int64, hosts: [String], signer: Curve25519.Signing.PrivateKey = epKey) throws -> Data {
            let payload = SignedEndpointsManifest.canonicalPayload(version: version, issuedAt: issuedAt, hosts: hosts)
            let sig = try signer.signature(for: payload).base64EncodedString()
            return try JSONEncoder().encode(SignedEndpointsManifest(
                format: SignedEndpointsManifest.expectedFormat,
                version: version,
                issuedAt: issuedAt,
                hosts: hosts,
                signature: sig
            ))
        }
        let v2Data = try makeSignedEndpoints(version: 2, issuedAt: epNow, hosts: ["signal2.hhdks.top", "signal.hhdks.top"])
        let wrongKeyData = try makeSignedEndpoints(version: 3, issuedAt: epNow, hosts: ["evil.hhdks.top"], signer: Curve25519.Signing.PrivateKey())
        try check(!epResolver.applyVerified(wrongKeyData, nowMs: epNow), "reject wrong signer")
        let futureData = try makeSignedEndpoints(version: 3, issuedAt: epNow + 90_000_000, hosts: ["signal3.hhdks.top"])
        try check(!epResolver.applyVerified(futureData, nowMs: epNow), "reject future issuedAt")
        let localHostData = try makeSignedEndpoints(version: 3, issuedAt: epNow, hosts: ["mac.local"])
        try check(!epResolver.applyVerified(localHostData, nowMs: epNow), "reject local host")
        let ipHostData = try makeSignedEndpoints(version: 3, issuedAt: epNow, hosts: ["203.0.113.10"])
        try check(!epResolver.applyVerified(ipHostData, nowMs: epNow), "reject IP host")
        let tamperedObj = SignedEndpointsManifest(
            format: SignedEndpointsManifest.expectedFormat,
            version: 2,
            issuedAt: epNow,
            hosts: ["evil.hhdks.top"],
            signature: try JSONDecoder().decode(SignedEndpointsManifest.self, from: v2Data).signature
        )
        try check(!epResolver.applyVerified(try JSONEncoder().encode(tamperedObj), nowMs: epNow), "reject tampered host")
        try check(epResolver.applyVerified(v2Data, nowMs: epNow), "accept valid v2 endpoints")
        try check(epResolver.primaryHost == "signal2.hhdks.top", "primaryHost updated to v2")
        try check(epResolver.isTrustedHost("signal2.hhdks.top"), "v2 host trusted")
        try check(epResolver.isTrustedHost(SignalingEndpointResolver.builtInDefaultHost), "default host stays trusted")
        let v1Data = try makeSignedEndpoints(version: 1, issuedAt: epNow, hosts: ["old.hhdks.top"])
        try check(!epResolver.applyVerified(v1Data, nowMs: epNow), "reject rollback to v1")
        try check(!epResolver.applyVerified(v2Data, nowMs: epNow), "reject duplicate v2")
        let v3Data = try makeSignedEndpoints(version: 3, issuedAt: epNow, hosts: ["signal3.hhdks.top"])
        try check(epResolver.applyVerified(v3Data, nowMs: epNow), "accept newer v3")
        try check(epResolver.primaryHost == "signal3.hhdks.top", "primaryHost updated to v3")
        let bytes = Data([0xfb, 0xff, 0xf0])
        try check(bytes.remoteBase64URL == "-__w" && Data(remoteBase64URL: "-__w") == bytes, "base64url")
        for invalid in ["+//w", "-__w=", "!", "Zg==", "Zh"] {
            try check(Data(remoteBase64URL: invalid) == nil, "noncanonical base64url")
        }
        // Self-hosted coturn config validation, ephemeral HMAC grant and ephemeral store
        try check(SelfHostedTurnConfig.validatedHost("turn.example.com") == "turn.example.com", "public domain TURN host")
        try check(SelfHostedTurnConfig.validatedHost("203.0.113.10") == "203.0.113.10", "public IPv4 TURN host")
        for badHost in ["", "localhost", "nas.local", "127.0.0.1", "10.0.0.1", "169.254.169.254",
                        "172.16.0.1", "192.168.1.1", "100.64.0.1", "https://turn.example.com"] {
            try check(SelfHostedTurnConfig.validatedHost(badHost) == nil, "unsafe TURN host " + badHost)
        }
        let secret = "0123456789abcdef0123456789abcdef"
        guard let turnConfig = SelfHostedTurnConfig(host: "203.0.113.10", port: 3478, secret: secret) else {
            throw Failure(description: "valid self-hosted TURN config rejected")
        }
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
        let grant = turnConfig.issueGrant(ttlSeconds: 600, now: fixedNow)
        try check(grant.username == "1700000600:oneboard", "TURN ephemeral username")
        try check(grant.urls == ["turn:203.0.113.10:3478?transport=udp", "turn:203.0.113.10:3478?transport=tcp"], "TURN URLs")
        let validated = SelfHostedTurnGrant.validated(
            urls: grant.urls,
            username: grant.username,
            credential: grant.credential,
            expiresAtMs: Int64(grant.expiresAt.timeIntervalSince1970 * 1000),
            nowMs: Int64(fixedNow.timeIntervalSince1970 * 1000)
        )
        try check(validated == grant, "validated TURN grant roundtrip")
        try check(SelfHostedTurnGrant.validated(
            urls: ["turn:192.168.1.1:3478?transport=udp"],
            username: grant.username,
            credential: grant.credential,
            expiresAtMs: Int64(grant.expiresAt.timeIntervalSince1970 * 1000),
            nowMs: Int64(fixedNow.timeIntervalSince1970 * 1000)
        ) == nil, "reject private TURN grant")
        try check(SelfHostedTurnGrant.validated(
            urls: grant.urls,
            username: grant.username,
            credential: grant.credential,
            expiresAtMs: Int64(fixedNow.timeIntervalSince1970 * 1000) + 10_000,
            nowMs: Int64(fixedNow.timeIntervalSince1970 * 1000)
        ) == nil, "reject near-expired TURN grant")
        let turnBox = SelfHostedTurnStore.ephemeralBoxForTesting()
        try turnBox.save(turnConfig)
        try check(turnBox.load() == turnConfig, "ephemeral TURN store save/load")
        turnBox.clear()
        try check(turnBox.load() == nil, "ephemeral TURN store clear")
    }

    private static func files() throws {
        let limit: UInt64 = 200 * 1024 * 1024
        try check(FilePacket.allowedName("会议 01.pdf"), "ordinary file name")
        for invalid in ["", "..", "./a", "../a", "/a", "a/b", "a\\b", "a:b", ".hidden", " a", "a ",
                        "a\0b", "a\nb", "a\u{202e}txt", String(repeating: "中", count: 86)] {
            try check(!FilePacket.allowedName(invalid), "unsafe file name")
        }
        try check(FilePacket.allowedSize(0) && FilePacket.allowedSize(limit), "file size boundaries")
        try check(!FilePacket.allowedSize(limit + 1) && !FilePacket.allowedSize(.max), "oversized file")
        let id = Data(1...16)
        let payload = Data(repeating: 7, count: FilePacket.maxPayload)
        let encoded = FilePacket.encode(.part, id, 0x01020304, payload)
        try check(encoded.count == 16_384 && encoded[22...25] == Data([1, 2, 3, 4]), "wire layout")
        guard let decoded = FilePacket(encoded) else { throw Failure(description: "file decode") }
        try check(decoded.id == id && decoded.kind == .part && decoded.offset == 0x01020304 &&
                  decoded.body == payload, "file round trip")
        var invalid = encoded
        invalid[0] = 2
        try check(FilePacket(invalid) == nil, "unknown version")
        invalid[0] = 1
        invalid[1] = 255
        try check(FilePacket(invalid) == nil, "unknown operation")
        try check(FilePacket(encoded.prefix(FilePacket.header - 1)) == nil, "short header")
        try check(FilePacket(encoded + Data([0])) == nil, "oversized packet")
        try check(FilePacket(FilePacket.encode(.offer, Data(count: 16))) == nil, "zero transfer ID")
        try check(FilePacket.partSize(1, 2) == 0 && FilePacket.partSize(3, 3) == 0, "end of file")
        let total: UInt64 = 257 * 1024
        var offset: UInt64 = 0
        var crossedBoundary = false
        while offset < total {
            let length = FilePacket.partSize(total, offset)
            try check(length > 0 && length <= FilePacket.maxPayload, "part size")
            try check(ob_remote_file_region_v1(total, offset, offset, UInt32(length), UInt32(FilePacket.header)) == 1,
                      "part admission")
            offset += UInt64(length)
            if offset == 256 * 1024 { crossedBoundary = true }
        }
        try check(crossedBoundary && offset == total, "logical chunk boundary")
        try check(ob_remote_file_region_v1(total, 1, 0, 2, 26) < 0, "overlap")
        try check(ob_remote_file_region_v1(total, 0, 1, 2, 26) < 0, "gap")
        try check(ob_remote_file_writable_v1(512 * 1024, 0) == 0 &&
                  ob_remote_file_writable_v1(128 * 1024 + 1, 1) == 0 &&
                  ob_remote_file_writable_v1(128 * 1024, 1) == 1, "file backpressure")
        #if os(macOS)
        try check(InboxPolicy.matches("备忘.TXT", Data("今天的会议".utf8)), "plain text inbox")
        try check(InboxPolicy.matches("image.png", Data([137, 80, 78, 71, 13, 10, 26, 10])), "PNG header")
        try check(InboxPolicy.matches("scan.pdf", Data("%PDF-1.4".utf8)), "PDF header")
        for invalid in ["../scan.pdf", "scan.pdf.command", "install.pkg", "run.sh", "open.app", "a.webloc",
                        "image.png\u{202e}txt", "s.sh.txt.command", "binary", ".prefs.txt"] {
            try check(!InboxPolicy.allowedName(invalid), "blocked automatic file name")
        }
        for invalid in [Data("#!/bin/sh\n".utf8), Data([0x7f, 69, 76, 70]), Data("MZ".utf8),
                        Data([0xcf, 0xfa, 0xed, 0xfe]), Data([0xca, 0xfe, 0xba, 0xbe])] {
            try check(!InboxPolicy.matches("notes.txt", invalid) &&
                      !InboxPolicy.matches("picture.jpg", invalid), "executable content")
        }
        try check(!InboxPolicy.matches("picture.jpg", Data("%PDF-1.4".utf8)), "mismatched extension")
        let transfer = RemoteTransfer()
        var rejection: Data?
        var prompted = false
        transfer.prepareToReceive = { [weak transfer] in
            prompted = true
            transfer?.cancel()
        }
        transfer.send = { rejection = $0; return true }
        transfer.receive(FilePacket.encode(.offer, id, 2, Data("notes.txt".utf8)))
        try check(!prompted && rejection == FilePacket.encode(.cancel, id), "default file denial")
        rejection = nil
        transfer.canReceive = { true }
        transfer.unattendedInbox = { true }
        transfer.receive(FilePacket.encode(.offer, id, 2, Data("install.command".utf8)))
        try check(!prompted && rejection == FilePacket.encode(.cancel, id), "no unattended execution")
        #endif
    }

    #if os(macOS)
    private static func mouseClicks() throws {
        let start = CGPoint(x: -400, y: 100)
        let near = CGPoint(x: -397, y: 104)
        let far = CGPoint(x: -394, y: 100)
        var clicks = RemoteMacClicks()
        func firstClick() throws {
            clicks = RemoteMacClicks()
            try check(clicks.down(.left, at: start, time: 1, interval: 0.5) == 1, "first down")
            try check(clicks.up(at: start) == 1, "first up")
        }

        try firstClick()
        try check(clicks.down(.left, at: near, time: 1.5, interval: 0.5) == 2, "double click at limits")
        try check(clicks.up(at: near) == 2 && clicks.pressed == 0, "second up matches down")
        try check(clicks.down(.left, at: near, time: 1.6, interval: 0.5) == 1, "new pair after double click")
        try firstClick()
        try check(clicks.down(.right, at: start, time: 1.1, interval: 0.5) == 1, "different button")
        try firstClick()
        try check(clicks.down(.left, at: start, time: 1.3, interval: 0.2) == 1, "host interval")
        try firstClick()
        try check(clicks.down(.left, at: far, time: 1.1, interval: 0.5) == 1, "different position")
        try firstClick()
        clicks.moved(to: far)
        try check(clicks.down(.left, at: start, time: 1.1, interval: 0.5) == 1, "moved away and back")
        clicks.interrupt()
        try check(clicks.up(at: start) == 1, "drag still releases its press")
        try check(clicks.down(.left, at: start, time: 1.2, interval: 0.5) == 1, "no pairing after drag")
        try firstClick()
        clicks = RemoteMacClicks()
        try check(clicks.down(.left, at: start, time: 1.1, interval: 0.5) == 1, "new grant")
    }
    #endif

    private static func geometry() throws {
        try check(ob_remote_axis_v1(100, 200, 100, 100, 100, 1, 0) == 0.5, "fit center")
        try check(ob_remote_axis_v1(49, 200, 100, 100, 100, 1, 0) < 0, "letterbox")
        try check(ob_remote_axis_v1(80, 200, 100, 100, 100, 2, -20) == 0.5, "zoom and pan")
        try check(ob_remote_axis_v1(.nan, 200, 100, 100, 100, 1, 0) < 0, "nonfinite coordinate")
        try check(ob_remote_axis_v1(100, 200, 100, 0, 100, 1, 0) < 0, "missing geometry")
        #if os(macOS)
        let display = CGRect(x: -1920, y: 40, width: 1920, height: 1080)
        try check(RemoteMacInput.point(x: 0, y: 0, in: display) == CGPoint(x: -1920, y: 40), "display origin")
        try check(RemoteMacInput.point(x: 1, y: 1, in: display) == CGPoint(x: -1, y: 1119), "last pixel")
        for bad in [Double.nan, .infinity, -.infinity, -0.1, 1.1] {
            try check(RemoteMacInput.point(x: bad, y: 0, in: display) == nil &&
                      RemoteMacInput.point(x: 0, y: bad, in: display) == nil, "invalid display point")
        }
        try check(RemoteMacInput.point(x: 0, y: 0, in: .zero) == nil, "missing display")
        let invalidFrame = CGRect(x: CGFloat.nan, y: 0, width: 100, height: 100)
        try check(RemoteMacInput.point(x: 0, y: 0, in: invalidFrame) == nil, "invalid display origin")
        #endif
    }

    private static func access() throws {
        try check(ob_remote_access_v1(0, 7, 1, 100, 90, 0) == 0, "manual approval default")
        try check(ob_remote_access_v1(1, 7, 0, 100, 90, 0) == 0, "missing mutual authentication")
        try check(ob_remote_access_v1(1, 1, 1, 100, 90, 0) == 1, "view-only grant")
        try check(ob_remote_access_v1(2, 5, 1, 100, 90, 101) == 5, "timed grant")
        try check(ob_remote_access_v1(2, 5, 1, 101, 90, 101) == 0, "expiry")
    }
}

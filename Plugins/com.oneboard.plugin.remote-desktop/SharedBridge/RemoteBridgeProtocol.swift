import Foundation

/// Shared NDJSON IPC protocol between the host plugin (`RemoteDesktop.bundle`)
/// and the isolated helper engine (`OneBoardRemote.app`).
///
/// The helper exclusively owns WebRTC, screen capture, input injection, and
/// Keychain pairing storage (`RemoteVault`). The plugin renders the settings UI
/// inside OneBoard Settings and forwards user intents over a private `0600`
/// Unix Domain Socket authenticated by peer PID and a random 64-hex token.
enum RemoteBridgeLimits {
    static let maxFrameBytes = 256 * 1024
    static let socketEnvKey = "ONEBOARD_REMOTE_IPC_SOCKET"
    static let tokenEnvKey = "ONEBOARD_REMOTE_BRIDGE_TOKEN"
    static let embeddedUIArg = "--embedded-ui"
    static let openSettingsNotification = Notification.Name("com.oneboard.remote.hostAction.openSettings")
}

enum RemoteBridgeEnvelope: Codable {
    case hello(token: String, pid: Int32)
    case snapshot(RemoteEngineSnapshot)
    case command(RemoteBridgeCommand)
    case uiEvent(RemoteBridgeUIEvent)
    case hostUIState(visible: Bool)
}

enum RemoteBridgeUIEvent: Codable, Equatable {
    case pendingApprovalArrived
    case openSettings
    case deferredConnectConfirm(peerID: String, peerName: String)
    case notice(String)
}

enum RemoteBridgeCommand: Codable {
    // Lifecycle & access
    case refresh
    case enableAccess
    case disableAccess
    case stopSharing

    // Add device & connect
    case startInvite
    case endInvite
    case browseNearby
    case pauseStandbyAndBrowse
    case quickConnect(code: String, targetID: String?)
    case connectMac(peerID: String, confirmPauseStandby: Bool)
    case cancelConnect

    // Approval & active links
    case approveLink(linkID: UInt64, trust: Bool)
    case declineLink(linkID: UInt64)
    case grantControl(linkID: UInt64)
    case denyControl(linkID: UInt64)
    case cancelGrant
    case revokeControl
    case disconnectLink(linkID: UInt64)
    case acceptLegacyBinding(linkID: UInt64)
    case rejectLegacyBinding(linkID: UInt64)

    // Peer permissions
    case prepareAccessSheet
    case savePeerAccess(peerID: String, displayID: String, autoReceiveFiles: Bool, wideArea: Bool, hours: Int)
    case revokeTrust(peerID: String)
    case configureWake(peerID: String, enabled: Bool)
    case forgetPeer(peerID: String)
    case listenCloud10Min(peerID: String)

    // Away & departure check
    case prepareAwayTab
    case startAway(peerID: String, hours: Int, preventIdle: Bool, preventDisplaySleep: Bool)
    case stopAway
    case stopPowerLease
    case selectDeparturePeer(peerID: String)
    case refreshDeparture
    case recordTrial(peerID: String, external: Bool, passed: Bool)
    case requestRecordingPermission
    case requestAccessibilityPermission

    // Preferences & cross-network
    case setAutoResume(Bool)
    case setPrivacyCurtain(Bool)
    case setLockOnDisconnect(Bool)
    case bindManualWorker(url: String)
    case unbindPersonalWorker
    case registerPeerOnWorker(peerID: String)
    case resendWorkerOffer(peerID: String)

    // History
    case clearHistory
}

struct RemoteDisplayDTO: Codable, Identifiable, Equatable {
    let id: String
    let name: String
}

struct RemoteNearbyTargetDTO: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let suffix: String
}

struct RemotePeerDTO: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let displayName: String
    let disambiguator: String?
    let host: Bool
    let statusText: String
    let hasAccess: Bool
    let accessLive: Bool
    let accessTimed: Bool
    let accessExpiresAt: Date?
    let accessDisplayID: String?
    let autoReceiveFiles: Bool
    let wideArea: Bool
    let canControlDesktop: Bool
    let hasWorker: Bool
    let workerHost: String?
    let wakeOnDemand: Bool?
    let canListenCloud10Min: Bool
    let isConnected: Bool
}

struct RemoteActiveLinkDTO: Codable, Identifiable, Equatable {
    let id: UInt64
    let name: String
    let displayName: String
    let connected: Bool
    let controls: Bool
    let stateText: String
    let requestingControl: Bool
    let controlRequestIsUpgrade: Bool
    let hasOtherController: Bool
    let isGranting: Bool
    let canGrantControl: Bool
    let hasLegacyBinding: Bool
    let pairingWaitingSave: Bool
    let receiptTitle: String?
    let receiptDetails: [String]
}

struct RemotePendingApprovalDTO: Codable, Identifiable, Equatable {
    let id: UInt64
    let name: String
    let identityText: String
    let canSave: Bool
    let busyText: String?
    let saveTitle: String
    let saveDetail: String
    let footnote: String?
    let displaysEmpty: Bool
}

struct RemoteAwayDTO: Codable, Equatable {
    let running: Bool
    let awayUntil: Date?
    let awayHours: Int
    let preventIdle: Bool
    let preventDisplaySleep: Bool
    let powerActive: Bool
    let pluggedIn: Bool
    let ownerPeerID: String?
    let privacyCurtain: Bool
}

struct RemoteDepartureIssueDTO: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let hint: String
    let buttonTitle: String?
    let actionKind: String // "add" | "manage" | "enable" | "recording" | "accessibility" | "trialNearby"
}

struct RemoteTrialResultDTO: Codable, Equatable {
    let passed: Bool
    let dateText: String
    let summary: String
    let nextStep: String?
}

struct RemoteDepartureStatusRowDTO: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let stateText: String
    let tone: String // "green" | "orange" | "red" | "secondary"
    let tip: String?
}

struct RemoteDepartureDTO: Codable, Equatable {
    let selectedPeerID: String
    let overviewTitle: String
    let summaryText: String
    let detailTimestampText: String
    let needsAttention: Bool
    let issues: [RemoteDepartureIssueDTO]
    let powerWarning: Bool
    let powerTipText: String
    let localStatusText: String
    let localStatusTone: String
    let localResult: RemoteTrialResultDTO?
    let localLiveRoute: String?
    let remoteStatusText: String
    let remoteStatusTone: String
    let remoteResult: RemoteTrialResultDTO?
    let remoteLiveRoute: String?
    let wideAvailable: Bool
    let wideAllowed: Bool
    let statusRows: [RemoteDepartureStatusRowDTO]
}

struct RemotePreferencesDTO: Codable, Equatable {
    let autoResume: Bool
    let autoResumeDisabled: Bool
    let privacyCurtain: Bool
    let lockOnDisconnect: Bool
}

struct RemoteCrossNetworkDTO: Codable, Equatable {
    let builtInReady: Bool
    let iCloudConfigured: Bool
    let loaded: Bool
    let boundHost: String?
    let boundIsManual: Bool
    let relayDescription: String
    let progress: String?
    let message: String?
    let ownerDeviceID: String
    let ownerPublicKey: String
    let manualAccountID: String
    let deployCommand: String
    let canManualBind: Bool
    let onlinePeerIDs: [String]
    let fallbackRelayReady: Bool
}

struct RemoteHistoryItemDTO: Codable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let disambiguator: String?
    let summary: String
    let timeText: String
    let isActive: Bool
    let timestamp: Date
    let durationSeconds: Int?
    let controlled: Bool
}

struct RemoteEngineSnapshot: Codable, Equatable {
    let modelName: String
    let statusText: String
    let statusTone: String // "green" | "blue" | "orange" | "secondary"
    let accepting: Bool
    let hosting: Bool
    let waiting: Bool
    let connecting: Bool
    let connected: Bool
    let canSwitch: Bool
    let mayInvite: Bool
    let statusNotice: String
    let transferStatus: String
    let trustedCount: Int
    let connectedCount: Int
    let connectedLabel: String
    let hasPendingControlOrBinding: Bool
    let needsConfirmStop: Bool
    let canResumeRecording: Bool
    let hasAccessibility: Bool

    let invitationCode: String
    let shortPIN: String
    let invitationExpiresAt: Date?
    let invitationServiceName: String
    let nearbyTargets: [RemoteNearbyTargetDTO]

    let savedPeers: [RemotePeerDTO]
    let displays: [RemoteDisplayDTO]
    let activeLinks: [RemoteActiveLinkDTO]
    let pendingApproval: RemotePendingApprovalDTO?

    let away: RemoteAwayDTO
    let departure: RemoteDepartureDTO
    let preferences: RemotePreferencesDTO
    let crossNetwork: RemoteCrossNetworkDTO
    let history: [RemoteHistoryItemDTO]
}

enum RemoteBridgeCodec {
    static func encode(_ envelope: RemoteBridgeEnvelope) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        guard var data = try? encoder.encode(envelope), data.count <= RemoteBridgeLimits.maxFrameBytes else {
            return nil
        }
        data.append(0x0A)
        return data
    }

    static func decode(_ line: Data) -> RemoteBridgeEnvelope? {
        guard !line.isEmpty, line.count <= RemoteBridgeLimits.maxFrameBytes else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try? decoder.decode(RemoteBridgeEnvelope.self, from: line)
    }
}

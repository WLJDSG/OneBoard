import Foundation

/// The payload is an already authenticated, end-to-end sealed signalling
/// envelope. Neither transport may be used for media, key events or files.
@MainActor
protocol RemoteMailbox: AnyObject {
    func start()
    func send(_ encrypted: Data)
    func stop()
}

struct MailboxAddress: Hashable {
    let localID: String
    let remoteID: String
    let channel: String

    static func validID(_ value: String) -> Bool {
        (16...64).contains(value.utf8.count) && value.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }

    var isValid: Bool {
        localID != remoteID && Self.validID(localID) && Self.validID(remoteID) &&
        channel.utf8.count == 32 && channel.utf8.allSatisfy {
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }
    }
}

enum MailboxFailure: String, Error {
    case invalidBinding = "SIGNAL_BINDING_INVALID"
    case unavailable = "SIGNAL_UNAVAILABLE"
    case expired = "SIGNAL_TIMEOUT"
    case queueFull = "SIGNAL_QUEUE_FULL"
    case invalidMessage = "SIGNAL_INVALID"
    case accountChanged = "ACCOUNT_CHANGED"
    case accountUnavailable = "ICLOUD_UNAVAILABLE"
    case entitlementMissing = "ICLOUD_NOT_CONFIGURED"
    case authRequired = "AUTH_REQUIRED"
    case revoked = "PEER_REVOKED"
    case rateLimited = "RATE_LIMITED"
}

/// Each accepted packet gets 90 seconds including time queued before a channel
/// connects. Backpressure always rejects new work rather than dropping a cancel.
struct MailboxOutbox {
    struct Item {
        let id = UUID().uuidString
        let bytes: Data
        let kind: String
        let expires = Date().addingTimeInterval(90)
    }

    private(set) var items: [Item] = []
    private var byteCount = 0

    mutating func enqueue(_ data: Data, kind: String = "") throws {
        guard (24...48_128).contains(data.count) else { throw MailboxFailure.invalidMessage }
        guard items.count < 128, data.count <= 1_048_576 - byteCount else { throw MailboxFailure.queueFull }
        items.append(Item(bytes: data, kind: kind))
        byteCount += data.count
    }

    mutating func confirm(_ id: String) {
        guard let first = items.first, first.id == id else { return }
        byteCount -= first.bytes.count
        items.removeFirst()
    }
}

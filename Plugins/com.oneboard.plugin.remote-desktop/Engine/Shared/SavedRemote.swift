import CryptoKit
import Foundation
import Security

struct SavedRemote: Identifiable, Codable {
    let id: String
    var name: String
    let host: Bool
    let remotePublic: Data
    let signingPublic: Data
    var worker: URL?
    var access: DeviceAccess?
    // nil is a legacy or unconfirmed pair. Only a confirmed grant enrolls a viewer.
    var wakeOnDemand: Bool?
    var pendingReceipt: UUID?
    var displayName: String { pendingReceipt == nil ? name : name + " · 保存待核对" }
    var serviceName: String { "OneBoard · " + String(id.prefix(14)) }

    /// A new invitation can carry a different display name for an existing pair.
    /// Only an exact channel, role and both public keys may retain the stored policy.
    static func remember(in peers: inout [SavedRemote], channel: String, remote: Data,
                         name: String, host: Bool) throws -> Bool {
        guard remote.count == 64 else { throw MailboxFailure.invalidBinding }
        let fresh = SavedRemote(id: channel, name: String(name.prefix(32)), host: host,
                                remotePublic: remote.prefix(32), signingPublic: remote.suffix(32))
        if let index = peers.firstIndex(where: { $0.id == channel }) {
            let previous = peers[index]
            if previous.host == host, previous.remotePublic == fresh.remotePublic,
               previous.signingPublic == fresh.signingPublic { return false }
            peers[index] = fresh
        } else {
            guard peers.count < 16 else { throw MailboxFailure.queueFull }
            peers.append(fresh)
        }
        return true
    }
}

struct RemoteIdentity: Codable {
    private let agreement: Data
    private let signing: Data

    init() {
        agreement = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
        signing = Curve25519.Signing.PrivateKey().rawRepresentation
    }
    enum CodingKeys: String, CodingKey { case agreement, signing }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        agreement = try values.decode(Data.self, forKey: .agreement)
        signing = try values.decode(Data.self, forKey: .signing)
    }

    var signer: Curve25519.Signing.PrivateKey { get throws { try .init(rawRepresentation: signing) } }
    var invitation: Data { get throws {
        let k = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: agreement)
        return try k.publicKey.rawRepresentation + signer.publicKey.rawRepresentation
    }}
    func pair(with bytes: Data) throws -> PairingMaterial {
        guard bytes.count == 64 else { throw MailboxFailure.invalidBinding }
        let local = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: agreement)
        let remote = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: bytes.prefix(32))
        let mine = try invitation
        guard mine != bytes else { throw MailboxFailure.invalidBinding }
        let secret = try local.sharedSecretFromKeyAgreement(with: remote)
        let key = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("OneBoardRemote/v1".utf8),
            sharedInfo: mine.lexicographicallyPrecedes(bytes) ? mine + bytes : bytes + mine, outputByteCount: 16)
        return PairingMaterial(secret: key)
    }
}

/// A bounded device-local collection. No iCloud Keychain synchronisation of private keys.
actor RemoteVault {
    static let shared = RemoteVault()
    private struct Storage: Codable {
        var identity = RemoteIdentity()
        var peers = [SavedRemote]()
    }
    #if REMOTE_POLICY_TESTS || REMOTE_EPHEMERAL_VAULT
    private var isolated = Storage()
    #else
    private var query: [String:Any] {
        var value: [String:Any] = [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.oneboard.remote.pairing.v1",
         kSecAttrAccount as String: "device",
         kSecAttrSynchronizable as String: false]
        #if !os(macOS)
        value[kSecUseDataProtectionKeychain as String] = true
        #if ONEBOARD_REMOTE_UI_TESTS
        value[kSecAttrService as String] = "com.oneboard.remote.ui-fixture.v1"
        #endif
        #endif
        return value
    }
    #endif
    private func read() throws -> Storage? {
        #if REMOTE_POLICY_TESTS || REMOTE_EPHEMERAL_VAULT
        return isolated
        #else
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let result = SecItemCopyMatching(lookup as CFDictionary, &value)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let bytes = value as? Data, bytes.count < 65536 else {
            throw MailboxFailure.invalidBinding
        }
        return try JSONDecoder().decode(Storage.self, from: bytes)
        #endif
    }
    private func write(_ store: Storage) throws {
        #if REMOTE_POLICY_TESTS || REMOTE_EPHEMERAL_VAULT
        isolated = store
        #else
        let data = try JSONEncoder().encode(store)
        var attributes: [String:Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var result = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            attributes.merge(query) { a,_ in a }
            result = SecItemAdd(attributes as CFDictionary,nil)
        }
        guard result == errSecSuccess else { throw MailboxFailure.invalidBinding }
        #endif
    }
    func list() throws -> [SavedRemote] { try read()?.peers ?? [] }
    func identity() throws -> RemoteIdentity {
        if let store = try read() { return store.identity }
        let store = Storage()
        try write(store)
        return store.identity
    }
    func remember(remote: Data, name: String, host: Bool, firstGrant: DeviceAccess? = nil, pending: UUID? = nil) throws -> [SavedRemote] {
        guard var store = try read() else { throw MailboxFailure.invalidBinding }
        let pair = try store.identity.pair(with: remote)
        var changed = try SavedRemote.remember(in: &store.peers, channel: pair.channel,
                                               remote: remote, name: name, host: host)
        if changed, !host, let pending, let i = store.peers.firstIndex(where: { $0.id == pair.channel }) {
            store.peers[i].pendingReceipt = pending
        }
        // A fresh, explicitly confirmed grant may promote an ask-every-time device.
        // A repeated invitation never replaces an existing (even expired) policy.
        if host, let policy = firstGrant, policy.live, policy.mode == .trusted,
           [1, 3, 11].contains(policy.grants), let i = store.peers.firstIndex(where: { $0.id == pair.channel }),
           store.peers[i].access == nil, store.peers.filter({ $0.access?.live == true }).count < 3 {
            store.peers[i].access = policy
            changed = true
        }
        try Task.checkCancellation()
        if changed { try write(store) }
        return store.peers
    }
    // Never remove a previous pairing on a failed or late receipt.
    func resolveReceipt(channel: String, session: UUID, result: PairingResult) throws -> [SavedRemote] {
        guard var store = try read(),
              let i = store.peers.firstIndex(where: { !$0.host && $0.id == channel }) else {
            throw MailboxFailure.invalidBinding
        }
        switch result {
        case .failed:
            guard store.peers[i].pendingReceipt == session else { return store.peers }
            store.peers.remove(at: i)
        case .unconfirmed:
            return store.peers
        case .saved, .view, .document, .desktop:
            store.peers[i].pendingReceipt = nil
            if result != .saved, store.peers[i].wakeOnDemand == nil {
                store.peers[i].wakeOnDemand = true
            }
        }
        try Task.checkCancellation()
        try write(store)
        return store.peers
    }
    func setWake(_ peer: SavedRemote, enabled: Bool) throws -> [SavedRemote] {
        guard !peer.host, var store = try read(),
              let index = store.peers.firstIndex(where: {
                  !$0.host && $0.id == peer.id && $0.remotePublic == peer.remotePublic &&
                  $0.signingPublic == peer.signingPublic
              }) else { throw MailboxFailure.invalidBinding }
        let current = store.peers[index].wakeOnDemand
        if current != nil && current != enabled {
            store.peers[index].wakeOnDemand = enabled
            try Task.checkCancellation()
            try write(store)
        }
        return store.peers
    }
    func updateName(of peer: SavedRemote, to name: String) throws -> Bool {
        guard var store = try read(), let index = store.peers.firstIndex(where: {
            $0.id == peer.id && $0.host == peer.host && $0.signingPublic == peer.signingPublic &&
            $0.remotePublic == peer.remotePublic && $0.name == peer.name
        }) else { return false }
        store.peers[index].name = name
        try Task.checkCancellation()
        try write(store)
        return true
    }

    func upgradeDesktop(_ peer: SavedRemote) throws -> [SavedRemote] {
        guard var store = try read(), let index = store.peers.firstIndex(where: {
            $0.id == peer.id && $0.host && $0.access == peer.access &&
            $0.signingPublic == peer.signingPublic && $0.remotePublic == peer.remotePublic
        }), var grant = peer.access, grant.live else { throw MailboxFailure.invalidBinding }
        grant.grants |= 10
        guard grant.live else { throw MailboxFailure.invalidBinding }
        store.peers[index].access = grant
        try Task.checkCancellation()
        try write(store)
        return store.peers
    }

    func update(_ id: String, access: DeviceAccess? = nil, worker: URL? = nil) throws -> [SavedRemote] {
        guard var store = try read(), let i = store.peers.firstIndex(where: { $0.id == id })
            else { throw MailboxFailure.invalidBinding }
        if let worker {
            guard WorkerTransport.validatedHost(worker) != nil else { throw MailboxFailure.invalidBinding }
            store.peers[i].worker = worker
        } else {
            guard store.peers[i].host else { throw MailboxFailure.invalidBinding }
            store.peers[i].access = access
        }
        try write(store)
        return store.peers
    }
    func clearWorker(endpoint: URL) throws -> [SavedRemote] {
        guard var store = try read() else { return [] }
        var changed = false
        for i in store.peers.indices where store.peers[i].worker == endpoint {
            store.peers[i].worker = nil
            changed = true
        }
        if changed { try write(store) }
        return store.peers
    }
    func forget(_ peer: SavedRemote) throws -> [SavedRemote] {
        guard var store = try read() else { return [] }
        store.peers.removeAll { $0.id == peer.id }
        try write(store)
        return store.peers
    }
    func material(for peer: SavedRemote) throws -> PairingMaterial {
        guard let store = try read(), let binding = store.peers.first(where: { $0.id == peer.id && $0.host == peer.host })
        else { throw MailboxFailure.invalidBinding }
        let pair = try store.identity.pair(with: binding.remotePublic + binding.signingPublic)
        guard peer.id == pair.channel else { throw MailboxFailure.invalidBinding }
        return pair
    }
}

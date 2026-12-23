import CryptoKit
import Foundation
import Security

/// One local owner binding. Access tokens, signing keys, tickets and peer lists
/// do not belong here. Paired-device routing remains in RemoteVault.
struct PersonalServiceBinding: Codable, Sendable {
    let accountID: String
    let ownerID: String
    let endpoint: URL
    let version: Int
    var manual: Bool? = nil

    static func manualAccountID(for ownerID: String) -> String {
        let digest = SHA256.hash(data: Data(("OneBoard/manual-worker/v1\n" + ownerID).utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func normalizedEndpoint(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty, let url = URL(string: trimmed),
              let host = WorkerTransport.validatedHost(url) else { return nil }
        return URL(string: "https://" + host)
    }

    func validate(owner: String) throws {
        guard version == 1, ownerID == owner,
              [ownerID, accountID].allSatisfy({ value in
                  value.utf8.count == 32 && value.utf8.allSatisfy {
                      (48...57).contains($0) || (97...102).contains($0)
                  }
              }),
              let host = WorkerTransport.validatedHost(endpoint),
              manual == true || host.hasPrefix(InvitationPackage.name(accountID: accountID) + "."),
              endpoint.absoluteString == "https://" + host else {
            throw PersonalServiceStore.Failure.identityChanged
        }
    }
}

actor PersonalServiceStore {
    static let shared = PersonalServiceStore()
    enum Failure: Error { case identityChanged, storageUnavailable, bindingExists }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.oneboard.remote.personal-service.v1",
         kSecAttrAccount as String: "owner",
         kSecAttrSynchronizable as String: false]
    }

    func load() throws -> PersonalServiceBinding? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data, data.count <= 4096,
              let value = try? JSONDecoder().decode(PersonalServiceBinding.self, from: data) else {
            throw Failure.storageUnavailable
        }
        return value
    }

    func save(_ binding: PersonalServiceBinding, owner: String) throws {
        try binding.validate(owner: owner)
        var item = query
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = try JSONEncoder().encode(binding)
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem { throw Failure.bindingExists }
        guard status == errSecSuccess else { throw Failure.storageUnavailable }
    }

    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure.storageUnavailable
        }
    }
}

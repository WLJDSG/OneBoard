import Foundation

final class GeminiAccountStore: @unchecked Sendable {
    static let shared = GeminiAccountStore(repository: .shared)

    private let defaults: UserDefaults?
    private let repository: PrivateDataRepository?
    private let profilesKey: String
    private let activeIDKey: String
    private let antigravityQuotaKey: String
    private let lock = NSLock()

    init(
        repository: PrivateDataRepository,
        profilesKey: String = Constants.UserDefaultsKeys.geminiAccountProfiles,
        activeIDKey: String = Constants.UserDefaultsKeys.activeGeminiAccountID,
        antigravityQuotaKey: String = Constants.UserDefaultsKeys.antigravityCLIQuotaSnapshot
    ) {
        self.repository = repository
        self.defaults = nil
        self.profilesKey = profilesKey
        self.activeIDKey = activeIDKey
        self.antigravityQuotaKey = antigravityQuotaKey
    }

    init(
        defaults: UserDefaults = .standard,
        profilesKey: String = Constants.UserDefaultsKeys.geminiAccountProfiles,
        activeIDKey: String = Constants.UserDefaultsKeys.activeGeminiAccountID,
        antigravityQuotaKey: String = Constants.UserDefaultsKeys.antigravityCLIQuotaSnapshot
    ) {
        self.defaults = defaults
        self.repository = nil
        self.profilesKey = profilesKey
        self.activeIDKey = activeIDKey
        self.antigravityQuotaKey = antigravityQuotaKey
    }

    var profiles: [GeminiAccountProfile] {
        get { lock.withLock { loadProfiles() } }
        set { lock.withLock { saveProfiles(newValue) } }
    }

    var activeAccountID: UUID? {
        get { lock.withLock { loadID(forKey: activeIDKey) } }
        set { lock.withLock { saveID(newValue, forKey: activeIDKey) } }
    }

    var antigravityQuota: AntigravityQuotaSnapshot? {
        get {
            lock.withLock {
                let data = repository.flatMap { try? $0.loadState(key: antigravityQuotaKey) }
                    ?? defaults?.data(forKey: antigravityQuotaKey)
                guard let data else { return nil }
                return try? JSONDecoder().decode(AntigravityQuotaSnapshot.self, from: data)
            }
        }
        set {
            lock.withLock {
                if let newValue {
                    guard let data = try? JSONEncoder().encode(newValue) else { return }
                    if let repository { try? repository.saveState(data, key: antigravityQuotaKey) }
                    else { defaults?.set(data, forKey: antigravityQuotaKey) }
                } else if let repository {
                    try? repository.deleteState(key: antigravityQuotaKey)
                } else {
                    defaults?.removeObject(forKey: antigravityQuotaKey)
                }
            }
        }
    }

    func add(_ profile: GeminiAccountProfile) {
        lock.withLock {
            var current = loadProfiles()
            current.append(profile)
            saveProfiles(current)
        }
    }

    func update(_ profile: GeminiAccountProfile) {
        lock.withLock {
            var current = loadProfiles()
            if let index = current.firstIndex(where: { $0.id == profile.id }) {
                current[index] = profile
                saveProfiles(current)
            }
        }
    }

    func delete(id: UUID) {
        lock.withLock {
            var current = loadProfiles()
            current.removeAll { $0.id == id }
            saveProfiles(current)
            if loadID(forKey: activeIDKey) == id { saveID(nil, forKey: activeIDKey) }
        }
    }

    private func loadProfiles() -> [GeminiAccountProfile] {
        let data = repository.flatMap { try? $0.loadState(key: profilesKey) }
            ?? defaults?.data(forKey: profilesKey)
        guard let data else { return [] }
        return (try? JSONDecoder().decode([GeminiAccountProfile].self, from: data)) ?? []
    }

    private func saveProfiles(_ profiles: [GeminiAccountProfile]) {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        if let repository { try? repository.saveState(data, key: profilesKey) }
        else { defaults?.set(data, forKey: profilesKey) }
    }

    private func loadID(forKey key: String) -> UUID? {
        if let data = repository.flatMap({ try? $0.loadState(key: key) }),
           let value = String(data: data, encoding: .utf8) {
            return UUID(uuidString: value)
        }
        return defaults?.string(forKey: key).flatMap(UUID.init(uuidString:))
    }

    private func saveID(_ id: UUID?, forKey key: String) {
        if let repository {
            if let id { try? repository.saveState(Data(id.uuidString.utf8), key: key) }
            else { try? repository.deleteState(key: key) }
        } else if let id {
            defaults?.set(id.uuidString, forKey: key)
        } else {
            defaults?.removeObject(forKey: key)
        }
    }
}

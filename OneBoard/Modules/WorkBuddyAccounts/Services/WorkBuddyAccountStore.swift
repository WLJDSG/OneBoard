import Foundation

final class WorkBuddyAccountStore: @unchecked Sendable {
    static let shared = WorkBuddyAccountStore(repository: .shared)

    private let repository: PrivateDataRepository?
    private let defaults: UserDefaults?
    private let profilesKey: String
    private let activeIDKey: String
    private let autoCheckinKey: String
    private let lock = NSLock()

    init(
        repository: PrivateDataRepository,
        profilesKey: String = Constants.UserDefaultsKeys.workBuddyAccountProfiles,
        activeIDKey: String = Constants.UserDefaultsKeys.activeWorkBuddyAccountID,
        autoCheckinKey: String = Constants.UserDefaultsKeys.workBuddyAutoCheckinEnabled
    ) {
        self.repository = repository
        self.defaults = nil
        self.profilesKey = profilesKey
        self.activeIDKey = activeIDKey
        self.autoCheckinKey = autoCheckinKey
    }

    init(
        defaults: UserDefaults = .standard,
        profilesKey: String = Constants.UserDefaultsKeys.workBuddyAccountProfiles,
        activeIDKey: String = Constants.UserDefaultsKeys.activeWorkBuddyAccountID,
        autoCheckinKey: String = Constants.UserDefaultsKeys.workBuddyAutoCheckinEnabled
    ) {
        self.repository = nil
        self.defaults = defaults
        self.profilesKey = profilesKey
        self.activeIDKey = activeIDKey
        self.autoCheckinKey = autoCheckinKey
    }

    var profiles: [WorkBuddyAccountProfile] {
        get { lock.withLock { loadProfiles() } }
        set { lock.withLock { saveProfiles(newValue) } }
    }

    var activeAccountID: UUID? {
        get { lock.withLock { loadID() } }
        set { lock.withLock { saveID(newValue) } }
    }

    var autoCheckinEnabled: Bool {
        get {
            lock.withLock {
                if let data = repository.flatMap({ try? $0.loadState(key: autoCheckinKey) }),
                   let str = String(data: data, encoding: .utf8) {
                    return str == "1"
                }
                if let defaults, defaults.object(forKey: autoCheckinKey) != nil {
                    return defaults.bool(forKey: autoCheckinKey)
                }
                return true
            }
        }
        set {
            lock.withLock {
                let data = Data((newValue ? "1" : "0").utf8)
                if let repository { try? repository.saveState(data, key: autoCheckinKey) }
                else { defaults?.set(newValue, forKey: autoCheckinKey) }
            }
        }
    }

    func add(_ profile: WorkBuddyAccountProfile) {
        lock.withLock {
            var current = loadProfiles()
            current.append(profile)
            saveProfiles(current)
        }
    }

    func update(_ profile: WorkBuddyAccountProfile) {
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
            if loadID() == id { saveID(nil) }
        }
    }

    private func loadProfiles() -> [WorkBuddyAccountProfile] {
        let data = repository.flatMap { try? $0.loadState(key: profilesKey) }
            ?? defaults?.data(forKey: profilesKey)
        guard let data else { return [] }
        return (try? JSONDecoder().decode([WorkBuddyAccountProfile].self, from: data)) ?? []
    }

    private func saveProfiles(_ profiles: [WorkBuddyAccountProfile]) {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        if let repository { try? repository.saveState(data, key: profilesKey) }
        else { defaults?.set(data, forKey: profilesKey) }
    }

    private func loadID() -> UUID? {
        if let data = repository.flatMap({ try? $0.loadState(key: activeIDKey) }),
           let value = String(data: data, encoding: .utf8) {
            return UUID(uuidString: value)
        }
        return defaults?.string(forKey: activeIDKey).flatMap(UUID.init(uuidString:))
    }

    private func saveID(_ id: UUID?) {
        if let id {
            let data = Data(id.uuidString.utf8)
            if let repository { try? repository.saveState(data, key: activeIDKey) }
            else { defaults?.set(id.uuidString, forKey: activeIDKey) }
        } else if let repository {
            try? repository.deleteState(key: activeIDKey)
        } else {
            defaults?.removeObject(forKey: activeIDKey)
        }
    }
}

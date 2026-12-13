import Foundation

struct ConfigurationSyncService {
    private let cloud: CloudConfigurationStoring
    private let repository: PrivateDataRepository
    private let defaults: UserDefaults
    private let sharedDefaults: UserDefaults

    init(
        cloud: CloudConfigurationStoring = CloudKitConfigurationStore(),
        repository: PrivateDataRepository = .shared,
        defaults: UserDefaults = .standard,
        sharedDefaults: UserDefaults = UserDefaults(suiteName: Constants.appGroupIdentifier) ?? .standard
    ) {
        self.cloud = cloud
        self.repository = repository
        self.defaults = defaults
        self.sharedDefaults = sharedDefaults
    }

    func synchronize(preferRemote: Bool = false) async throws -> Date {
        let local = try await makeLocalSnapshot()
        guard let remote = try await cloud.load() else {
            try await cloud.save(local)
            return local.modifiedAt
        }
        if remote == local { return remote.modifiedAt }
        if preferRemote || remote.modifiedAt > local.modifiedAt {
            try await apply(remote)
            return remote.modifiedAt
        }
        try await cloud.save(local)
        return local.modifiedAt
    }

    func backup(restore: Bool = false) async throws -> Date {
        if restore, let remote = try await cloud.load() {
            try await apply(remote)
            return Date()
        }
        // 先检查备份是否完整/已下载，不能覆盖未下载或无法解析的现有备份。
        let existing = try await cloud.load()
        let local = try await makeLocalSnapshot()
        if existing == local {
            return defaults.object(forKey: Constants.UserDefaultsKeys.iCloudLastSync) as? Date ?? existing!.modifiedAt
        }
        try await cloud.save(local)
        return Date()
    }

    func inspectConflict(
        lastSyncedRemoteModifiedAt: Date?,
        lastLocalChangeAt: Date?,
        preferRemote: Bool
    ) async throws -> (local: ConfigurationSnapshot, remote: ConfigurationSnapshot)? {
        guard let remote = try await cloud.load() else { return nil }
        let local = try await makeLocalSnapshot()
        if remote == local { return nil }

        let localHasUserData = !local.privateRecords.isEmpty
            || !(local.knowledgeFacts?.isEmpty ?? true)
            || Self.hasCollectionEntries(in: local.standardDefaults, key: "gateway_profiles")
            || Self.hasCollectionEntries(in: local.standardDefaults, key: "calendar.countdowns")

        if preferRemote {
            return localHasUserData ? (local, remote) : nil
        }

        guard let baseline = lastSyncedRemoteModifiedAt else {
            return localHasUserData ? (local, remote) : nil
        }

        let remoteChanged = remote.modifiedAt.timeIntervalSince(baseline) > 1
        let localChanged = (lastLocalChangeAt ?? local.modifiedAt).timeIntervalSince(baseline) > 1
        if remoteChanged && localChanged {
            return (local, remote)
        }
        return nil
    }

    static func merge(local: ConfigurationSnapshot, remote: ConfigurationSnapshot) -> ConfigurationSnapshot {
        // 1. 私有记录并集（同 namespace + recordID 保留 updatedAt 较新者）
        var mergedPrivate: [String: PrivateConfigurationRecord] = [:]
        for record in remote.privateRecords {
            mergedPrivate["\(record.namespace)::\(record.recordID)"] = record
        }
        for record in local.privateRecords {
            let key = "\(record.namespace)::\(record.recordID)"
            if let existing = mergedPrivate[key], existing.updatedAt > record.updatedAt {
                continue
            }
            mergedPrivate[key] = record
        }

        // 2. 应用状态并集（同 key 保留 updatedAt 较新者）
        var mergedState: [String: ApplicationConfigurationRecord] = [:]
        for record in remote.applicationState {
            mergedState[record.key] = record
        }
        for record in local.applicationState {
            if let existing = mergedState[record.key], existing.updatedAt > record.updatedAt {
                continue
            }
            mergedState[record.key] = record
        }

        // 3. 个人知识库并集（同 id 保留 lastConfirmedAt 较新者）
        let mergedFacts: [ScreenMemoryFactRecord]? = {
            let localFacts = local.knowledgeFacts ?? []
            let remoteFacts = remote.knowledgeFacts ?? []
            if local.knowledgeFacts == nil && remote.knowledgeFacts == nil {
                return nil
            }
            var byID: [String: ScreenMemoryFactRecord] = [:]
            for fact in remoteFacts {
                byID[fact.id] = fact
            }
            for fact in localFacts {
                if let existing = byID[fact.id], existing.lastConfirmedAt > fact.lastConfirmedAt {
                    continue
                }
                byID[fact.id] = fact
            }
            return byID.values.sorted { $0.lastConfirmedAt > $1.lastConfirmedAt }
        }()

        // 4. UserDefaults 合并：集合型 JSON 按 id 取并集，单值设置按较新修改时间胜出
        let localWinsScalar = local.modifiedAt >= remote.modifiedAt
        let mergedStandard = mergePlistData(
            localData: local.standardDefaults,
            remoteData: remote.standardDefaults,
            localWinsScalar: localWinsScalar,
            collectionKeys: ["gateway_profiles", "calendar.countdowns"]
        )
        let mergedShared = mergePlistData(
            localData: local.sharedDefaults,
            remoteData: remote.sharedDefaults,
            localWinsScalar: localWinsScalar,
            collectionKeys: []
        )

        return ConfigurationSnapshot(
            schema: ConfigurationSnapshot.schemaVersion,
            modifiedAt: Date(),
            standardDefaults: mergedStandard,
            sharedDefaults: mergedShared,
            privateRecords: mergedPrivate.values.sorted { ($0.namespace, $0.recordID) < ($1.namespace, $1.recordID) },
            applicationState: mergedState.values.sorted { $0.key < $1.key },
            knowledgeFacts: mergedFacts
        )
    }

    static func makeConflictInfo(for snapshot: ConfigurationSnapshot) -> ConfigurationConflictSideInfo {
        let accountCount = snapshot.privateRecords.filter { $0.namespace != "local_sync" && $0.namespace != "ai_quota" }.count
        let gatewayCount = collectionCount(in: snapshot.standardDefaults, key: "gateway_profiles")
        let countdownCount = collectionCount(in: snapshot.standardDefaults, key: "calendar.countdowns")
        let knowledgeCount = snapshot.knowledgeFacts?.count ?? 0
        var lines: [String] = []
        lines.append(L10n.format("私有配置 %@ 项 · 网关 %@ 个", String(accountCount), String(gatewayCount)))
        lines.append(L10n.format("倒数日 %@ 个 · 个人知识库 %@ 条", String(countdownCount), String(knowledgeCount)))
        return ConfigurationConflictSideInfo(updatedAt: snapshot.modifiedAt, summaryLines: lines)
    }

    private static func hasCollectionEntries(in plistData: Data, key: String) -> Bool {
        collectionCount(in: plistData, key: key) > 0
    }

    private static func collectionCount(in plistData: Data, key: String) -> Int {
        guard let dict = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
              let jsonData = dict[key] as? Data,
              let array = try? JSONSerialization.jsonObject(with: jsonData) as? [[String: Any]] else {
            return 0
        }
        return array.count
    }

    private static func mergePlistData(
        localData: Data,
        remoteData: Data,
        localWinsScalar: Bool,
        collectionKeys: Set<String>
    ) -> Data {
        let localDict = (try? PropertyListSerialization.propertyList(from: localData, options: [], format: nil) as? [String: Any]) ?? [:]
        let remoteDict = (try? PropertyListSerialization.propertyList(from: remoteData, options: [], format: nil) as? [String: Any]) ?? [:]

        var merged: [String: Any] = [:]
        let allKeys = Set(localDict.keys).union(remoteDict.keys)
        for key in allKeys {
            let localVal = localDict[key]
            let remoteVal = remoteDict[key]
            switch (localVal, remoteVal) {
            case let (l?, nil):
                merged[key] = l
            case let (nil, r?):
                merged[key] = r
            case let (l?, r?):
                if collectionKeys.contains(key),
                   let lData = l as? Data,
                   let rData = r as? Data,
                   let combined = mergeJSONArrayByID(localData: lData, remoteData: rData, localWinsSameID: localWinsScalar) {
                    merged[key] = combined
                } else {
                    merged[key] = localWinsScalar ? l : r
                }
            case (nil, nil):
                break
            }
        }
        return (try? PropertyListSerialization.data(fromPropertyList: merged, format: .xml, options: 0)) ?? localData
    }

    private static func mergeJSONArrayByID(localData: Data, remoteData: Data, localWinsSameID: Bool) -> Data? {
        guard let localArr = try? JSONSerialization.jsonObject(with: localData) as? [[String: Any]],
              let remoteArr = try? JSONSerialization.jsonObject(with: remoteData) as? [[String: Any]] else {
            return nil
        }
        var byID: [String: [String: Any]] = [:]
        var orderedIDs: [String] = []
        let first = localWinsSameID ? remoteArr : localArr
        let second = localWinsSameID ? localArr : remoteArr
        for item in first + second {
            guard let id = item["id"] as? String else { continue }
            if byID[id] == nil { orderedIDs.append(id) }
            byID[id] = item
        }
        let result = orderedIDs.compactMap { byID[$0] }
        return try? JSONSerialization.data(withJSONObject: result)
    }

    func saveMerged(_ snapshot: ConfigurationSnapshot) async throws {
        try await cloud.save(snapshot)
    }

    func makeLocalSnapshot() async throws -> ConfigurationSnapshot {
        let records = try repository.exportConfiguration()
        let change = defaults.object(forKey: Constants.UserDefaultsKeys.iCloudLastLocalChange) as? Date ?? .distantPast
        let databaseChange = (records.privateRecords.map(\.updatedAt) + records.applicationState.map(\.updatedAt)).max() ?? .distantPast
        let includeKnowledge = defaults.bool(forKey: Constants.UserDefaultsKeys.iCloudIncludeKnowledgeBase)
        let knowledgeFacts: [ScreenMemoryFactRecord]? = includeKnowledge
            ? await MainActor.run {
                guard let json = InstalledPluginStore.shared.performAction(
                    forPluginID: OneBoardPluginID.localIntelligence,
                    action: "exportFacts"
                ),
                      let data = json.data(using: .utf8) else { return nil }
                return try? JSONDecoder().decode([ScreenMemoryFactRecord].self, from: data)
            }
            : nil
        let knowledgeChange = knowledgeFacts?
            .map { Date(timeIntervalSince1970: $0.lastConfirmedAt) }
            .max() ?? .distantPast
        return ConfigurationSnapshot(
            schema: ConfigurationSnapshot.schemaVersion,
            modifiedAt: max(max(change, databaseChange), knowledgeChange),
            standardDefaults: try ConfigurationSnapshotCodec.encodeDefaults(defaults, keys: ConfigurationSnapshotCodec.standardKeys),
            sharedDefaults: try ConfigurationSnapshotCodec.encodeDefaults(sharedDefaults, keys: ConfigurationSnapshotCodec.sharedKeys),
            privateRecords: records.privateRecords,
            applicationState: records.applicationState,
            knowledgeFacts: knowledgeFacts
        )
    }

    func apply(_ snapshot: ConfigurationSnapshot) async throws {
        guard snapshot.schema == ConfigurationSnapshot.schemaVersion else { throw ConfigurationSyncError.invalidSnapshot }
        try ConfigurationSnapshotCodec.applyDefaults(snapshot.standardDefaults, to: defaults, keys: ConfigurationSnapshotCodec.standardKeys)
        try ConfigurationSnapshotCodec.applyDefaults(snapshot.sharedDefaults, to: sharedDefaults, keys: ConfigurationSnapshotCodec.sharedKeys)
        try repository.importConfiguration(privateRecords: snapshot.privateRecords, applicationState: snapshot.applicationState)
        if let facts = snapshot.knowledgeFacts, !facts.isEmpty,
           let data = try? JSONEncoder().encode(facts),
           let json = String(data: data, encoding: .utf8) {
            await MainActor.run {
                _ = InstalledPluginStore.shared.performAction(
                    forPluginID: OneBoardPluginID.localIntelligence,
                    action: "importFacts",
                    payloadJSON: json
                )
            }
        }
        defaults.set(snapshot.modifiedAt, forKey: Constants.UserDefaultsKeys.iCloudLastLocalChange)
        NotificationCenter.default.post(name: .oneBoardConfigurationDidSync, object: nil)
    }
}

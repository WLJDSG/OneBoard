import CloudKit
import Foundation
#if os(macOS)
import Security
#endif

/// Short-lived, foreground CloudKit transport. The owner must explicitly open
/// a window and stop it on lock, backgrounding, cancellation or peer removal.
@MainActor
final class CloudMailbox: RemoteMailbox {
    private static let containerID = "iCloud.com.oneboard.mac"
    private let address: MailboxAddress
    private let onData: (Data) -> Void
    private let onError: (String) -> Void
    private var outbox = MailboxOutbox()
    private var runner: Task<Void, Never>?
    private var accountObserver: NSObjectProtocol?
    private var generation = UUID()

    init(localID: String, remoteID: String, channel: String,
         onData: @escaping (Data) -> Void, onError: @escaping (String) -> Void) {
        self.address = MailboxAddress(localID: localID, remoteID: remoteID, channel: channel)
        self.onData = onData
        self.onError = onError
    }

    /// Calling CKContainer without a matching signed entitlement may terminate
    /// the process. iOS builds must opt in only with a provisioned profile.
    static var isConfigured: Bool {
        let configured = Bundle.main.object(forInfoDictionaryKey: "OneBoardCloudSyncAvailable")
        guard configured as? Bool == true || configured as? String == "YES" else { return false }
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let containers = SecTaskCopyValueForEntitlement(
                task, "com.apple.developer.icloud-container-identifiers" as CFString, nil
              ) as? [String],
              let services = SecTaskCopyValueForEntitlement(
                task, "com.apple.developer.icloud-services" as CFString, nil
              ) as? [String] else { return false }
        return containers.contains(containerID) && services.contains("CloudKit")
        #else
        return true
        #endif
    }

    func start() {
        guard runner == nil else { return }
        guard address.isValid else { return onError(MailboxFailure.invalidBinding.rawValue) }
        guard Self.isConfigured else { return onError(MailboxFailure.entitlementMissing.rawValue) }
        let current = generation
        accountObserver = NotificationCenter.default.addObserver(
            forName: .CKAccountChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.fail(.accountChanged, current) }
        }

        let address = self.address
        runner = Task { [weak self] in
            do {
                guard self?.generation == current && !Task.isCancelled else { return }
                let container = CKContainer(identifier: Self.containerID)
                guard try await container.accountStatus() == .available else {
                    throw MailboxFailure.accountUnavailable
                }
                try Task.checkCancellation()
                let mailbox = CloudZone(database: container.privateCloudDatabase, address: address)
                try await mailbox.open()
                let end = ContinuousClock.now + .seconds(600)
                var idleDelay = 1
                var retries = 0
                while self?.generation == current && !Task.isCancelled {
                    guard ContinuousClock.now < end else { throw MailboxFailure.expired }
                    do {
                        let outgoing = Array(self?.outbox.items.prefix(8) ?? [])
                        if !outgoing.isEmpty {
                            try await mailbox.write(outgoing)
                            guard self?.generation == current else { return }
                            for item in outgoing { self?.outbox.confirm(item.id) }
                        }
                        let received = try await mailbox.read { bytes in
                            guard self?.generation == current && !Task.isCancelled else { throw CancellationError() }
                            self?.onData(bytes)
                        }
                        retries = 0
                        if mailbox.moreComing { continue }
                        idleDelay = !received && outgoing.isEmpty ? min(5, idleDelay + 1) : 1
                        try await Task.sleep(for: .seconds(idleDelay))
                    } catch let error as CKError where error.code == .changeTokenExpired && retries == 0 {
                        mailbox.resetCursor()
                        retries += 1
                    } catch let error as CKError where retries < 3 && Self.transient.contains(error.code) {
                        retries += 1
                        let delay = max(error.retryAfterSeconds ?? 0, Double(1 << retries))
                        guard delay.isFinite, delay <= 90 else { throw MailboxFailure.rateLimited }
                        try await Task.sleep(for: .seconds(delay))
                    }
                }
            } catch let error as MailboxFailure {
                self?.fail(error, current)
            } catch {
                self?.fail(.accountUnavailable, current)
            }
        }
    }

    func send(_ encrypted: Data) {
        guard runner != nil else { return onError(MailboxFailure.unavailable.rawValue) }
        do { try outbox.enqueue(encrypted) }
        catch { fail(error as? MailboxFailure ?? .invalidMessage, generation) }
    }

    func stop() {
        generation = UUID()
        runner?.cancel()
        runner = nil
        outbox = MailboxOutbox()
        if let observer = accountObserver { NotificationCenter.default.removeObserver(observer) }
        accountObserver = nil
    }

    deinit {
        runner?.cancel()
        if let observer = accountObserver { NotificationCenter.default.removeObserver(observer) }
    }

    private func fail(_ failure: MailboxFailure, _ current: UUID) {
        guard generation == current else { return }
        stop()
        onError(failure.rawValue)
    }

    private static let transient: Set<CKError.Code> = [
        .networkFailure, .networkUnavailable, .serviceUnavailable, .zoneBusy, .requestRateLimited
    ]
}

@MainActor
private final class CloudZone {
    private let zone = CKRecordZone(zoneName: "RemoteInvitesV1")
    private let database: CKDatabase
    private let address: MailboxAddress
    private var cursor: CKServerChangeToken?
    private(set) var moreComing = false

    init(database: CKDatabase, address: MailboxAddress) {
        self.database = database
        self.address = address
    }

    func open() async throws {
        do { _ = try await database.recordZone(for: zone.zoneID) }
        catch let error as CKError where error.code == .zoneNotFound || error.code == .unknownItem {
            try Task.checkCancellation()
            _ = try await database.save(zone)
        }
    }

    func resetCursor() { cursor = nil }

    func write(_ pending: [MailboxOutbox.Item]) async throws {
        guard pending.allSatisfy({ $0.expires > Date() }) else { throw MailboxFailure.expired }
        let records = pending.map { item -> CKRecord in
            let recordID = CKRecord.ID(recordName: item.id, zoneID: zone.zoneID)
            let record = CKRecord(recordType: "EnvelopeV1", recordID: recordID)
            record["channel"] = address.channel as CKRecordValue
            record["sender"] = address.localID as CKRecordValue
            record["recipient"] = address.remoteID as CKRecordValue
            record["expiresAt"] = item.expires as CKRecordValue
            record["ciphertext"] = item.bytes as CKRecordValue
            return record
        }
        try Task.checkCancellation()
        let response = try await database.modifyRecords(saving: records, deleting: [], savePolicy: .allKeys)
        for record in records {
            guard let saved = response.saveResults[record.recordID] else { throw MailboxFailure.unavailable }
            _ = try saved.get()
        }
    }

    /// Advance the per-window cursor only after all modifications have been
    /// inspected. A reset may replay messages, so the signed inner IDs still
    /// need admission by the shared kernel before they take effect.
    func read(deliver: (Data) throws -> Void) async throws -> Bool {
        try Task.checkCancellation()
        let changes = try await database.recordZoneChanges(
            inZoneWith: zone.zoneID, since: cursor,
            desiredKeys: ["channel", "sender", "recipient", "expiresAt", "ciphertext"], resultsLimit: 16
        )
        try Task.checkCancellation()
        let records = try changes.modificationResultsByID.values.map { try $0.get().record }
        let now = Date()
        var inputs: [(Date, Data)] = []
        var consumed: [CKRecord.ID] = []
        for record in records {
            guard record.recordType == "EnvelopeV1",
                  let deadline = record["expiresAt"] as? Date else { continue }
            if deadline <= now {
                consumed.append(record.recordID)
                continue
            }
            guard deadline.timeIntervalSince(now) <= 90,
                  record["channel"] as? String == address.channel,
                  record["sender"] as? String == address.remoteID,
                  record["recipient"] as? String == address.localID,
                  let data = record["ciphertext"] as? Data,
                  (24...48_128).contains(data.count) else { continue }
            inputs.append((deadline, data))
            consumed.append(record.recordID)
        }
        for (_, bytes) in inputs.sorted(by: { $0.0 < $1.0 }) {
            try deliver(bytes)
        }
        if !consumed.isEmpty {
            try Task.checkCancellation()
            _ = try await database.modifyRecords(saving: [], deleting: consumed, atomically: false)
        }
        try Task.checkCancellation()
        cursor = changes.changeToken
        moreComing = changes.moreComing
        return !inputs.isEmpty
    }
}

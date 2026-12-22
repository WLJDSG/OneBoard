import Darwin
import Foundation
import OneBoardMCPTransport

enum ClientConfigError: Error { case unsafe, tooLarge, interrupted, changed, invalid, conflict, unavailable }

public enum ClientSetupAction: String, Sendable { case configure, remove, restore }
public enum ClientSetupState: String, Decodable, Sendable {
    case missing, current, stale, conflict, invalid, unsafe, tooLarge, unsupported, interrupted, unavailable
}

struct MCPClientConfiguration: Sendable {
    typealias Image = MCPConfigDisk.Image

    struct Ownership: Codable, Equatable, Sendable {
        let command: String
        let marker: UUID
    }
    struct Patch: Codable, Sendable {
        let offset, count: Int
        let insert: String

        func applying(to data: Data) throws -> (data: Data, inverse: Patch) {
            guard offset >= 0, count >= 0, offset <= data.count, count <= data.count - offset, count <= 8192,
                  insert.utf8.count <= 8192, let removed = String(data: data[offset..<(offset + count)], encoding: .utf8)
            else { throw ClientConfigError.invalid }
            var edited = data
            edited.replaceSubrange(offset..<(offset + count), with: insert.utf8)
            let inverse = Patch(offset: offset, count: insert.utf8.count, insert: removed)
            return (edited, inverse)
        }
    }
    struct Plan: Decodable {
        let state: ClientSetupState
        let patch: Patch?
    }
    /// 只留一份可逆差异与前后摘要，差异限于本应用管理的条目。不会将其他服务凭证复制到备份中。
    struct Undo: Codable, Sendable {
        let time: Date
        let original, installed: String
        let previous, next: Ownership?
        let missing: Bool
        let mode: mode_t
        let inverse: Patch
        let staging: UUID
        var unexpired: Bool { time <= .now && time.timeIntervalSinceNow > -7 * 86400 }
    }
    struct Receipt: Codable, Sendable {
        let location: String
        var owner: Ownership?
        var undo: Undo?
        var pending: Undo?
    }
    struct Snapshot: Sendable {
        let state: ClientSetupState
        let file: URL
        let fingerprint: String
        let marker: UUID?
        let managed: Bool
        let canUndo: Bool
        let interrupted: Bool
    }

    let profile: MCPProfile
    let disk: MCPConfigDisk
    let directory: URL
    let bridge: CoreRustBridge
    let command: String
    var receiptURL: URL { directory.appendingPathComponent(profile.rawValue + ".json") }

    private func hash(_ bytes: Data) throws -> String {
        let result = try bridge.automation(Data("fingerprint\n".utf8) + bytes)
        struct Digest: Decodable { let fingerprint: String }
        return try JSONDecoder().decode(Digest.self, from: result).fingerprint
    }

    private func fingerprint(_ image: Image) throws -> String {
        try hash(Data("\(image.mode)/\(image.data == nil ? 0 : 1)/".utf8) + (image.data ?? Data()))
    }

    func plan(_ image: Image, owner: Ownership?, marker: UUID, action: ClientSetupAction? = nil) throws -> Plan {
        guard let text = String(data: image.data ?? Data(), encoding: .utf8) else { throw ClientConfigError.invalid }
        var fields = ["client": profile.rawValue, "operation": action?.rawValue ?? "inspect",
                      "marker": marker.uuidString, "command": command, "text": text]
        if let owner { fields["oldCommand"] = owner.command }
        let bytes = try JSONEncoder().encode(fields)
        guard bytes.count < 512 * 1024 - 16 else { throw ClientConfigError.tooLarge }
        let result = try bridge.automation(Data("clientConfig\n".utf8) + bytes)
        return try JSONDecoder().decode(Plan.self, from: result)
    }

    private func load(_ version: String, cleanup: Bool) throws -> (Receipt, Bool) {
        let location = try hash(Data(disk.file.path.utf8))
        var info = stat()
        if lstat(directory.path, &info) == 0 { try MCPPrivateFiles.validate(directory) }
        guard let data = try MCPPrivateFiles.read(receiptURL, limit: 64 * 1024) else {
            return (Receipt(location: location), false)
        }
        var receipt = try JSONDecoder().decode(Receipt.self, from: data)
        guard receipt.location == location else { throw ClientConfigError.conflict }
        let interrupted = receipt.pending != nil
        if let pending = receipt.pending {
            guard version == pending.original || version == pending.installed else { throw ClientConfigError.interrupted }
            if cleanup {
                let tmp = disk.temporary(pending.staging)
                let image = try disk.read(tmp)
                if image.data != nil {
                    let expected = version == pending.installed ? pending.original : pending.installed
                    guard try fingerprint(image) == expected, unlink(tmp.path) == 0 else { throw ClientConfigError.interrupted }
                }
            }
            if version == pending.installed { receipt.owner = pending.next; receipt.undo = pending }
            receipt.pending = nil
            if cleanup { try save(receipt) }
        }
        if receipt.undo?.unexpired == false { receipt.undo = nil }
        return (receipt, interrupted)
    }

    private func save(_ receipt: Receipt) throws {
        let data = try JSONEncoder().encode(receipt)
        try MCPPrivateFiles.save(data, at: receiptURL)
        guard try MCPPrivateFiles.read(receiptURL) == data else { throw ClientConfigError.interrupted }
    }

    func inspect() throws -> Snapshot {
        try disk.checkPath(create: false)
        let before = try disk.read()
        let version = try fingerprint(before)
        let (receipt, interrupted) = try load(version, cleanup: false)
        let marker = receipt.owner?.marker
        let state = try plan(before, owner: receipt.owner, marker: marker ?? UUID()).state
        return Snapshot(state: state, file: disk.file, fingerprint: version, marker: marker, managed: receipt.owner != nil,
                        canUndo: receipt.undo?.installed == version, interrupted: interrupted)
    }

    func apply(_ action: ClientSetupAction, expected: String) throws {
        try disk.checkPath(create: false)
        let initial = try disk.read()
        let version = try fingerprint(initial)
        guard expected == version else { throw ClientConfigError.changed }
        var (receipt, _) = try load(version, cleanup: true)
        let marker = receipt.owner?.marker ?? UUID()
        let change: Patch
        let target: Ownership?
        var absent = false
        var mode = initial.mode
        let undoing = action == .restore || (action == .remove && receipt.undo?.installed == version &&
                                             receipt.undo?.previous == nil && receipt.owner != nil)
        if undoing {
            guard let backup = receipt.undo, backup.installed == version else { throw ClientConfigError.changed }
            change = backup.inverse
            target = backup.previous
            absent = backup.missing
            mode = backup.mode
        } else {
            let result = try plan(initial, owner: receipt.owner, marker: marker, action: action)
            guard result.state != .conflict else { throw ClientConfigError.conflict }
            if (action == .configure && result.state == .current) || (action == .remove && result.state == .missing) { return }
            guard let patch = result.patch else { throw ClientConfigError.invalid }
            change = patch
            target = action == .configure ? Ownership(command: command, marker: marker) : nil
        }
        let (bytes, inverse) = try change.applying(to: initial.data ?? Data())
        let desired = Image(data: absent ? nil : bytes, mode: mode)
        let digest = try fingerprint(desired)
        if undoing, digest != receipt.undo?.original { throw ClientConfigError.changed }
        let inspected = try plan(desired, owner: target, marker: target?.marker ?? marker)
        // 还原一次修复时，原件可能保留归属记录但条目已缺失。只接受摘要完全一致的原件。
        guard ((target == nil || undoing) && inspected.state == .missing) ||
              (target != nil && [.current, .stale].contains(inspected.state)) else { throw ClientConfigError.invalid }
        let backup = Undo(time: .now, original: version, installed: digest, previous: receipt.owner,
                          next: target, missing: initial.data == nil, mode: initial.mode, inverse: inverse, staging: UUID())
        receipt.pending = backup
        try save(receipt)
        do {
            try disk.replace(initial, with: desired, staging: backup.staging) { verified in
                let validation = try plan(verified, owner: target, marker: target?.marker ?? marker)
                guard validation.state == inspected.state, try fingerprint(verified) == digest else {
                    throw ClientConfigError.invalid
                }
            }
        } catch {
            if (try? disk.read()) == initial, !FileManager.default.fileExists(atPath: disk.temporary(backup.staging).path) {
                receipt.pending = nil
                try save(receipt)
            }
            throw error
        }
        receipt.owner = target
        receipt.pending = nil
        receipt.undo = action == .restore ? nil : backup
        try save(receipt)
    }
}

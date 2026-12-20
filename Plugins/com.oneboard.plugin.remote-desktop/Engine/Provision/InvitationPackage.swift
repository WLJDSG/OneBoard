import CryptoKit
import Foundation

/// The write-capable flow only deploys invitation modules from a pinned build.
/// No customer-supplied script, TURN secret, billing binding or extra module is accepted.
struct InvitationPackage: Sendable {
    private static let names = ["worker.mjs", "service.mjs", "account.mjs", "relay.mjs",
                                "turn.mjs", "protocol.mjs", "policy.mjs"]
    let body: Data
    let accountID: String
    let contentType: String
    let scriptName: String

    static func name(accountID: String) -> String {
        let suffix = SHA256.hash(data: Data(accountID.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
        return "oneboard-remote-" + suffix
    }

    static func prepare(
        folder: URL, expectedHash: String, accountID: String, ownerDeviceID: String, ownerPublicKey: String
    ) async throws -> Self {
        try Task.checkCancellation()
        guard folder.isFileURL,
              accountID.range(of: #"^[a-f0-9]{32}$"#, options: .regularExpression) != nil,
              expectedHash.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil,
              ownerDeviceID.range(of: #"^[a-zA-Z0-9_-]{16,64}$"#, options: .regularExpression) != nil,
              ownerPublicKey.range(of: #"^[a-zA-Z0-9_-]{43}$"#, options: .regularExpression) != nil,
              let raw = Data(base64Encoded: ownerPublicKey.replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/") + "="), raw.count == 32,
              raw.contains(where: { $0 != 0 }),
              raw.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").dropLast() == ownerPublicKey,
              (try? Curve25519.Signing.PublicKey(rawRepresentation: raw)) != nil else {
            throw CloudflareSetupError.templateRejected
        }
        let boundary = "oneboard-" + UUID().uuidString
        var body = Data()
        var hash = SHA256()
        for name in names {
            try Task.checkCancellation()
            let url = folder.appendingPathComponent(name)
            let attributes = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
                  let size = attributes.fileSize, (1...131_072).contains(size) else {
                throw CloudflareSetupError.templateRejected
            }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            guard let data = try file.read(upToCount: 131_073), data.count == size else {
                throw CloudflareSetupError.templateRejected
            }
            hash.update(data: Data("\(name)\0\(size)\0".utf8))
            hash.update(data: data)
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(name)\"\r\nContent-Type: application/javascript+module\r\n\r\n".utf8))
            body.append(data)
            body.append(Data("\r\n".utf8))
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == expectedHash else {
            throw CloudflareSetupError.templateRejected
        }
        let bindings: [[String: String]] = [
            ["type": "plain_text", "name": "ACCOUNT_ID", "text": accountID],
            ["type": "plain_text", "name": "OWNER_DEVICE_ID", "text": ownerDeviceID],
            ["type": "plain_text", "name": "OWNER_PUBLIC_KEY", "text": ownerPublicKey],
            ["type": "plain_text", "name": "RELAY_POLICY", "text": "disabled"],
            ["type": "durable_object_namespace", "name": "ACCOUNT_LEDGER", "class_name": "RemoteAccount"]
        ]
        let metadata: [String: Any] = [
            "main_module": "worker.mjs", "compatibility_date": "2025-09-01", "bindings": bindings,
            "migrations": ["new_tag": "v1", "steps": [["new_sqlite_classes": ["RemoteAccount"]]]],
            "observability": ["enabled": false]
        ]
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"metadata\"\r\nContent-Type: application/json\r\n\r\n".utf8))
        body.append(try JSONSerialization.data(withJSONObject: metadata))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return Self(body: body, accountID: accountID, contentType: "multipart/form-data; boundary=" + boundary,
                    scriptName: Self.name(accountID: accountID))
    }
}

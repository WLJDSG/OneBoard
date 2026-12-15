import Foundation
import Security
import CryptoKit

struct CaptureCertificateStatus {
    var exists: Bool
    var trusted: Bool
    var fingerprint: String
}
enum CaptureCertificate {
    static func status(directory: URL) throws -> CaptureCertificateStatus {
        let url = directory.appendingPathComponent("mitmproxy-ca-cert.cer")
        guard FileManager.default.fileExists(atPath: url.path) else { return .init(exists: false, trusted: false, fingerprint: "") }
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("mitmproxy-ca.pem").path) else { return .init(exists: false, trusted: false, fingerprint: "") }
        let source = try Data(contentsOf: url)
        let der: Data
        if let pem = String(data: source, encoding: .utf8), pem.contains("BEGIN CERTIFICATE") {
            let base64 = pem.components(separatedBy: "\n").filter { !$0.hasPrefix("-----") }.joined()
            guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else { throw CaptureFailure(message: "本机证书格式无效") }; der = data
        } else { der = source }
        guard let certificate = SecCertificateCreateWithData(nil, der as CFData) else { throw CaptureFailure(message: "本机证书无法读取") }
        var trust: SecTrust?
        let status = SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, nil), &trust)
        let trusted = status == errSecSuccess && trust.map { SecTrustEvaluateWithError($0, nil) } == true
        let fingerprint = SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined()
        return .init(exists: true, trusted: trusted, fingerprint: fingerprint)
    }
    static func installationArguments(directory: URL) -> [String] {
        ["add-trusted-cert", "-r", "trustRoot", "-p", "ssl", "-k",
         NSHomeDirectory() + "/Library/Keychains/login.keychain-db",
         directory.appendingPathComponent("mitmproxy-ca-cert.cer").path]
    }
    static func ensureGenerated(directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let certURL = directory.appendingPathComponent("mitmproxy-ca-cert.cer")
        let keyURL = directory.appendingPathComponent("mitmproxy-ca-key.pem")
        let combinedURL = directory.appendingPathComponent("mitmproxy-ca.pem")

        let fm = FileManager.default
        if fm.fileExists(atPath: certURL.path),
           fm.fileExists(atPath: keyURL.path),
           fm.fileExists(atPath: combinedURL.path) {
            return
        }

        if fm.fileExists(atPath: certURL.path),
           fm.fileExists(atPath: combinedURL.path),
           !fm.fileExists(atPath: keyURL.path),
           let combined = try? String(contentsOf: combinedURL, encoding: .utf8),
           let keyBlock = extractPrivateKeyPEM(from: combined) {
            try keyBlock.write(to: keyURL, atomically: true, encoding: .utf8)
            try secureFiles(directory: directory)
            return
        }

        let cnfURL = directory.appendingPathComponent("oneboard-ca-\(UUID().uuidString).cnf")
        let cnfContent = """
        [req]
        distinguished_name = req_dn
        x509_extensions = v3_ca
        prompt = no

        [req_dn]
        CN = OneBoard Local MITM CA
        O = OneBoard

        [v3_ca]
        subjectKeyIdentifier = hash
        authorityKeyIdentifier = keyid:always,issuer
        basicConstraints = critical, CA:TRUE
        keyUsage = critical, digitalSignature, cRLSign, keyCertSign
        """
        try cnfContent.write(to: cnfURL, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: cnfURL) }

        _ = try CaptureCodingAgent.command(
            "/usr/bin/openssl",
            [
                "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                "-days", "3650",
                "-config", cnfURL.path,
                "-extensions", "v3_ca",
                "-keyout", keyURL.path,
                "-out", certURL.path,
            ],
            at: directory
        )

        let certPEM = try String(contentsOf: certURL, encoding: .utf8)
        let keyPEM = try String(contentsOf: keyURL, encoding: .utf8)
        let combined = certPEM.trimmingCharacters(in: .whitespacesAndNewlines)
            + "\n"
            + keyPEM.trimmingCharacters(in: .whitespacesAndNewlines)
            + "\n"
        try combined.write(to: combinedURL, atomically: true, encoding: .utf8)
        try secureFiles(directory: directory)
    }

    private static func extractPrivateKeyPEM(from combined: String) -> String? {
        guard let beginRange = combined.range(of: "-----BEGIN "),
              let endMarkerRange = combined.range(of: "PRIVATE KEY-----", range: beginRange.upperBound..<combined.endIndex),
              let endRange = combined.range(of: "-----END ", range: endMarkerRange.upperBound..<combined.endIndex),
              let tailRange = combined.range(of: "-----", range: endRange.upperBound..<combined.endIndex) else {
            return nil
        }
        return String(combined[beginRange.lowerBound..<tailRange.upperBound]) + "\n"
    }

    static func install(directory: URL) throws {
        try ensureGenerated(directory: directory)
        guard try status(directory: directory).exists else { throw CaptureFailure(message: "本机证书尚未生成，请重新开始抓包") }
        _ = try CaptureCodingAgent.command("/usr/bin/security", installationArguments(directory: directory), at: directory)
    }
    static func secureFiles(directory: URL) throws {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files where ["pem", "cer", "p12", "conf"].contains(file.pathExtension) {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }
}

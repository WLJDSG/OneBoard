import OneBoardCore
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
    static func install(directory: URL) throws {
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

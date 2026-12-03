import Foundation
import XCTest
@testable import OneBoardKit

final class CloudBackupEnvelopeTests: XCTestCase {
    private let passphrase = "correct horse"
    private let recoveryKey = "OBRK-ABCD-EFGH-JKLM-NPQR-STUV"
    private let iterations = 10_000

    private func seal(_ text: String) throws -> Data {
        try CloudBackupEnvelopeCodec.seal(
            plaintext: Data(text.utf8),
            passphrase: passphrase,
            recoveryKey: recoveryKey,
            iterations: iterations
        )
    }

    func testSealAndOpenRoundTripWithPassphrase() throws {
        let envelope = try seal("{\"schema\":1}")
        let opened = try CloudBackupEnvelopeCodec.open(envelopeData: envelope, secret: passphrase)
        XCTAssertEqual(String(decoding: opened, as: UTF8.self), "{\"schema\":1}")
    }

    func testRecoveryKeyOpensSamePayload() throws {
        let envelope = try seal("payload")
        let opened = try CloudBackupEnvelopeCodec.open(envelopeData: envelope, secret: recoveryKey)
        XCTAssertEqual(String(decoding: opened, as: UTF8.self), "payload")
    }

    func testWrongSecretIsRejected() throws {
        let envelope = try seal("payload")
        XCTAssertThrowsError(try CloudBackupEnvelopeCodec.open(envelopeData: envelope, secret: "wrong secret")) { error in
            XCTAssertEqual(error as? CloudBackupEncryptionError, .invalidPassphrase)
        }
    }

    func testTamperedCiphertextFailsAuthentication() throws {
        var envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: seal("payload")) as? [String: Any])
        let cipher = try XCTUnwrap(envelope["ciphertextBase64"] as? String)
        var bytes = [UInt8](try XCTUnwrap(Data(base64Encoded: cipher)))
        bytes[0] ^= 0xFF
        envelope["ciphertextBase64"] = Data(bytes).base64EncodedString()
        let tampered = try JSONSerialization.data(withJSONObject: envelope)

        XCTAssertThrowsError(try CloudBackupEnvelopeCodec.open(envelopeData: tampered, secret: passphrase))
    }

    func testEmptySecretIsRejected() throws {
        let envelope = try seal("payload")
        XCTAssertThrowsError(try CloudBackupEnvelopeCodec.open(envelopeData: envelope, secret: "  ")) { error in
            XCTAssertEqual(error as? CloudBackupEncryptionError, .passphraseRequired)
        }
    }

    func testGeneratedRecoveryKeyFormat() {
        let key = CloudBackupEnvelopeCodec.generateRecoveryKey()
        XCTAssertTrue(key.hasPrefix("OBRK-"))
        XCTAssertEqual(key.count, 29)
        XCTAssertEqual(key.split(separator: "-").count, 6)
        XCTAssertFalse(key.contains("0"))
        XCTAssertFalse(key.contains("1"))
    }
}

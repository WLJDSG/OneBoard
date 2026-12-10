@testable import OneBoardTextTools
import Foundation
import XCTest
@testable import OneBoardKit

final class CryptoKeyFormatTests: XCTestCase {
    private func wrappedDER(_ pem: String) -> String {
        let raw = pem.split(separator: "\n").filter { !$0.hasPrefix("---") }.joined()
        return raw.enumerated().map { index, character in
            (index > 0 && index % 64 == 0 ? "\r\n\t" : "") + String(character)
        }.joined()
    }

    func testWrappedDERKeysEncryptDecryptAndSignRSAAndSM2() throws {
        let message = Data([0, 255, 32, 65, 127])
        for sm2 in [false, true] {
            let pair = try OpenSSLCrypto.keypair(sm2: sm2)
            let publicKey = wrappedDER(pair.publicKey)
            let privateKey = wrappedDER(pair.privateKey)
            let cipher = try OpenSSLCrypto.asymmetric(message, pem: publicKey, sm2: sm2, decrypt: false)
            XCTAssertEqual(try OpenSSLCrypto.asymmetric(cipher, pem: privateKey, sm2: sm2, decrypt: true), message)
            XCTAssertEqual(try OpenSSLCrypto.asymmetric(cipher, pem: pair.privateKey, sm2: sm2, decrypt: true), message)
            let algorithm = sm2 ? "SM2" : "RS256"
            let signature = try OpenSSLCrypto.sign(message, key: privateKey, algorithm: algorithm)
            XCTAssertTrue(try OpenSSLCrypto.verify(message, signature: signature, key: publicKey, algorithm: algorithm))
            XCTAssertTrue(try OpenSSLCrypto.verify(message, signature: signature, key: pair.publicKey, algorithm: algorithm))
        }
    }

    func testPEMInteriorIsPreservedAndMalformedDERStillFails() throws {
        let pair = try OpenSSLCrypto.keypair(sm2: false)
        let message = Data("key-format-boundary".utf8)
        let signature = try OpenSSLCrypto.sign(message, key: " \n" + pair.privateKey + "\n\t ", algorithm: "RS256")
        XCTAssertTrue(try OpenSSLCrypto.verify(message, signature: signature,
            key: " \n" + pair.publicKey + "\n\t ", algorithm: "RS256"))
        let invalidPrivate = "@" + wrappedDER(pair.privateKey)
        let invalidPublic = "@" + wrappedDER(pair.publicKey)
        XCTAssertThrowsError(try OpenSSLCrypto.sign(message, key: invalidPrivate, algorithm: "RS256"))
        XCTAssertThrowsError(try OpenSSLCrypto.verify(message, signature: signature, key: invalidPublic, algorithm: "RS256"))
        XCTAssertThrowsError(try OpenSSLCrypto.asymmetric(message, pem: invalidPublic, sm2: false, decrypt: false))
    }
}

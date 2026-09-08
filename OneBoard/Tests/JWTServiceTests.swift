import XCTest
import CryptoKit
@testable import OneBoardKit

final class JWTServiceTests: XCTestCase {
    private func token(algorithm: String, sign: (Data) throws -> Data) throws -> String {
        let header = try BinaryFormat.base64URL.encode(Data("{\"alg\":\"\(algorithm)\"}".utf8))
        let payload = try BinaryFormat.base64URL.encode(Data(#"{"sub":"123","exp":1000}"#.utf8))
        let input = header + "." + payload
        return input + "." + (try BinaryFormat.base64URL.encode(sign(Data(input.utf8))))
    }

    func testHS256VerifiedUnverifiedExpiredAndAlgorithmMismatch() throws {
        let key = String(repeating: "k", count: 32)
        let jwt = try token(algorithm: "HS256") { Data(HMAC<SHA256>.authenticationCode(for: $0, using: SymmetricKey(data: Data(key.utf8)))) }
        let output = try JWTService.inspect(jwt, verify: true, expected: .hs256, key: key, now: Date(timeIntervalSince1970: 2000))
        XCTAssertTrue(output.contains("签名有效")); XCTAssertTrue(output.contains("已过期"))
        XCTAssertTrue(try JWTService.inspect(jwt, verify: false, expected: .hs256, key: "").contains("未验签"))
        XCTAssertTrue(try JWTService.inspect(jwt, verify: true, expected: .hs256, key: "wrong").contains("签名无效"))
        XCTAssertThrowsError(try JWTService.inspect(jwt, verify: true, expected: .rs256, key: key))
        XCTAssertThrowsError(try JWTService.inspect(jwt, verify: true, expected: .hs256, key: "-----BEGIN PUBLIC KEY-----"))
    }

    func testRSAJWTAlgorithmsAndES256InteroperateWithCryptoKit() throws {
        let keys = try OpenSSLCrypto.keypair(sm2: false)
        for algorithm in [JWTAlgorithm.rs256, .rs384, .rs512, .ps256] {
            let jwt = try token(algorithm: algorithm.rawValue) { try OpenSSLCrypto.sign($0, key: keys.privateKey, algorithm: algorithm.rawValue) }
            XCTAssertTrue(try JWTService.inspect(jwt, verify: true, expected: algorithm, key: keys.publicKey).contains("签名有效"))
        }
        let ec = P256.Signing.PrivateKey()
        let jwt = try token(algorithm: "ES256") { try ec.signature(for: $0).rawRepresentation }
        XCTAssertTrue(try JWTService.inspect(jwt, verify: true, expected: .es256, key: ec.publicKey.pemRepresentation).contains("签名有效"))
    }

    func testNoneAndMalformedTokensCannotVerify() throws {
        let jwt = try token(algorithm: "none") { _ in Data() }
        XCTAssertThrowsError(try JWTService.inspect(jwt, verify: true, expected: .hs256, key: "secret"))
        XCTAssertThrowsError(try JWTService.inspect("a.b.c.d.e", verify: false, expected: .hs256, key: ""))
        XCTAssertThrowsError(try JWTService.inspect("@@.e30.", verify: false, expected: .hs256, key: ""))
    }
}

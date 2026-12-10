@testable import OneBoardTextTools
import XCTest
import CryptoKit
import Combine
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


extension JWTServiceTests {
    // 浏览器 jwt.box3.cn 实际生成，默认共享密钥按 Hex 解释。
    private var browserToken: String {
        "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJvbmVib2FyZC10ZXN0In0.Ia5uqxEbSmUfzlViXSIOS6o84yhCxVVMz7bNZf5ME1w"
    }

    func testBrowserGeneratedHS256KeyFormats() throws {
        for (key, format) in [("aaa", BinaryFormat.utf8), ("616161", .hex), ("YWFh", .base64)] {
            XCTAssertTrue(try JWTService.inspect(browserToken, verify: true, expected: .hs256, key: key, keyFormat: format).contains("签名有效"))
        }
        XCTAssertTrue(try JWTService.inspect(browserToken, verify: true, expected: .hs256, key: "616161", keyFormat: .utf8).contains("签名无效"))
    }

    func testGenerationMatchesBrowserAndRejectsInvalidInput() throws {
        XCTAssertEqual(try JWTService.generate(#"{"sub":"oneboard-test"}"#, algorithm: .hs256, key: "aaa"), browserToken)
        for payload in ["[]", "null", "invalid"] {
            XCTAssertThrowsError(try JWTService.generate(payload, algorithm: .hs256, key: "aaa"))
        }
        XCTAssertThrowsError(try JWTService.generate("{}", algorithm: .hs256, key: ""))
        XCTAssertThrowsError(try JWTService.generate("{}", algorithm: .hs256, key: "-----BEGIN PUBLIC KEY-----"))
    }

    func testGeneratedAlgorithmsAndES256RawSignature() throws {
        let rsa = try OpenSSLCrypto.keypair(sm2: false)
        let ec = P256.Signing.PrivateKey()
        for algorithm in JWTAlgorithm.allCases {
            let key = algorithm.hmac ? "test-secret" : algorithm == .es256 ? ec.pemRepresentation : rsa.privateKey
            let publicKey = algorithm.hmac ? key : algorithm == .es256 ? ec.publicKey.pemRepresentation : rsa.publicKey
            let jwt = try JWTService.generate(#"{"sub":"test","exp":1000}"#, algorithm: algorithm, key: key)
            XCTAssertTrue(try JWTService.inspect(jwt, verify: true, expected: algorithm, key: publicKey).contains("签名有效"), algorithm.rawValue)
            if algorithm == .es256 {
                let parts = jwt.split(separator: ".").map(String.init)
                let signature = try P256.Signing.ECDSASignature(rawRepresentation: BinaryFormat.base64URL.decode(parts[2]))
                XCTAssertTrue(ec.publicKey.isValidSignature(signature, for: Data((parts[0] + "." + parts[1]).utf8)))
            }
        }
    }
}


extension JWTServiceTests {
    @MainActor
    func testViewModelGeneratesAndVerifiesWithIndependentKeyFormat() async throws {
        let model = TextToolsViewModel(tool: .jwt, input: #"{"sub":"oneboard-test"}"#)
        XCTAssertEqual(model.jwtKeyFormat, .utf8)
        model.jwtMode = .generate
        model.jwtKeyFormat = .hex
        model.key = "616161"
        model.tool = .crypto
        model.cryptoOptions.keyFormat = .base64
        model.tool = .jwt
        XCTAssertEqual(model.jwtMode, .generate)
        XCTAssertEqual(model.jwtKeyFormat, .hex)
        let generated = expectation(description: "generated")
        var observer = model.$output.dropFirst().filter { !$0.isEmpty }.sink { _ in generated.fulfill() }
        model.run()
        await fulfillment(of: [generated], timeout: 5)
        observer.cancel()
        XCTAssertNil(model.error)
        XCTAssertEqual(model.output, browserToken)
        model.input = model.output
        model.jwtMode = .verify
        let verified = expectation(description: "verified")
        observer = model.$output.dropFirst().filter { !$0.isEmpty }.sink { _ in verified.fulfill() }
        model.run()
        await fulfillment(of: [verified], timeout: 5)
        observer.cancel()
        XCTAssertNil(model.error)
        XCTAssertTrue(model.output.contains("签名有效"))
        model.close()
    }
}


extension JWTServiceTests {
    func testWrappedDERBase64KeysGenerateAndVerifyLikePEM() throws {
        let pair = try OpenSSLCrypto.keypair(sm2: false)
        func wrappedDER(_ pem: String) -> String {
            let raw = pem.split(separator: "\n").filter { !$0.hasPrefix("---") }.joined()
            return raw.enumerated().map { index, character in
                (index > 0 && index % 64 == 0 ? "\r\n  " : "") + String(character)
            }.joined()
        }
        let payload = #"{"sub":"wrapped-der-test"}"#
        let token = try JWTService.generate(payload, algorithm: .rs256, key: wrappedDER(pair.privateKey))
        XCTAssertEqual(token, try JWTService.generate(payload, algorithm: .rs256, key: pair.privateKey))
        XCTAssertTrue(try JWTService.inspect(token, verify: true, expected: .rs256,
            key: wrappedDER(pair.publicKey)).contains("\u{7b7e}\u{540d}\u{6709}\u{6548}"))
    }
}

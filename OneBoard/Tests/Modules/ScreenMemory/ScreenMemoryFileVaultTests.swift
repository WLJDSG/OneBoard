import XCTest
@testable import OneBoardKit

final class ScreenMemoryFileVaultTests: XCTestCase {
    /// 测试用独立钥匙串命名空间：绝不触碰生产条目（生产条目曾被测试进程创建，
    /// 导致正式 App 读取时弹「输入登录钥匙串密码」的 ACL 授权框）。
    override func setUp() {
        super.setUp()
        ScreenMemoryFileVault.keychainServiceOverride = "com.oneboard.mac.screen-memory-vault.tests"
        ScreenMemoryFileVault.deleteKeyForTesting()
    }

    override func tearDown() {
        ScreenMemoryFileVault.deleteKeyForTesting()
        ScreenMemoryFileVault.keychainServiceOverride = nil
        super.tearDown()
    }

    func testRoundtripAndTamperDetection() throws {
        guard ScreenMemoryFileVault.isAvailable else {
            throw XCTSkip("Keychain 密钥不可用（无头测试环境），跳过加密回环测试")
        }
        let plain = Data("screen-memory-frame-abc123".utf8)
        let cipher = try ScreenMemoryFileVault.encrypt(plain)
        XCTAssertNotEqual(cipher, plain)
        let decrypted = try ScreenMemoryFileVault.decrypt(cipher)
        XCTAssertEqual(decrypted, plain)

        // 篡改密文（更换 payload 字节）必须解密失败。
        var tampered = cipher
        tampered[tampered.count / 2] ^= 0xFF
        XCTAssertThrowsError(try ScreenMemoryFileVault.decrypt(tampered))
    }

    func testDecryptRejectsGarbage() throws {
        guard ScreenMemoryFileVault.isAvailable else {
            throw XCTSkip("Keychain 密钥不可用（无头测试环境），跳过解密校验测试")
        }
        XCTAssertThrowsError(try ScreenMemoryFileVault.decrypt(Data("not-a-sealed-box".utf8)))
    }

    func testKeyPersistsAcrossCalls() throws {
        guard ScreenMemoryFileVault.isAvailable else {
            throw XCTSkip("Keychain 密钥不可用（无头测试环境），跳过密钥持久化测试")
        }
        let plain = Data("persist-check".utf8)
        let cipher = try ScreenMemoryFileVault.encrypt(plain)
        // 再次解密（重新读钥匙串）仍能解开先前加密的数据，证明密钥持久化而非每次生成。
        let decrypted = try ScreenMemoryFileVault.decrypt(cipher)
        XCTAssertEqual(decrypted, plain)
    }
}

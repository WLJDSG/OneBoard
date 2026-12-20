import CryptoKit
import Foundation
import Security

/// 屏幕时光机帧图片落盘加密：AES-256-GCM，密钥保存在本机数据保护钥匙串。
///
/// 屏幕记忆等于把用户全屏可见内容（含 OCR 文本对应的画面）持久化到磁盘，
/// HEIC 明文落盘是隐私故事里最薄弱的一环。这里对帧文件整体加密，
/// 密钥不落盘、由 Keychain 保管；解密只在读取（缩略图/预览）时进行。
/// 历史明文帧通过 `isEncrypted = 0` 兼容读取，不做强制迁移。
///
/// 钥匙串策略：统一使用数据保护钥匙串（`kSecUseDataProtectionKeychain`）。
/// 它按应用标识隔离访问，同应用读写不触发任何 ACL 授权弹窗——
/// 旧版文件型登录钥匙串条目按「可信应用 ACL」授权，跨进程（如测试运行器）创建的
/// 条目会让正式 App 读取时弹「输入登录钥匙串密码」。
enum ScreenMemoryFileVault {
    /// 测试可注入独立命名空间；生产代码不设置，绝不触碰测试产生的条目。
    nonisolated(unsafe) static var keychainServiceOverride: String?

    #if ONEBOARD_MAC_APP_STORE
    static var keychainService: String {
        keychainServiceOverride ?? (Bundle.main.bundleIdentifier ?? "invalid.oneboard.storeprobe") + ".screen-memory-vault"
    }
    #else
    static var keychainService: String { keychainServiceOverride ?? "com.oneboard.mac.screen-memory-vault" }
    #endif
    private static let keychainAccount = "frame-image-key"

    /// 旧版文件型钥匙串条目（测试运行器或历史版本创建）只尝试迁移一次；
    /// 用户拒绝授权后不再反复触发弹窗。
    nonisolated(unsafe) private static var legacyMigrationAttempted = false

    private static func dpQuery(returnData: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if returnData { query[kSecReturnData as String] = true }
        return query
    }

    /// 读取或首次生成 256 位密钥（数据保护钥匙串，不落盘）。
    static func key() throws -> SymmetricKey {
        var item: CFTypeRef?
        var status = SecItemCopyMatching(dpQuery(returnData: true) as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }

        // 数据保护钥匙串没有旧密钥：尝试把旧版文件型条目迁移过来（每次会话最多一次）。
        if status == errSecItemNotFound {
            migrateLegacyKeyIfNeeded()
            item = nil
            status = SecItemCopyMatching(dpQuery(returnData: true) as CFDictionary, &item)
            if status == errSecSuccess, let data = item as? Data, data.count == 32 {
                return SymmetricKey(data: data)
            }
        }

        // 首次生成并写入。
        let newKey = SymmetricKey(size: .bits256)
        let keyData = newKey.withUnsafeBytes { Data($0) }
        var add = dpQuery(returnData: false)
        add[kSecValueData as String] = keyData
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw NSError(
                domain: "ScreenMemoryFileVault", code: Int(addStatus),
                userInfo: [NSLocalizedDescriptionKey: "钥匙串写入失败: \(addStatus)"]
            )
        }
        return newKey
    }

    /// 旧版文件型钥匙串条目（无 DP 标志、service 同名）迁移到数据保护钥匙串后删除。
    /// 读取需要 ACL 授权（App 不在可信列表时会弹窗）：用户拒绝则本次会话不再尝试。
    private static func migrateLegacyKeyIfNeeded() {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        guard !legacyMigrationAttempted else { return }
        legacyMigrationAttempted = true
        let legacyQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(legacyQuery as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data, data.count == 32 else { return }

        var add = dpQuery(returnData: false)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return }

        var deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        deleteQuery[kSecUseDataProtectionKeychain as String] = false
        SecItemDelete(deleteQuery as CFDictionary)
        AppLogger.shared.info("[ScreenMemory] 已将帧加密密钥迁移到数据保护钥匙串")
        #endif
    }

    /// 加密（输出为 nonce + 密文 + tag 顺序拼接的 combined 表示）。
    static func encrypt(_ plaintext: Data) throws -> Data {
        let sealed = try AES.GCM.seal(plaintext, using: key())
        // AES.GCM.Nonce 本身遵循 DataProtocol，直接构造 Data 即为其 12 字节原始值。
        var combined = Data(sealed.nonce)
        combined.append(sealed.ciphertext)
        combined.append(sealed.tag)
        return combined
    }

    /// 解密；密文损坏或密钥不匹配时抛错，由调用方降级处理。
    static func decrypt(_ ciphertext: Data) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: ciphertext)
        return try AES.GCM.open(box, using: key())
    }

    /// 加密能力是否可用（Keychain 密钥可创建/读取）。不可用时采集降级为明文落盘。
    static var isAvailable: Bool {
        (try? key()) != nil
    }

    /// 删除当前命名空间的钥匙串条目（测试隔离用）。
    static func deleteKeyForTesting() {
        SecItemDelete(dpQuery(returnData: false) as CFDictionary)
    }
}

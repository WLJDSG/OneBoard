import OneBoardCore
import Foundation

/// 格式与执行方向分开建模，保留原有操作及协议兼容。
enum CryptoCategory: String, CaseIterable, Identifiable {
    case encoding = "编码", encryption = "加密", hash = "哈希", signature = "签名"
    var id: String { rawValue }
}

struct CryptoAlgorithm: Identifiable {
    let title: String
    let category: CryptoCategory
    let forward: CryptoOperation
    let backward: CryptoOperation?
    var id: CryptoOperation { forward }
    var forwardTitle: String { category == .encoding ? "编码" : category == .encryption ? "加密" : category == .signature ? "签名" : "计算" }
    var backwardTitle: String { category == .encoding ? "解码" : category == .encryption ? "解密" : "验签" }

    init(_ title: String, _ category: CryptoCategory, _ forward: CryptoOperation, _ backward: CryptoOperation? = nil) {
        self.title = title; self.category = category; self.forward = forward; self.backward = backward
    }

    static let all: [CryptoAlgorithm] = [
        .init("URL", .encoding, .urlEncode, .urlDecode),
        .init("Base64", .encoding, .base64Encode, .base64Decode),
        .init("Base64URL", .encoding, .base64URLEncode, .base64URLDecode),
        .init("Hex", .encoding, .hexEncode, .hexDecode),
        .init("Unicode", .encoding, .unicodeEncode, .unicodeDecode),
        .init("HTML", .encoding, .htmlEncode, .htmlDecode),
        .init("AES-GCM", .encryption, .aesEncrypt, .aesDecrypt),
        .init("AES-CBC", .encryption, .aesCBCEncrypt, .aesCBCDecrypt),
        .init("AES-CTR", .encryption, .aesCTREncrypt, .aesCTRDecrypt),
        .init("ChaCha20-Poly1305", .encryption, .chachaEncrypt, .chachaDecrypt),
        .init("SM4-CBC", .encryption, .sm4CBCEncrypt, .sm4CBCDecrypt),
        .init("SM4-CTR", .encryption, .sm4CTREncrypt, .sm4CTRDecrypt),
        .init("SM4-ECB", .encryption, .sm4ECBEncrypt, .sm4ECBDecrypt),
        .init("RSA-OAEP-SHA256", .encryption, .rsaEncrypt, .rsaDecrypt),
        .init("RSA-PKCS#1 v1.5", .encryption, .rsaPKCS1Encrypt, .rsaPKCS1Decrypt),
        .init("SM2", .encryption, .sm2Encrypt, .sm2Decrypt),
        .init("SHA-256", .hash, .sha256), .init("SHA-512", .hash, .sha512),
        .init("SHA-384", .hash, .sha384), .init("SHA-1", .hash, .sha1),
        .init("SM3", .hash, .sm3), .init("MD5", .hash, .md5),
        .init("HMAC-SHA256", .hash, .hmacSHA256), .init("HMAC-SHA512", .hash, .hmacSHA512),
        .init("HMAC-SHA1", .hash, .hmacSHA1), .init("HMAC-SM3", .hash, .hmacSM3),
        .init("SHA256withRSA", .signature, .rsaSign, .rsaVerify),
        .init("RSA-PSS-SHA256", .signature, .rsaPSSSign, .rsaPSSVerify),
        .init("SM2+SM3", .signature, .sm2Sign, .sm2Verify)
    ]

    static func containing(_ operation: CryptoOperation) -> CryptoAlgorithm {
        // 每个操作必须且只能归属一个算法，回归覆盖完整操作集合。
        all.first { $0.forward == operation || $0.backward == operation }!
    }

    var encodingHelp: String {
        switch forward {
        case .urlEncode: return "UTF-8 · URL 解码保留 +"
        case .htmlEncode: return "UTF-8 · 支持常见实体与数字实体"
        case .unicodeEncode: return "UTF-8 · Unicode 转义文本"
        case .base64URLEncode: return "UTF-8 · URL 安全的 Base64"
        case .hexEncode: return "UTF-8 · 十六进制文本"
        default: return "UTF-8 · Base64 文本"
        }
    }
}

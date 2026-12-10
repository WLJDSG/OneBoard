import OneBoardCore
import Foundation
import CryptoBridge

/// 国密与 RSA 交由静态链接的 OpenSSL EVP 执行，不启动 shell，不落盘密钥。
enum OpenSSLCrypto {
    private static func normalizedKey(_ text: String) -> String {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.hasPrefix("-----BEGIN") ? key : key.filter { !$0.isWhitespace }
    }

    private static func result(_ operation: (UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>, UnsafeMutablePointer<Int>) -> Int32) throws -> Data {
        var pointer: UnsafeMutablePointer<UInt8>?
        var count = 0
        let status = operation(&pointer, &count)
        defer { ob_free(pointer) }
        guard status == 1, let pointer else { throw TextToolError(message: "密码运算失败，请检查密钥、IV、密文格式及明文长度") }
        return Data(bytes: pointer, count: count)
    }

    static func digest(_ data: Data) throws -> Data {
        try data.withUnsafeBytes { input in
            try result { ob_sm3(input.bindMemory(to: UInt8.self).baseAddress, data.count, $0, $1) }
        }
    }

    static func cipher(_ data: Data, name: String, key: Data, iv: Data, decrypt: Bool, padding: Bool = true) throws -> Data {
        try data.withUnsafeBytes { input in
            try key.withUnsafeBytes { keyBytes in
                try iv.withUnsafeBytes { ivBytes in
                    try result { ob_cipher(name, keyBytes.bindMemory(to: UInt8.self).baseAddress, key.count,
                                           ivBytes.bindMemory(to: UInt8.self).baseAddress, iv.count,
                                           input.bindMemory(to: UInt8.self).baseAddress, data.count, decrypt ? 1 : 0, padding ? 1 : 0, $0, $1) }
                }
            }
        }
    }

    static func asymmetric(_ data: Data, pem: String, sm2: Bool, decrypt: Bool, pkcs1: Bool = false) throws -> Data {
        let key = normalizedKey(pem)
        return try data.withUnsafeBytes { input in
            try result { ob_asymmetric(sm2 ? 1 : 0, decrypt ? 1 : 0, pkcs1 ? 1 : 0, key, input.bindMemory(to: UInt8.self).baseAddress, data.count, $0, $1) }
        }
    }

    static func keypair(sm2: Bool, bits: Int = 2048) throws -> (privateKey: String, publicKey: String) {
        var privatePointer: UnsafeMutablePointer<CChar>?, publicPointer: UnsafeMutablePointer<CChar>?
        let status = ob_keypair(sm2 ? 1 : 0, Int32(bits), &privatePointer, &publicPointer)
        defer { ob_free(privatePointer); ob_free(publicPointer) }
        guard status == 1, let privatePointer, let publicPointer else { throw TextToolError(message: "生成密钥对失败") }
        return (String(cString: privatePointer), String(cString: publicPointer))
    }
    static func sign(_ data: Data, key: String, algorithm: String, sm2ID: String = "1234567812345678") throws -> Data {
        let key = normalizedKey(key)
        return try data.withUnsafeBytes { bytes in
            try result { ob_signature(algorithm, 0, key, sm2ID, bytes.bindMemory(to: UInt8.self).baseAddress, data.count, nil, 0, $0, $1) }
        }
    }

    static func verify(_ data: Data, signature: Data, key: String, algorithm: String, sm2ID: String = "1234567812345678") throws -> Bool {
        let key = normalizedKey(key)
        var output: UnsafeMutablePointer<UInt8>?, count = 0
        let status = data.withUnsafeBytes { bytes in
            signature.withUnsafeBytes { sig in
                ob_signature(algorithm, 1, key, sm2ID, bytes.bindMemory(to: UInt8.self).baseAddress, data.count,
                             sig.bindMemory(to: UInt8.self).baseAddress, signature.count, &output, &count)
            }
        }
        defer { ob_free(output) }
        guard status >= 0 else { throw TextToolError(message: "验签参数或公钥无效") }
        return status == 1
    }

    static func hmacSM3(_ data: Data, key: Data) throws -> Data {
        try data.withUnsafeBytes { bytes in
            try key.withUnsafeBytes { keyBytes in
                try result { ob_hmac_sm3(keyBytes.bindMemory(to: UInt8.self).baseAddress, key.count,
                                        bytes.bindMemory(to: UInt8.self).baseAddress, data.count, $0, $1) }
            }
        }
    }

}

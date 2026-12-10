import OneBoardCore
import Foundation
import CryptoKit

enum BinaryFormat: String, CaseIterable, Identifiable {
    case utf8 = "UTF-8", hex = "Hex", base64 = "Base64", base64URL = "Base64URL"
    var id: String { rawValue }
    func decode(_ text: String) throws -> Data {
        if self == .utf8 { return Data(text.utf8) }
        let raw = text.filter { !$0.isWhitespace }
        if self == .hex {
            guard raw.count % 2 == 0, raw.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { throw TextToolError(message: "Hex 必须为偶数位十六进制字符") }
            var data = Data(), index = raw.startIndex
            while index < raw.endIndex {
                let end = raw.index(index, offsetBy: 2)
                data.append(UInt8(raw[index..<end], radix: 16)!)
                index = end
            }
            return data
        }
        var value = raw
        if self == .base64URL {
            guard value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_=".contains($0)) }), value.count % 4 != 1 else { throw TextToolError(message: "Base64URL 无效") }
            value = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            value += String(repeating: "=", count: (4 - value.count % 4) % 4)
        }
        guard let data = Data(base64Encoded: value) else { throw TextToolError(message: "\(rawValue) 无效") }
        return data
    }
    func encode(_ data: Data) throws -> String {
        switch self {
        case .utf8:
            guard let text = String(data: data, encoding: .utf8) else { throw TextToolError(message: "结果不是 UTF-8 文本，请选择 Hex 或 Base64 输出") }
            return text
        case .hex: return data.map { String(format: "%02x", $0) }.joined()
        case .base64: return data.base64EncodedString()
        case .base64URL: return data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
    }
}

enum MD5Output: String, CaseIterable, Identifiable {
    case lower32 = "32 位小写", upper32 = "32 位大写"
    case lower16 = "16 位小写", upper16 = "16 位大写", all = "全部四种"
    var id: String { rawValue }
    func render(_ digest: Data) throws -> String {
        let full = try BinaryFormat.hex.encode(digest)
        let middle = String(full.dropFirst(8).prefix(16))
        switch self {
        case .lower32: return full
        case .upper32: return full.uppercased()
        case .lower16: return middle
        case .upper16: return middle.uppercased()
        case .all:
            return try [MD5Output.lower32, .upper32, .lower16, .upper16].map {
                L10n.tr($0.rawValue) + ": " + (try $0.render(digest))
            }.joined(separator: "\n")
        }
    }
}

struct CryptoOptions {
    var key = "", iv = "", signature = "", sm2ID = "1234567812345678"
    var inputFormat = BinaryFormat.utf8, outputFormat = BinaryFormat.base64
    var keyFormat = BinaryFormat.base64, ivFormat = BinaryFormat.base64, signatureFormat = BinaryFormat.base64
    var md5Output = MD5Output.lower32
    var uppercaseHex = false
    func encodeOutput(_ data: Data) throws -> String {
        let value = try outputFormat.encode(data)
        return outputFormat == .hex && uppercaseHex ? value.uppercased() : value
    }
    var padding = true
    var separateAEAD = false
    var tag = "", aad = ""
}

enum CryptoWorkbenchService {
    static func run(_ text: String, operation op: CryptoOperation, options o: CryptoOptions) throws -> String {
        try TextToolService.validate(text)
        for field in [o.key, o.iv, o.signature, o.tag, o.aad, o.sm2ID] { try TextToolService.validate(field) }
        if op.isEncoding { return try encode(text, operation: op) }
        let input = try o.inputFormat.decode(text)
        let result: Data
        if op.asymmetric {
            let key = o.key.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = key.hasPrefix("-----BEGIN") ? key : key.filter { !$0.isWhitespace }
            guard !normalized.isEmpty else { throw TextToolError(message: "请输入 PEM 或 DER Base64 密钥") }
            if (op.decrypts || op.signs) && normalized.hasPrefix("-----BEGIN") && normalized.contains("PUBLIC KEY-----") {
                throw TextToolError(message: op.signs ? "签名需要私钥，请从密钥记录中填入私钥" : "解密需要私钥，请从密钥记录中填入私钥")
            }
            if op.verifies {
                guard !o.signature.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw TextToolError(message: "请填写待验证签名，并选择对应的签名格式")
                }
                let valid = try OpenSSLCrypto.verify(input, signature: o.signatureFormat.decode(o.signature), key: normalized, algorithm: op.signatureAlgorithm, sm2ID: o.sm2ID)
                return valid ? "签名有效" : "签名无效：原文、签名或公钥不匹配"
            } else if op.signs {
                result = try OpenSSLCrypto.sign(input, key: normalized, algorithm: op.signatureAlgorithm, sm2ID: o.sm2ID)
            } else {
                result = try OpenSSLCrypto.asymmetric(input, pem: normalized, sm2: op.isSM2, decrypt: op.decrypts, pkcs1: op == .rsaPKCS1Encrypt || op == .rsaPKCS1Decrypt)
            }
        } else if op.isHash {
            switch op {
            case .md5: result = Data(Insecure.MD5.hash(data: input))
            case .sha1: result = Data(Insecure.SHA1.hash(data: input))
            case .sha256: result = Data(SHA256.hash(data: input))
            case .sha384: result = Data(SHA384.hash(data: input))
            case .sha512: result = Data(SHA512.hash(data: input))
            default: result = try OpenSSLCrypto.digest(input)
            }
        } else {
            let key = try o.keyFormat.decode(o.key)
            guard !key.isEmpty else { throw TextToolError(message: "密钥不能为空") }
            let symmetric = SymmetricKey(data: key)
            if op.rawValue.hasPrefix("HMAC") {
                switch op {
                case .hmacSHA1: result = Data(HMAC<Insecure.SHA1>.authenticationCode(for: input, using: symmetric))
                case .hmacSHA512: result = Data(HMAC<SHA512>.authenticationCode(for: input, using: symmetric))
                case .hmacSM3: result = try OpenSSLCrypto.hmacSM3(input, key: key)
                default: result = Data(HMAC<SHA256>.authenticationCode(for: input, using: symmetric))
                }
            } else if op.isAEAD {
                let aes = op == .aesEncrypt || op == .aesDecrypt
                guard aes ? [16, 24, 32].contains(key.count) : key.count == 32 else { throw TextToolError(message: "AES 需要 16/24/32 字节密钥；ChaCha20 需要 32 字节密钥") }
                let aad = Data(o.aad.utf8)
                let nonce = o.separateAEAD ? try o.ivFormat.decode(o.iv) : nil
                if let nonce, nonce.count != 12 { throw TextToolError(message: "Nonce 必须为 12 字节") }
                if op.decrypts {
                    let combined: Data
                    if let nonce {
                        let tag = try o.signatureFormat.decode(o.tag)
                        guard tag.count == 16 else { throw TextToolError(message: "认证标签必须为 16 字节") }
                        combined = nonce + input + tag
                    } else { combined = input }
                    do {
                        result = aes ? try AES.GCM.open(AES.GCM.SealedBox(combined: combined), using: symmetric, authenticating: aad)
                            : try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: combined), using: symmetric, authenticating: aad)
                    } catch { throw TextToolError(message: "认证解密失败：密钥、Nonce、AAD 或密文不匹配") }
                } else {
                    let ciphertext: Data, tag: Data, combined: Data
                    if aes {
                        let box = try AES.GCM.seal(input, using: symmetric, nonce: nonce.map { try AES.GCM.Nonce(data: $0) }, authenticating: aad)
                        ciphertext = box.ciphertext; tag = box.tag; combined = box.combined!
                    } else {
                        let box = try ChaChaPoly.seal(input, using: symmetric, nonce: nonce.map { try ChaChaPoly.Nonce(data: $0) }, authenticating: aad)
                        ciphertext = box.ciphertext; tag = box.tag; combined = box.combined
                    }
                    if o.separateAEAD {
                        return "密文（\(o.outputFormat.rawValue)）：\n\(try o.encodeOutput(ciphertext))\nTag（\(o.signatureFormat.rawValue)）：\n\(try o.signatureFormat.encode(tag))"
                    }
                    result = combined
                }
            } else {
                let aes = op.rawValue.hasPrefix("AES"), ctr = op.rawValue.contains("CTR")
                guard aes ? [16, 24, 32].contains(key.count) : key.count == 16 else { throw TextToolError(message: "AES 密钥需 16/24/32 字节；SM4 密钥需 16 字节") }
                let iv = op.needsIV ? try o.ivFormat.decode(o.iv) : Data()
                guard !op.needsIV || iv.count == 16 else { throw TextToolError(message: "IV 必须为 16 字节") }
                let mode = ctr ? "CTR" : op.needsIV ? "CBC" : "ECB"
                let name = aes ? "AES-\(key.count * 8)-\(mode)" : "SM4-\(mode)"
                result = try OpenSSLCrypto.cipher(input, name: name, key: key, iv: iv, decrypt: op.decrypts, padding: ctr ? false : o.padding)
            }
        }
        if op == .md5 && o.outputFormat == .hex { return try o.md5Output.render(result) }
        return try o.encodeOutput(result)
    }

    private static func encode(_ text: String, operation: CryptoOperation) throws -> String {
        switch operation {
        case .base64Encode: return try BinaryFormat.base64.encode(Data(text.utf8))
        case .base64Decode: return try BinaryFormat.utf8.encode(BinaryFormat.base64.decode(text))
        case .base64URLEncode: return try BinaryFormat.base64URL.encode(Data(text.utf8))
        case .base64URLDecode: return try BinaryFormat.utf8.encode(BinaryFormat.base64URL.decode(text))
        case .hexEncode: return try BinaryFormat.hex.encode(Data(text.utf8))
        case .hexDecode: return try BinaryFormat.utf8.encode(BinaryFormat.hex.decode(text))
        case .urlEncode: return text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""
        case .urlDecode:
            guard let value = text.removingPercentEncoding else { throw TextToolError(message: "URL 编码无效") }
            return value
        case .unicodeEncode:
            return text.utf16.map { String(format: "\\u%04x", $0) }.joined()
        case .unicodeDecode:
            // JSON 解码器处理代理对和转义；拒绝裸换行等非法 JSON 字符串。
            guard let data = ("\"" + text + "\"").data(using: .utf8), let value = try? JSONDecoder().decode(String.self, from: data) else { throw TextToolError(message: "Unicode Escape 无效，请输入如 \\u4f60\\u597d") }
            return value
        case .htmlEncode:
            return text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&#39;")
        case .htmlDecode:
            let regex = try NSRegularExpression(pattern: "&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos|nbsp);")
            let source = text as NSString
            var result = text
            let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00a0}"]
            for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)).reversed() {
                let entity = source.substring(with: match.range(at: 1))
                let scalar = entity.hasPrefix("#x") ? UInt32(entity.dropFirst(2), radix: 16) : entity.hasPrefix("#") ? UInt32(entity.dropFirst()) : nil
                let value = named[entity] ?? scalar.flatMap(UnicodeScalar.init).map(String.init)
                if let value, let range = Range(match.range, in: result) { result.replaceSubrange(range, with: value) }
            }
            return result
        default: throw TextToolError(message: "不支持的编码操作")
        }
    }
}

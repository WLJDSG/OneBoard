import OneBoardCore
import Foundation
import CryptoKit

enum JWTAlgorithm: String, CaseIterable, Identifiable {
    case hs256 = "HS256", hs384 = "HS384", hs512 = "HS512"
    case rs256 = "RS256", rs384 = "RS384", rs512 = "RS512", ps256 = "PS256", es256 = "ES256"
    var id: String { rawValue }
    var hmac: Bool { rawValue.hasPrefix("HS") }
}

enum JWTMode: String, CaseIterable, Identifiable {
    case decode = "只解码", verify = "验证签名", generate = "生成 JWT"
    var id: String { rawValue }
    var actionTitle: String {
        switch self {
        case .decode: return "解码 JWT"
        case .verify: return "验证 JWT"
        case .generate: return "生成 JWT"
        }
    }
}

enum JWTService {
    /// 保留 Payload 原始 JSON 数值和文本；算法及类型由受控 Header 生成。
    static func generate(_ payload: String, algorithm: JWTAlgorithm, key: String,
                         keyFormat: BinaryFormat = .utf8) throws -> String {
        try TextToolService.validate(payload)
        try TextToolService.validate(key)
        let data = Data(payload.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        guard let object = try? JSONSerialization.jsonObject(with: data), object is [String: Any] else {
            throw TextToolError(message: "Payload 必须为 JSON 对象，例如 {\"sub\":\"123\"}")
        }
        let header = Data("{\"alg\":\"\(algorithm.rawValue)\",\"typ\":\"JWT\"}".utf8)
        let input = try BinaryFormat.base64URL.encode(header) + "." + BinaryFormat.base64URL.encode(data)
        let bytes = Data(input.utf8)
        let signature: Data
        if algorithm.hmac {
            guard !key.contains("-----BEGIN") else { throw TextToolError(message: "HMAC 需要共享密钥，不能使用 PEM 密钥") }
            let keyBytes = try keyFormat.decode(key)
            guard !keyBytes.isEmpty else { throw TextToolError(message: "请输入共享密钥") }
            let symmetric = SymmetricKey(data: keyBytes)
            switch algorithm {
            case .hs384: signature = Data(HMAC<SHA384>.authenticationCode(for: bytes, using: symmetric))
            case .hs512: signature = Data(HMAC<SHA512>.authenticationCode(for: bytes, using: symmetric))
            default: signature = Data(HMAC<SHA256>.authenticationCode(for: bytes, using: symmetric))
            }
        } else {
            let normalized = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty else { throw TextToolError(message: "请输入签名私钥（PEM 或 DER Base64）") }
            let signed = try OpenSSLCrypto.sign(bytes, key: normalized, algorithm: algorithm.rawValue)
            // JWS 使用固定 64 字节 R || S，OpenSSL 签名返回 ASN.1 DER。
            signature = algorithm == .es256 ? try P256.Signing.ECDSASignature(derRepresentation: signed).rawRepresentation : signed
        }
        return input + "." + (try BinaryFormat.base64URL.encode(signature))
    }

    static func inspect(_ token: String, verify: Bool, expected: JWTAlgorithm, key: String,
                        keyFormat: BinaryFormat = .utf8, now: Date = Date()) throws -> String {
        try TextToolService.validate(token)
        let parts = token.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 else { throw TextToolError(message: "请输入三段式 JWT（JWS）；不支持五段式 JWE") }
        func object(_ part: String) throws -> (Data, [String: Any]) {
            guard !part.isEmpty, !part.contains("="), !part.contains(where: { $0.isWhitespace }) else { throw TextToolError(message: "JWT 段格式无效") }
            let data = try BinaryFormat.base64URL.decode(part)
            guard try BinaryFormat.base64URL.encode(data) == part,
                  let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw TextToolError(message: "JWT Header/Payload 必须为 JSON 对象") }
            return (data, object)
        }
        let (headerData, header) = try object(parts[0]), (payloadData, payload) = try object(parts[1])
        guard let algorithm = header["alg"] as? String else { throw TextToolError(message: "Header 缺少 alg") }
        var status = "未验签：内容仅为解码，不能证明可信"
        if verify {
            guard algorithm == expected.rawValue else { throw TextToolError(message: "算法不匹配：Token 为 \(algorithm)，预期为 \(expected.rawValue)") }
            guard header["crit"] == nil, header["b64"] == nil else { throw TextToolError(message: "暂不支持带 crit / b64 扩展的 JWT") }
            guard !parts[2].isEmpty, !parts[2].contains("="), !parts[2].contains(where: { $0.isWhitespace }) else { throw TextToolError(message: "JWT 签名段无效") }
            let signature = try BinaryFormat.base64URL.decode(parts[2])
            guard try BinaryFormat.base64URL.encode(signature) == parts[2] else { throw TextToolError(message: "JWT 签名编码无效") }
            let input = Data((parts[0] + "." + parts[1]).utf8)
            let valid: Bool
            if expected.hmac {
                guard !key.contains("-----BEGIN") else { throw TextToolError(message: "HMAC 需要共享密钥，不能使用 PEM 公钥") }
                let bytes = try keyFormat.decode(key)
                guard !bytes.isEmpty else { throw TextToolError(message: "请输入共享密钥") }
                let symmetric = SymmetricKey(data: bytes)
                switch expected {
                case .hs384: valid = HMAC<SHA384>.isValidAuthenticationCode(signature, authenticating: input, using: symmetric)
                case .hs512: valid = HMAC<SHA512>.isValidAuthenticationCode(signature, authenticating: input, using: symmetric)
                default: valid = HMAC<SHA256>.isValidAuthenticationCode(signature, authenticating: input, using: symmetric)
                }
            } else {
                valid = try OpenSSLCrypto.verify(input, signature: signature, key: key.trimmingCharacters(in: .whitespacesAndNewlines), algorithm: expected.rawValue)
            }
            status = valid ? "签名有效（仅校验签名；不代表业务授权有效）" : "签名无效"
        }
        var dates: [String] = []
        for claim in ["iat", "nbf", "exp"] {
            guard let value = payload[claim] else { continue }
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite,
                  number.doubleValue >= -62_135_596_800, number.doubleValue <= 253_402_300_799 else {
                dates.append("\(claim)：无效 NumericDate"); continue
            }
            let date = Date(timeIntervalSince1970: number.doubleValue)
            let label = claim == "exp" ? (now >= date ? "已过期" : "未过期") : claim == "nbf" ? (now < date ? "尚未生效" : "已到生效时间") : "签发时间"
            dates.append("\(claim)：\(ISO8601DateFormatter().string(from: date)) · \(label)")
        }
        return "\(status)\n算法：\(algorithm)\n\(dates.joined(separator: "\n"))\n未校验 issuer / audience / 业务权限。\n\nHeader\n\(try TextToolService.formatJSON(String(decoding: headerData, as: UTF8.self)))\n\nPayload\n\(try TextToolService.formatJSON(String(decoding: payloadData, as: UTF8.self)))"
    }
}

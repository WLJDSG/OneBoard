@testable import OneBoardTextTools
import XCTest
import CryptoKit
import GRDB
@testable import OneBoardKit
@testable import OneBoardPersistence

final class TextToolServiceTests: XCTestCase {
    func testJSONPreservesLargeNumbersEscapesAndKeyOrder() throws {
        let source = #"{"z":123456789012345678901234567890,"s":"a\\b\"c","a":[true,null,{}]}"#
        let formatted = try TextToolService.formatJSON(source)
        XCTAssertTrue(formatted.contains("123456789012345678901234567890"))
        XCTAssertEqual(try TextToolService.formatJSON(formatted, compact: true), source)
        XCTAssertEqual(try TextToolService.formatJSON(" 42 "), "42")
        XCTAssertThrowsError(try TextToolService.formatJSON("{broken}"))
    }

    func testJSONAutoUnescapeAndErrorDiagnostics() throws {
        XCTAssertEqual(try TextToolService.formatJSON(#""{\"a\":1,\"b\":2}""#, compact: true), #"{"a":1,"b":2}"#)
        XCTAssertEqual(try TextToolService.formatJSON(#"{\"a\":1,\"msg\":\"ok\"}"#, compact: true), #"{"a":1,"msg":"ok"}"#)
        XCTAssertEqual(try TextToolService.formatJSON(#""hello""#, compact: false), #""hello""#)

        XCTAssertThrowsError(try TextToolService.formatJSON("{\n  \"a\" 1\n}")) { error in
            let msg = error.localizedDescription
            XCTAssertTrue(msg.contains("第 2 行"))
            XCTAssertTrue(msg.contains("冒号"))
        }

        let escapedBroken = #"{\"poolType\":\"03\",\"depositAmount\":\"500000\",\"lowConsumption\":\"29800\",\"agreementPeriod\":\"240\",\"returnDesc\":\"按月还返金额0元\",\"marketingPolicy\":\"19"031709\"}"#
        XCTAssertThrowsError(try TextToolService.formatJSON(escapedBroken)) { error in
            let toolErr = error as? TextToolError
            XCTAssertNotNil(toolErr?.highlightRange)
            XCTAssertTrue(error.localizedDescription.contains("已自动去转义"))
            XCTAssertFalse(error.localizedDescription.contains("第 2 列"))
            if let range = toolErr?.highlightRange {
                let highlighted = (escapedBroken as NSString).substring(with: range)
                XCTAssertTrue(highlighted.contains("\"031709"), "unexpected highlight: \(highlighted)")
            }
        }
    }

    func testXMLFormatAutoUnescapeAndErrorDiagnostics() throws {
        let raw = #"<root id="1"><item>hello</item><empty/><mixed>Hi <b>world</b>!</mixed></root>"#
        let pretty = try TextToolService.formatXML(raw)
        XCTAssertTrue(pretty.contains("  <item>hello</item>"))
        XCTAssertTrue(pretty.contains("  <empty/>"))
        XCTAssertTrue(pretty.contains("  <mixed>Hi <b>world</b>!</mixed>"))
        XCTAssertEqual(try TextToolService.formatXML(pretty, compact: true), raw)

        XCTAssertEqual(try TextToolService.formatXML(#""<root><a id=\"1\">ok</a></root>""#, compact: true), #"<root><a id="1">ok</a></root>"#)
        XCTAssertEqual(try TextToolService.formatXML("&lt;root&gt;&lt;x&gt;a &amp;amp; b&lt;/x&gt;&lt;/root&gt;", compact: true), "<root><x>a &amp; b</x></root>")

        XCTAssertThrowsError(try TextToolService.formatXML("<root>\n  <a>text</b>\n</root>")) { error in
            let msg = error.localizedDescription
            XCTAssertTrue(msg.contains("第 2 行"))
            XCTAssertTrue(msg.contains("标签不匹配"))
        }
        XCTAssertThrowsError(try TextToolService.formatXML("<root>\n  <open>")) { error in
            let msg = error.localizedDescription
            XCTAssertTrue(msg.contains("第 2 行"))
            XCTAssertTrue(msg.contains("未闭合"))
        }

        let unclosedWithAncestor = #"<?xml version=\"1.0\" encoding=\"GBK\"?><operation_in><operator_id>9991558operator_id><verify_code>123</verify_code></operation_in>"#
        XCTAssertThrowsError(try TextToolService.formatXML(unclosedWithAncestor)) { error in
            let toolErr = error as? TextToolError
            let msg = error.localizedDescription
            XCTAssertTrue(msg.contains("未闭合"), "unexpected message: \(msg)")
            XCTAssertTrue(msg.contains("<operator_id>"), "unexpected message: \(msg)")
            if let range = toolErr?.highlightRange {
                let highlighted = (unclosedWithAncestor as NSString).substring(with: range)
                XCTAssertEqual(highlighted, "<operator_id>", "unexpected highlight: \(highlighted)")
            } else {
                XCTFail("Expected highlightRange for unclosed tag")
            }
        }
    }

    func testTimestampUnitsEpochNegativeAndInvalidDate() throws {
        let zone = TimeZone(secondsFromGMT: 0)!
        XCTAssertTrue(try TextToolService.convertTimestamp("0", unit: .seconds, timeZone: zone).contains("1970-01-01"))
        XCTAssertEqual(try TextToolService.convertTimestamp("1000", unit: .milliseconds, timeZone: zone),
                       try TextToolService.convertTimestamp("1", unit: .seconds, timeZone: zone))
        XCTAssertTrue(try TextToolService.convertTimestamp("-1", unit: .seconds, timeZone: zone).contains("1969-12-31"))
        XCTAssertTrue(try TextToolService.convertTimestamp("2026-09-08T08:00:00+08:00", unit: .seconds, timeZone: zone).contains("2026-09-08 00:00:00（UTC+00:00）"))
        XCTAssertThrowsError(try TextToolService.convertTimestamp("2026-02-30 00:00:00", unit: .seconds, timeZone: zone))
        XCTAssertThrowsError(try TextToolService.convertTimestamp("1e100", unit: .seconds, timeZone: zone))
    }

    func testTimestampShowsLocalAndUTCWithoutAmbiguousGMTLabel() throws {
        let result = try TextToolService.convertTimestamp("1788878935", unit: .seconds,
            timeZone: TimeZone(secondsFromGMT: 0)!, localTimeZone: TimeZone(identifier: "Asia/Shanghai")!)
        XCTAssertEqual(result, """
        本地时间：2026-09-08 22:48:55（UTC+08:00）
        UTC 时间：2026-09-08 14:48:55（UTC+00:00）
        秒时间戳：1788878935
        毫秒时间戳：1788878935000
        """)
    }

    func testTimestampKeepsNonzeroMillisecondsAndFractionalTimeZone() throws {
        let result = try TextToolService.convertTimestamp("1788878935123", unit: .milliseconds,
            timeZone: TimeZone(secondsFromGMT: 0)!, localTimeZone: TimeZone(secondsFromGMT: 20700)!)
        XCTAssertTrue(result.contains("2026-09-08 20:33:55.123（UTC+05:45）"))
        XCTAssertTrue(result.contains("UTC 时间：2026-09-08 14:48:55.123（UTC+00:00）"))
        XCTAssertTrue(result.contains("秒时间戳：1788878935.123"))

    }

    func testEncodingUnicodeRoundTripsAndMalformedInput() throws {
        let source = "你好😀 &<>\"' +/\n"
        for pair: (CryptoOperation, CryptoOperation) in [(.base64Encode, .base64Decode), (.base64URLEncode, .base64URLDecode), (.hexEncode, .hexDecode), (.urlEncode, .urlDecode), (.unicodeEncode, .unicodeDecode), (.htmlEncode, .htmlDecode)] {
            let encoded = try TextToolService.crypt(source, operation: pair.0)
            XCTAssertEqual(try TextToolService.crypt(encoded, operation: pair.1), source)
        }
        XCTAssertThrowsError(try BinaryFormat.hex.decode("0xz"))
        XCTAssertThrowsError(try BinaryFormat.hex.decode("a"))
        XCTAssertThrowsError(try BinaryFormat.base64.decode("@@@"))
        XCTAssertThrowsError(try TextToolService.crypt("%xx", operation: .urlDecode))
        XCTAssertEqual(try TextToolService.crypt("&amp;lt;", operation: .htmlDecode), "&lt;")
    }

    func testHashKnownVectors() throws {
        XCTAssertEqual(try TextToolService.crypt("abc", operation: .sm3), "66c7f0f462eeedd9d1f2d46bdc10e4e24167c4875cf2f7a2297da02b8f4ba8e0")
        XCTAssertEqual(try TextToolService.crypt("abc", operation: .sha256), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(try TextToolService.crypt("abc", operation: .md5), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(try TextToolService.crypt("abc", operation: .sha1), "a9993e364706816aba3e25717850c26c9cd0d89d")
    }

    func testAESAndSM4PublishedBlockVectors() throws {
        var options = CryptoOptions()
        options.inputFormat = .hex; options.outputFormat = .hex; options.keyFormat = .hex; options.ivFormat = .hex; options.padding = false
        options.key = "2b7e151628aed2a6abf7158809cf4f3c"
        options.iv = "000102030405060708090a0b0c0d0e0f"
        let plain = "6bc1bee22e409f96e93d7e117393172a"
        XCTAssertEqual(try CryptoWorkbenchService.run(plain, operation: .aesCBCEncrypt, options: options), "7649abac8119b246cee98e9b12e9197d")
        options.iv = "f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff"
        XCTAssertEqual(try CryptoWorkbenchService.run(plain, operation: .aesCTREncrypt, options: options), "874d6191b620e3261bef6864990db6ce")
        options.key = "0123456789abcdeffedcba9876543210"
        XCTAssertEqual(try CryptoWorkbenchService.run(options.key, operation: .sm4ECBEncrypt, options: options), "681edf34d206965e86b3e94f536e4246")
    }

    func testAEADRoundTripTamperingAndRandomNonces() throws {
        let key = TextToolService.generateKey()
        for pair: (CryptoOperation, CryptoOperation) in [(.aesEncrypt, .aesDecrypt), (.chachaEncrypt, .chachaDecrypt)] {
            let first = try TextToolService.crypt("你好", operation: pair.0, key: key)
            let second = try TextToolService.crypt("你好", operation: pair.0, key: key)
            XCTAssertNotEqual(first, second)
            XCTAssertEqual(try TextToolService.crypt(first, operation: pair.1, key: key), "你好")
            var altered = try BinaryFormat.base64.decode(first)
            altered[altered.count - 1] ^= 1
            XCTAssertThrowsError(try TextToolService.crypt(altered.base64EncodedString(), operation: pair.1, key: key))
            XCTAssertThrowsError(try TextToolService.crypt(first, operation: pair.1, key: TextToolService.generateKey()))
        }
    }

    func testAESGCMSeparateFieldsMatchNISTVectorAndAuthenticateAAD() throws {
        var options = CryptoOptions()
        options.separateAEAD = true
        options.keyFormat = .hex; options.ivFormat = .hex; options.inputFormat = .hex
        options.outputFormat = .hex; options.signatureFormat = .hex
        options.key = String(repeating: "00", count: 16)
        options.iv = String(repeating: "00", count: 12)
        let encrypted = try CryptoWorkbenchService.run(String(repeating: "00", count: 16), operation: .aesEncrypt, options: options)
        XCTAssertTrue(encrypted.contains("0388dace60b6a392f328c2b971b2fe78"))
        XCTAssertTrue(encrypted.contains("ab6e47d42cec13bdf53a67b21257bddf"))
        options.tag = "ab6e47d42cec13bdf53a67b21257bddf"
        XCTAssertEqual(try CryptoWorkbenchService.run("0388dace60b6a392f328c2b971b2fe78", operation: .aesDecrypt, options: options), String(repeating: "00", count: 16))
        options.aad = "changed"
        XCTAssertThrowsError(try CryptoWorkbenchService.run("0388dace60b6a392f328c2b971b2fe78", operation: .aesDecrypt, options: options))
    }

    func testAllSymmetricModesAndBinaryData() throws {
        for pair: (CryptoOperation, CryptoOperation) in [(.aesCBCEncrypt, .aesCBCDecrypt), (.aesCTREncrypt, .aesCTRDecrypt), (.sm4CBCEncrypt, .sm4CBCDecrypt), (.sm4ECBEncrypt, .sm4ECBDecrypt), (.sm4CTREncrypt, .sm4CTRDecrypt)] {
            var options = CryptoOptions()
            options.key = TextToolService.generateKey(bytes: pair.0.rawValue.hasPrefix("SM4") ? 16 : 32)
            options.iv = TextToolService.generateIV()
            options.inputFormat = .hex; options.outputFormat = .hex
            let source = "00fffe12a3"
            let encrypted = try CryptoWorkbenchService.run(source, operation: pair.0, options: options)
            XCTAssertEqual(try CryptoWorkbenchService.run(encrypted, operation: pair.1, options: options), source)
        }
    }

    func testRSAAndSM2EncryptionSignaturesAndWrongMessage() throws {
        for sm2 in [false, true] {
            let keys = try OpenSSLCrypto.keypair(sm2: sm2)
            let message = Data("OneBoard 联调".utf8)
            let cipher = try OpenSSLCrypto.asymmetric(message, pem: keys.publicKey, sm2: sm2, decrypt: false)
            XCTAssertEqual(try OpenSSLCrypto.asymmetric(cipher, pem: keys.privateKey, sm2: sm2, decrypt: true), message)
            for algorithm in sm2 ? ["SM2"] : ["RS256", "PS256"] {
                let signature = try OpenSSLCrypto.sign(message, key: keys.privateKey, algorithm: algorithm)
                XCTAssertTrue(try OpenSSLCrypto.verify(message, signature: signature, key: keys.publicKey, algorithm: algorithm))
                XCTAssertFalse(try OpenSSLCrypto.verify(Data("wrong".utf8), signature: signature, key: keys.publicKey, algorithm: algorithm))
                if sm2 { XCTAssertFalse(try OpenSSLCrypto.verify(message, signature: signature, key: keys.publicKey, algorithm: algorithm, sm2ID: "different")) }
            }
            if !sm2 {
                let cipher = try OpenSSLCrypto.asymmetric(message, pem: keys.publicKey, sm2: false, decrypt: false, pkcs1: true)
                XCTAssertEqual(try OpenSSLCrypto.asymmetric(cipher, pem: keys.privateKey, sm2: false, decrypt: true, pkcs1: true), message)
                XCTAssertThrowsError(try OpenSSLCrypto.asymmetric(Data(repeating: 65, count: 191), pem: keys.publicKey, sm2: false, decrypt: false))
                let derBase64 = keys.publicKey.split(separator: "\n").filter { !$0.hasPrefix("---") }.joined()
                XCTAssertFalse(try OpenSSLCrypto.asymmetric(message, pem: derBase64, sm2: false, decrypt: false).isEmpty)
            }
        }
    }

    func testHMACRFC4231Vector() throws {
        var options = CryptoOptions()
        options.keyFormat = .hex; options.key = String(repeating: "0b", count: 20); options.outputFormat = .hex
        XCTAssertEqual(try CryptoWorkbenchService.run("Hi There", operation: .hmacSHA256, options: options),
                       "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7")
    }

    func testIPEnumerationIncludesLoopbackAndHasNoDuplicates() throws {
        let addresses = try LocalIPService.addresses()
        XCTAssertTrue(addresses.contains { $0.interface == "lo0" && $0.address == "127.0.0.1" })
        XCTAssertEqual(Set(addresses.map(\.id)).count, addresses.count)
    }
}

final class ClipboardHistoryTests: XCTestCase {
    /// 与 v14_clipboard_ocr_text 迁移保持一致的测试库结构。
    private func makeClipboardQueue() throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        try queue.write { db in
            try V1_CreateClipboardTable.migrate(db)
            try db.alter(table: "clipboard_history") { table in
                table.add(column: "ocrText", .text)
                table.add(column: "ocrStatus", .integer).notNull().defaults(to: 0)
            }
        }
        return queue
    }

    func testFavoritesSurviveRetentionAndHaveIndependentSearch() async throws {
        let queue = try makeClipboardQueue()
        let repository = ClipboardRepository(dbManager: DatabaseManager(queue: queue))
        let old = Date(timeIntervalSince1970: 0)
        _ = try await repository.insert(ClipboardEntry(contentType: "text", plainText: "收藏 SQL", data: Data(), isPinned: true, createdAt: old))
        _ = try await repository.insert(ClipboardEntry(contentType: "text", plainText: "普通 SQL", data: Data(), createdAt: old))
        _ = try await repository.deleteOlderThan(days: 1)
        _ = try await repository.clearAll()
        let favorites = try await repository.fetchFavorites(query: "SQL")
        XCTAssertEqual(favorites.count, 1)
        XCTAssertEqual(favorites.first?.plainText, "收藏 SQL")
        let id = try XCTUnwrap(favorites.first?.id)
        try await repository.togglePin(id: id)
        let after = try await repository.fetchFavorites()
        XCTAssertTrue(after.isEmpty)
    }

    func testFetchAllAndSearchSortByRecencyWithoutPinningFavoritesToTop() async throws {
        let queue = try makeClipboardQueue()
        let repository = ClipboardRepository(dbManager: DatabaseManager(queue: queue))
        let earlier = Date(timeIntervalSince1970: 1_800_000_000)
        let latest = Date(timeIntervalSince1970: 1_800_001_000)

        _ = try await repository.insert(ClipboardEntry(contentType: "text", plainText: "item older pinned", data: Data(), isPinned: true, createdAt: earlier))
        _ = try await repository.insert(ClipboardEntry(contentType: "text", plainText: "item newest normal", data: Data(), isPinned: false, createdAt: latest))

        let all = try await repository.fetchAll()
        XCTAssertEqual(all.map(\.plainText), ["item newest normal", "item older pinned"])

        let searched = try await repository.search(query: "item")
        XCTAssertEqual(searched.map(\.plainText), ["item newest normal", "item older pinned"])

        let favorites = try await repository.fetchFavorites()
        XCTAssertEqual(favorites.map(\.plainText), ["item older pinned"])
    }
}

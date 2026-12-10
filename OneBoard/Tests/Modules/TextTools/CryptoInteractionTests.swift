@testable import OneBoardTextTools
import XCTest
import Combine
import SwiftUI
@testable import OneBoardKit

final class CryptoInteractionTests: XCTestCase {
    func testMD5OutputVariantsUseKnownDigestAndDecodedInput() throws {
        var options = CryptoOptions()
        options.outputFormat = .hex
        let expected: [MD5Output: String] = [
            .lower32: "900150983cd24fb0d6963f7d28e17f72",
            .upper32: "900150983CD24FB0D6963F7D28E17F72",
            .lower16: "3cd24fb0d6963f7d", .upper16: "3CD24FB0D6963F7D"
        ]
        for (variant, value) in expected {
            options.md5Output = variant
            XCTAssertEqual(try CryptoWorkbenchService.run("abc", operation: .md5, options: options), value)
        }
        options.md5Output = .all
        options.inputFormat = .hex
        let all = try CryptoWorkbenchService.run("616263", operation: .md5, options: options)
        XCTAssertEqual(all.components(separatedBy: "\n").count, 4)
        for value in expected.values { XCTAssertTrue(all.contains(value)) }
        options.outputFormat = .base64
        XCTAssertEqual(try CryptoWorkbenchService.run("616263", operation: .md5, options: options), "kAFQmDzST7DWlj99KOF/cg==")
    }

    func testHexCaseChangesRepresentationWithoutTruncatingOtherAlgorithms() throws {
        for operation: CryptoOperation in [.sha1, .sha256, .sha512, .sm3, .hmacSHA256, .aesCBCEncrypt] {
            var options = CryptoOptions()
            options.outputFormat = .hex
            options.keyFormat = .utf8; options.key = "1234567890123456"
            options.ivFormat = .utf8; options.iv = "1234567890123456"
            let lower = try CryptoWorkbenchService.run("abc", operation: operation, options: options)
            options.uppercaseHex = true
            let upper = try CryptoWorkbenchService.run("abc", operation: operation, options: options)
            XCTAssertEqual(upper, lower.uppercased())
            XCTAssertEqual(try BinaryFormat.hex.decode(lower), try BinaryFormat.hex.decode(upper))
            XCTAssertEqual(upper.count, lower.count)
        }
    }

    func testEveryOperationBelongsToExactlyOneAlgorithm() {
        let operations = CryptoAlgorithm.all.map { $0.forward } + CryptoAlgorithm.all.compactMap { $0.backward }
        XCTAssertEqual(Set(operations), Set(CryptoOperation.allCases))
        XCTAssertEqual(operations.count, CryptoOperation.allCases.count)
    }

    @MainActor
    func testDirectDecodeAndReverseUseTheResult() async {
        let model = TextToolsViewModel(tool: .crypto, input: "hello%2Bworld")
        model.cryptoOperation = .urlEncode
        let decoded = expectation(description: "direct decode")
        var subscription = model.$output.filter { $0 == "hello+world" }.sink { _ in decoded.fulfill() }
        model.runCrypto(.urlDecode)
        await fulfillment(of: [decoded], timeout: 5)
        subscription.cancel()
        XCTAssertEqual(model.input, "hello%2Bworld")
        XCTAssertEqual(model.cryptoOperation, .urlDecode)
        let encoded = expectation(description: "reverse")
        subscription = model.$output.filter { $0 == "hello%2Bworld" }.sink { _ in encoded.fulfill() }
        model.reverseEncoding()
        await fulfillment(of: [encoded], timeout: 5)
        subscription.cancel()
        XCTAssertEqual(model.input, "hello+world")
        XCTAssertEqual(model.cryptoOperation, .urlEncode)
    }

    @MainActor
    func testEncryptionButtonsPreservePlaintextAndCiphertextFormats() async throws {
        let model = TextToolsViewModel(tool: .crypto, input: "hello")
        model.cryptoOperation = .aesEncrypt
        model.key = Data(repeating: 7, count: 32).base64EncodedString()
        model.cryptoOptions.outputFormat = .hex
        let encrypted = expectation(description: "encrypt")
        var subscription = model.$output.filter { !$0.isEmpty }.sink { _ in encrypted.fulfill() }
        model.runCrypto(.aesEncrypt)
        await fulfillment(of: [encrypted], timeout: 5)
        subscription.cancel()
        let ciphertext = model.output
        XCTAssertFalse(ciphertext.isEmpty)
        model.input = ciphertext
        let decrypted = expectation(description: "decrypt")
        subscription = model.$output.filter { $0 == "hello" }.sink { _ in decrypted.fulfill() }
        model.runCrypto(.aesDecrypt)
        await fulfillment(of: [decrypted], timeout: 5)
        subscription.cancel()
        XCTAssertEqual(model.cryptoOptions.inputFormat, .hex)
        XCTAssertEqual(model.cryptoOptions.outputFormat, .utf8)
        XCTAssertFalse(model.canReverseEncoding)
    }

    @MainActor
    func testEncodingToolbarHeightDoesNotChangeWhileProcessing() {
        for width in stride(from: 560, through: 800, by: 20) {
            let model = TextToolsViewModel(tool: .crypto, input: "hello")
            let idle = NSHostingView(rootView: CryptoOptionsView(model: model).frame(width: CGFloat(width)).fixedSize(horizontal: false, vertical: true))
            let idleHeight = idle.fittingSize.height
            model.busy = true
            let running = NSHostingView(rootView: CryptoOptionsView(model: model).frame(width: CGFloat(width)).fixedSize(horizontal: false, vertical: true))
            XCTAssertEqual(idleHeight, running.fittingSize.height, accuracy: 0.5, "执行中工具条不能换行跳动，宽度 \(width)")
        }
    }

    @MainActor
    func testRepeatedEncodingDoesNotPublishAnEmptyResultBetweenResults() async {
        let model = TextToolsViewModel(tool: .crypto, input: "hello%20world")
        model.output = "previous result"
        var observed: [String] = []
        let ready = expectation(description: "replacement result")
        let subscription = model.$output.sink { value in
            observed.append(value)
            if value == "hello world" { ready.fulfill() }
        }
        model.runCrypto(.urlDecode)
        await fulfillment(of: [ready], timeout: 5)
        subscription.cancel()
        XCTAssertFalse(observed.contains(""), "执行方向切换不能先把结果区切回空白占位视图")
    }

    @MainActor
    func testSameActionPreservesCustomFormatsAndInvalidInputFails() async {
        let model = TextToolsViewModel(tool: .crypto, input: "%ZZ")
        model.cryptoOperation = .urlDecode
        model.cryptoOptions.outputFormat = .hex
        model.output = "previous result"
        let failed = expectation(description: "invalid encoding")
        let subscription = model.$error.compactMap { $0 }.sink { _ in failed.fulfill() }
        model.runCrypto(.urlDecode)
        await fulfillment(of: [failed], timeout: 5)
        subscription.cancel()
        XCTAssertEqual(model.cryptoOptions.outputFormat, .hex)
        XCTAssertTrue(model.output.isEmpty)
        XCTAssertFalse(model.canReverseEncoding)
    }
}

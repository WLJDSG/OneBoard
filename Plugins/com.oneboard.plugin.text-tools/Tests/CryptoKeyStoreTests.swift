@testable import OneBoardTextTools
import GRDB
import XCTest
@testable import OneBoardKit

final class CryptoKeyStoreTests: XCTestCase {
    private func makeStore() throws -> CryptoKeyStore {
        let queue = try DatabaseQueue()
        try queue.write { try CryptoKeyStore.migrate($0) }
        return CryptoKeyStore(queueProvider: { queue })
    }

    func testRetentionRenameAndDeletePreserveOtherKeys() async throws {
        let store = try makeStore()
        for i in 0..<5 {
            try await store.save(SavedCryptoKey(id: "\(i)", name: "Key \(i)", algorithm: "AES-GCM", privateKey: "key-\(i)", createdAt: Date(timeIntervalSince1970: Double(i))), limit: 3)
        }
        var records = try await store.all()
        XCTAssertEqual(records.map(\.id), ["4", "3", "2"])
        var renamed = records[1]
        renamed.name = "Renamed"
        try await store.save(renamed, limit: 3)
        records = try await store.all()
        XCTAssertEqual(records[1].privateKey, "key-3")
        XCTAssertEqual(records[1].name, "Renamed")
        try await store.delete("3")
        let remaining = try await store.all()
        XCTAssertEqual(remaining.map(\.id), ["4", "2"])
        try await store.applyLimit(1)
        let limited = try await store.all()
        XCTAssertEqual(limited.map(\.id), ["4"])
    }

    func testDisabledRecordingPreservesExistingRecordsAndRejectsKeyOverwrite() async throws {
        let store = try makeStore()
        let original = SavedCryptoKey(id: "one", name: "RSA", algorithm: "RSA · 2048", publicKey: "public", privateKey: "private")
        try await store.save(original)
        var changed = original
        changed.privateKey = "wrong"
        do { try await store.save(changed); XCTFail("不能覆盖原密钥") } catch {}
        try await store.applyLimit(0)
        changed.id = "two"
        try await store.save(changed, limit: 0)
        let records = try await store.all()
        XCTAssertEqual(records.map(\.privateKey), [original.privateKey])
        XCTAssertEqual(records.map(\.publicKey), [original.publicKey])
        XCTAssertEqual(records.map(\.id), [original.id])
    }

    @MainActor
    func testGeneratedSymmetricKeyCanBeReusedForRoundTrip() async throws {
        let store = try makeStore()
        let model = TextToolsViewModel(tool: .crypto, input: "OneBoard test", keyStore: store, keyHistoryLimit: { 100 })
        model.cryptoOperation = .aesEncrypt
        model.key = "keep until applied"
        model.generateSymmetricKey(bytes: 32)
        for _ in 0..<100 where model.busy { try await Task.sleep(nanoseconds: 10_000_000) }
        let record = try XCTUnwrap(model.generatedKeyRecord)
        XCTAssertEqual(model.key, "keep until applied")
        XCTAssertTrue(model.generatedKeyWasSaved)
        let stored = try await store.all()
        XCTAssertEqual(stored.map(\.privateKey), [record.privateKey])
        XCTAssertEqual(stored.map(\.id), [record.id])
        model.applySavedKey(record, value: record.privateKey)
        XCTAssertEqual(model.cryptoOptions.keyFormat, .base64)
        var options = model.cryptoOptions
        options.key = model.key
        let ciphertext = try CryptoWorkbenchService.run(model.input, operation: .aesEncrypt, options: options)
        options.inputFormat = .base64
        options.outputFormat = .utf8
        XCTAssertEqual(try CryptoWorkbenchService.run(ciphertext, operation: .aesDecrypt, options: options), model.input)
    }

    @MainActor
    func testStoredRSAKeyPairEncryptsAndDecryptsAfterReload() async throws {
        let store = try makeStore()
        let model = TextToolsViewModel(tool: .crypto, keyStore: store, keyHistoryLimit: { 100 })
        model.cryptoOperation = .rsaEncrypt
        model.generateKeyPair()
        for _ in 0..<500 where model.busy { try await Task.sleep(nanoseconds: 10_000_000) }
        let records = try await store.all()
        let record = try XCTUnwrap(records.first)
        XCTAssertTrue(model.generatedKeyWasSaved)
        var options = CryptoOptions()
        options.key = record.publicKey
        let ciphertext = try CryptoWorkbenchService.run("RSA round trip", operation: .rsaEncrypt, options: options)
        options.key = record.privateKey
        options.inputFormat = .base64
        options.outputFormat = .utf8
        XCTAssertEqual(try CryptoWorkbenchService.run(ciphertext, operation: .rsaDecrypt, options: options), "RSA round trip")
    }

    @MainActor
    func testAllSymmetricAlgorithmsGenerateRecordsAndRestoreFormat() async throws {
        let store = try makeStore()
        let model = TextToolsViewModel(tool: .crypto, keyStore: store, keyHistoryLimit: { 100 })
        let algorithms = CryptoAlgorithm.all.filter { !$0.forward.asymmetric && !$0.forward.isHash && !$0.forward.isEncoding }
        for algorithm in algorithms {
            model.cryptoOperation = algorithm.forward
            let bytes = algorithm.title.hasPrefix("SM4") ? 16 : 32
            model.generateSymmetricKey(bytes: bytes)
            for _ in 0..<100 where model.busy { try await Task.sleep(nanoseconds: 10_000_000) }
            let record = try XCTUnwrap(model.generatedKeyRecord)
            XCTAssertEqual(record.algorithm, algorithm.title)
            XCTAssertEqual(Data(base64Encoded: record.privateKey)?.count, bytes)
            model.cryptoOptions.keyFormat = .hex
            model.applySavedKey(record, value: record.privateKey)
            XCTAssertEqual(model.cryptoOptions.keyFormat, .base64)
        }
        let records = try await store.all()
        XCTAssertEqual(records.count, algorithms.count)
    }

    @MainActor
    func testSM2RecordRestoresBothKeysForRoundTrip() async throws {
        let store = try makeStore()
        let model = TextToolsViewModel(tool: .crypto, keyStore: store, keyHistoryLimit: { 100 })
        model.cryptoOperation = .sm2Encrypt
        model.generateKeyPair()
        for _ in 0..<500 where model.busy { try await Task.sleep(nanoseconds: 10_000_000) }
        let records = try await store.all()
        let record = try XCTUnwrap(records.first)
        var options = CryptoOptions()
        options.key = record.publicKey
        let ciphertext = try CryptoWorkbenchService.run("SM2 round trip", operation: .sm2Encrypt, options: options)
        options.key = record.privateKey
        options.inputFormat = .base64
        options.outputFormat = .utf8
        XCTAssertEqual(try CryptoWorkbenchService.run(ciphertext, operation: .sm2Decrypt, options: options), "SM2 round trip")
    }

    @MainActor
    func testSavingFailureKeepsGeneratedKeyAvailableAndReportsFailure() async throws {
        let store = CryptoKeyStore(queueProvider: { throw DatabaseError.notInitialized })
        let model = TextToolsViewModel(tool: .crypto, keyStore: store, keyHistoryLimit: { 100 })
        model.cryptoOperation = .aesEncrypt
        model.generateSymmetricKey(bytes: 32)
        for _ in 0..<100 where model.busy { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNotNil(model.generatedKeyRecord)
        XCTAssertFalse(model.generatedKeyWasSaved)
        XCTAssertNotNil(model.keyRecordError)
    }

    func testPublicKeyCannotBeUsedToDecryptAndEmptySignatureExplainsMissingField() throws {
        var options = CryptoOptions()
        options.key = "-----BEGIN PUBLIC KEY-----\nTEST\n-----END PUBLIC KEY-----"
        XCTAssertThrowsError(try CryptoWorkbenchService.run("test", operation: .rsaDecrypt, options: options)) {
            XCTAssertTrue($0.localizedDescription.contains("私钥"))
        }
        XCTAssertThrowsError(try CryptoWorkbenchService.run("test", operation: .rsaVerify, options: options)) {
            XCTAssertTrue($0.localizedDescription.contains("待验证签名"))
        }
    }
}

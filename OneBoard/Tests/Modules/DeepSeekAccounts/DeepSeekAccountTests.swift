import Foundation
import XCTest
@testable import OneBoardKit

private final class MemoryDeepSeekStore: DeepSeekAccountStoring {
    var profiles: [DeepSeekAccountProfile] = []
}

private final class MemoryDeepSeekVault: DeepSeekCredentialVaulting, @unchecked Sendable {
    var keys: [UUID: String] = [:]
    func save(_ apiKey: String, for accountID: UUID) throws { keys[accountID] = apiKey }
    func load(for accountID: UUID) throws -> String {
        guard let key = keys[accountID] else { throw DeepSeekAccountError.credentialMissing }
        return key
    }
    func delete(for accountID: UUID) throws { keys[accountID] = nil }
}

private final class StubBalanceService: DeepSeekBalanceProviding, @unchecked Sendable {
    var result: Result<DeepSeekBalanceSnapshot, Error>
    init(_ result: Result<DeepSeekBalanceSnapshot, Error>) { self.result = result }
    func fetchBalance(apiKey: String) async throws -> DeepSeekBalanceSnapshot { try result.get() }
}

private final class DeepSeekMockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (status, data) = Self.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class DeepSeekAccountTests: XCTestCase {
    override func tearDown() {
        DeepSeekMockURLProtocol.handler = nil
        super.tearDown()
    }

    private func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DeepSeekMockURLProtocol.self]
        return URLSession(configuration: config)
    }

    func testParseBalanceMultiCurrency() throws {
        let data = Data(#"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"110.00","granted_balance":"10.00","topped_up_balance":"100.00"},{"currency":"USD","total_balance":"5.5","granted_balance":"0","topped_up_balance":"5.5"}]}"#.utf8)
        let snapshot = try DeepSeekBalanceService.parseBalance(data)
        XCTAssertTrue(snapshot.isAvailable)
        XCTAssertEqual(snapshot.balanceInfos.map(\.currency), ["CNY", "USD"])
        XCTAssertEqual(snapshot.balanceInfos[0].grantedBalance, "10.00")
        XCTAssertEqual(snapshot.balanceInfos[0].formatted(snapshot.balanceInfos[0].totalBalance), "¥110.00")
        XCTAssertEqual(snapshot.balanceInfos[1].formatted("5.5"), "$5.50")
    }

    func testParseBalanceRejectsInvalidJSON() {
        XCTAssertThrowsError(try DeepSeekBalanceService.parseBalance(Data("{}".utf8)))
        XCTAssertThrowsError(try DeepSeekBalanceService.parseBalance(Data("oops".utf8)))
    }

    func testFetchBalanceSendsBearerAndHidesKeyOnError() async throws {
        let key = "sk-secret-123456789"
        DeepSeekMockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/user/balance")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(key)")
            return (200, Data(#"{"is_available":false,"balance_infos":[]}"#.utf8))
        }
        let service = DeepSeekBalanceService(session: session())
        let snapshot = try await service.fetchBalance(apiKey: key)
        XCTAssertFalse(snapshot.isAvailable)

        DeepSeekMockURLProtocol.handler = { _ in (401, Data(#"{"error":{"message":"invalid key sk-secret-123456789"}}"#.utf8)) }
        do {
            _ = try await service.fetchBalance(apiKey: key)
            XCTFail("expected error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("HTTP 401"))
            XCTAssertFalse(error.localizedDescription.contains(key))
        }
    }

    func testMaskKey() {
        XCTAssertEqual(DeepSeekAccountProfile.mask(apiKey: "sk-abcdefgh1234"), "sk-••••1234")
        XCTAssertEqual(DeepSeekAccountProfile.mask(apiKey: "short"), "••••")
    }

    @MainActor
    func testDuplicateKeyIsRejectedForAddAndEdit() async throws {
        let store = MemoryDeepSeekStore()
        let vault = MemoryDeepSeekVault()
        let service = StubBalanceService(.success(DeepSeekBalanceSnapshot(
            isAvailable: true,
            balanceInfos: [DeepSeekBalanceInfo(currency: "CNY", totalBalance: "1", grantedBalance: "0", toppedUpBalance: "1")],
            fetchedAt: Date()
        )))
        let model = DeepSeekAccountViewModel(store: store, vault: vault, balanceService: service, importableKeys: { [] })

        let firstAdded = await model.addAccount(title: "A", apiKey: "sk-duplicate-0001")
        XCTAssertTrue(firstAdded)
        let duplicateAdded = await model.addAccount(title: "B", apiKey: "sk-duplicate-0001")
        XCTAssertFalse(duplicateAdded)
        XCTAssertEqual(model.profiles.count, 1)
        XCTAssertNotNil(model.errorMessage)

        let secondAdded = await model.addAccount(title: "B", apiKey: "sk-duplicate-0002")
        XCTAssertTrue(secondAdded)
        let secondID = try XCTUnwrap(model.profiles.last?.id)
        await model.updateAccount(id: secondID, title: "B", apiKey: "sk-duplicate-0001")
        XCTAssertEqual(try vault.load(for: secondID), "sk-duplicate-0002")
        XCTAssertEqual(model.profiles.count, 2)
    }

    @MainActor
    func testViewModelLifecycleKeepsOldSnapshotOnFailure() async throws {
        let store = MemoryDeepSeekStore()
        let vault = MemoryDeepSeekVault()
        let good = DeepSeekBalanceSnapshot(isAvailable: true, balanceInfos: [
            DeepSeekBalanceInfo(currency: "CNY", totalBalance: "1", grantedBalance: "0", toppedUpBalance: "1")
        ], fetchedAt: Date())
        let service = StubBalanceService(.success(good))
        let model = DeepSeekAccountViewModel(store: store, vault: vault, balanceService: service, importableKeys: { [("Imported", "sk-imported-0001")] })

        let added = await model.addAccount(title: "主账号", apiKey: "sk-first-00001234")
        XCTAssertTrue(added)
        let id = try XCTUnwrap(model.profiles.first?.id)
        XCTAssertEqual(model.profiles.first?.status, good)
        XCTAssertEqual(vault.keys[id], "sk-first-00001234")

        service.result = .failure(DeepSeekAccountError.requestFailed("HTTP 500"))
        await model.refreshAccountStatus(id: id)
        XCTAssertEqual(model.profiles.first?.status, good)
        XCTAssertNotNil(model.profiles.first?.statusError)

        XCTAssertTrue(model.hasImportableAIModelKeys)
        let imported = await model.importFromAIModels()
        XCTAssertEqual(imported, 1)
        XCTAssertFalse(model.hasImportableAIModelKeys)

        let ids = model.profiles.map(\.id)
        model.reorderAccounts(ids.reversed())
        XCTAssertEqual(model.profiles.map(\.id), ids.reversed())

        await model.updateAccount(id: id, title: "改名", apiKey: nil)
        XCTAssertEqual(model.profiles.first { $0.id == id }?.title, "改名")

        model.deleteAccount(id: id)
        XCTAssertNil(vault.keys[id])
        XCTAssertEqual(model.profiles.count, 1)
    }

    func testAntigravityTimeoutDetection() {
        XCTAssertTrue(AntigravityCLIService.isTimedOutOutput(stderr: Data("Error: authentication timed out.\nerror: authentication failed or timed out".utf8), stdout: Data()))
        XCTAssertFalse(AntigravityCLIService.isTimedOutOutput(stderr: Data("Error: authentication required. Run 'agy' to log in, then retry.\nerror: authentication failed or timed out".utf8), stdout: Data()))
        XCTAssertFalse(AntigravityCLIService.isTimedOutOutput(stderr: Data("other".utf8), stdout: Data()))
        XCTAssertTrue(AntigravityCLIError.loginTimedOut.localizedDescription.contains("60"))
    }
    func testDeepSeekUsageIdentityUsesHostNotPath() {
        let chat = AIProviderProfile(client: .codex, kind: .custom, title: "DeepSeek", baseURL: "https://api.deepseek.com/v1", model: "")
        let anthropic = AIProviderProfile(client: .claude, kind: .custom, title: "DeepSeek", baseURL: "https://api.deepseek.com/anthropic", model: "")
        XCTAssertEqual(AIUsageIdentity.make(profile: chat, key: "sk-same"), AIUsageIdentity.make(profile: anthropic, key: "sk-same"))
        XCTAssertNotEqual(AIUsageIdentity.make(profile: chat, key: "sk-same"), AIUsageIdentity.make(profile: chat, key: "sk-other"))
    }

}

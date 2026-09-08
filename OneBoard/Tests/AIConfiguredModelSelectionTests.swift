import XCTest
@testable import OneBoardKit

final class AIConfiguredModelSelectionTests: XCTestCase {
    func testOnlyConfiguredModelsWithCredentialsAreSelectable() {
        let valid = AIProviderProfile(client: .codex, title: "Ready", baseURL: "https://example.com/v1", model: "model")
        var missingModel = valid; missingModel.id = UUID(); missingModel.model = " [1M] "
        var missingKey = valid; missingKey.id = UUID()
        var missingURL = valid; missingURL.id = UUID(); missingURL.baseURL = ""
        var official = valid; official.id = UUID(); official.kind = .official
        let result = AIConfiguredModelSelection.available([valid, missingModel, missingKey, missingURL, official]) { $0.id != missingKey.id }
        XCTAssertEqual(result.map(\.id), [valid.id])
        XCTAssertEqual(AIConfiguredModelSelection.normalized(valid.id.uuidString, available: result), valid.id.uuidString)
        XCTAssertEqual(AIConfiguredModelSelection.normalized(missingKey.id.uuidString, available: result), "")
        XCTAssertEqual(AIConfiguredModelSelection.normalized("", available: result), "", "不擅自选中第一个模型")
        XCTAssertEqual(AIConfiguredModelSelection.normalized(valid.id.uuidString, available: []), "")
    }
}

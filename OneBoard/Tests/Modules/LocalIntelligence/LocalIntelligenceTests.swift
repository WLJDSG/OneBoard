import XCTest
@testable import OneBoardLocalIntelligence
@testable import OneBoardCore

@MainActor
final class LocalIntelligenceTests: XCTestCase {
    func testAppleSiliconHardwareProfileEvaluation() {
        let intel = AppleSiliconHardwareProfile.evaluate(isAppleSilicon: false, physicalMemoryGB: 16)
        XCTAssertFalse(intel.isAppleSilicon)
        XCTAssertEqual(intel.recommendedModelID, "l1-rules-only")
        XCTAssertEqual(intel.maxAllowedParametersB, 0)

        let m8 = AppleSiliconHardwareProfile.evaluate(isAppleSilicon: true, physicalMemoryGB: 8)
        XCTAssertTrue(m8.isAppleSilicon)
        XCTAssertEqual(m8.recommendedModelID, "qwen2.5:0.5b")
        XCTAssertEqual(m8.maxAllowedParametersB, 0.8)

        let m16 = AppleSiliconHardwareProfile.evaluate(isAppleSilicon: true, physicalMemoryGB: 16)
        XCTAssertTrue(m16.isAppleSilicon)
        XCTAssertEqual(m16.recommendedModelID, "qwen2.5:1.5b")
        XCTAssertEqual(m16.maxAllowedParametersB, 3.0)
    }

    func testRecommendedInferenceModelByHardwareProfile() {
        let manager = LocalModelManager.shared

        let intel = AppleSiliconHardwareProfile.evaluate(isAppleSilicon: false, physicalMemoryGB: 32)
        XCTAssertEqual(manager.recommendedInferenceModel(for: intel).id, "ollama:qwen2.5:1.5b")

        let m8 = AppleSiliconHardwareProfile.evaluate(isAppleSilicon: true, physicalMemoryGB: 8)
        XCTAssertEqual(manager.recommendedInferenceModel(for: m8).id, "mlx:qwen2.5-0.5b-4bit")

        let m12 = AppleSiliconHardwareProfile.evaluate(isAppleSilicon: true, physicalMemoryGB: 12)
        XCTAssertEqual(manager.recommendedInferenceModel(for: m12).id, "mlx:qwen2.5-1.5b-4bit")

        let m24 = AppleSiliconHardwareProfile.evaluate(isAppleSilicon: true, physicalMemoryGB: 24)
        XCTAssertEqual(manager.recommendedInferenceModel(for: m24).id, "mlx:qwen2.5-3b-4bit")

        XCTAssertNil(manager.inferenceOption(for: "nonexistent:model"))
        XCTAssertNotNil(manager.inferenceOption(for: "mlx:qwen2.5-0.5b-4bit"))
    }

    func testEmbeddingCatalogAndModelStates() {
        let catalog = LocalEmbeddingModelOption.catalog
        XCTAssertEqual(catalog.count, 3)
        XCTAssertEqual(catalog.first?.id, "bge-small-zh-v1.5")
        XCTAssertEqual(catalog.first?.embeddingDim, 512)

        XCTAssertFalse(LocalMLXModelState.notInstalled.isInstalled)
        XCTAssertFalse(LocalMLXModelState.notInstalled.isDownloading)
        XCTAssertTrue(LocalMLXModelState.downloading(progress: 0.5).isDownloading)
        XCTAssertFalse(LocalMLXModelState.downloading(progress: 0.5).isInstalled)
        XCTAssertTrue(LocalMLXModelState.installed(bytes: 1024).isInstalled)
        XCTAssertFalse(LocalMLXModelState.failed("timeout").isInstalled)
    }

    func testRouterModesAndErrorDescriptions() {
        XCTAssertEqual(IntelligenceEngineMode.allCases.count, 3)
        for mode in IntelligenceEngineMode.allCases {
            XCTAssertFalse(mode.title.isEmpty)
        }

        XCTAssertNotNil(IntelligenceRouterError.dailyCloudLimitReached(50).errorDescription)
        XCTAssertNotNil(IntelligenceRouterError.localSidecarUnavailable.errorDescription)
        XCTAssertNotNil(IntelligenceRouterError.memoryPressureAbort.errorDescription)
        XCTAssertEqual(LocalInferenceBackend.mlx.displayName, "MLX 原生")
        XCTAssertEqual(LocalInferenceBackend.ollama.displayName, "Ollama 引擎")
    }

    func testLocalMLXLLMRunnerUnloadWhenIdleIsSafe() async {
        await LocalMLXLLMRunner.shared.unload()
    }
}

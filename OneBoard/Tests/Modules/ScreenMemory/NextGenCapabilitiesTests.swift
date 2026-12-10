import XCTest
@testable import OneBoardKit
@testable import OneBoardTextTools
@testable import OneBoardLocalIntelligence

final class NextGenCapabilitiesTests: XCTestCase {
    func testPortInspectorParsesLsofAndProtectsSystemProcesses() {
        let sample = """
        p48219
        cnode
        n*:3000 (LISTEN)
        p1
        claunchd
        n*:80 (LISTEN)
        """
        let parsed = PortInspectorService.parseLsofListeningOutput(sample)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[0].port, 80)
        XCTAssertEqual(parsed[1].port, 3000)
        XCTAssertTrue(PortInspectorService.isProtectedProcess(pid: 1, user: "root", processName: "launchd"))
        XCTAssertTrue(PortInspectorService.isProtectedProcess(pid: 5000, user: "user", processName: "OneBoard"))
        XCTAssertFalse(PortInspectorService.isProtectedProcess(pid: 48219, user: "wenlanjun", processName: "node"))
    }

    func testLocalTextTransformRedactionAndMarkdownTable() {
        let input = "host=10.24.8.19 mail=ops@example.com"
        let redacted = LocalTextTransformService.redact(input)
        XCTAssertTrue(redacted.output.contains("[IP_1]"))
        XCTAssertTrue(redacted.output.contains("o***@example.com"))
        XCTAssertGreaterThanOrEqual(redacted.hitCount, 2)

        let csv = "Name,Port\nWeb,3000\nAPI,8080"
        let md = LocalTextTransformService.toMarkdownTable(csv)
        XCTAssertTrue(md.contains("| Name | Port |"))
        XCTAssertTrue(md.contains("| --- | --- |"))
        XCTAssertTrue(md.contains("| Web | 3000 |"))
    }

    func testStepGuideMarkdownBuilder() {
        let step = CapturedGuideStep(
            id: UUID(),
            index: 1,
            title: "点击导出按钮",
            detail: "导出结果到桌面",
            appName: "OneBoard",
            controlHint: "导出",
            capturedAt: Date(),
            normalizedPoint: CGPoint(x: 0.5, y: 0.5),
            originalPNGData: Data()
        )
        let md = StepGuideExporter.buildMarkdown(title: "测试指南", steps: [step])
        XCTAssertTrue(md.contains("# 测试指南"))
        XCTAssertTrue(md.contains("## 1. 点击导出按钮"))
        XCTAssertTrue(md.contains("![步骤 1](assets/step_01.png)"))
    }

    func testScreenMemoryQueryParserAndPrivacyGuards() {
        let parsed = ScreenMemoryQueryParser.parse("昨天下午红色的报价单")
        XCTAssertEqual(parsed.colorFilter, "red")
        XCTAssertEqual(parsed.timeLabel, "昨天 12:00–19:00")
        XCTAssertTrue(parsed.keywords.contains("报价"))
        XCTAssertTrue(parsed.keywords.contains("价单"))

        XCTAssertTrue(ScreenMemoryCaptureScheduler.shouldSkipCapture(bundleID: "com.apple.Safari", windowTitle: "Private Browsing", isSecureInput: false))
        XCTAssertTrue(ScreenMemoryCaptureScheduler.shouldSkipCapture(bundleID: "com.1password.1password", windowTitle: "Vault", isSecureInput: false))
        XCTAssertTrue(ScreenMemoryCaptureScheduler.shouldSkipCapture(bundleID: "com.apple.Safari", windowTitle: "Docs", isSecureInput: true))
        XCTAssertFalse(ScreenMemoryCaptureScheduler.shouldSkipCapture(bundleID: "com.apple.Safari", windowTitle: "Pricing PDF", isSecureInput: false))

        // OneBoard 自身窗口不进画面库：避免启动器/时光机搜索词被记录后在搜索里优先命中自己。
        XCTAssertTrue(ScreenMemoryCaptureScheduler.isOwnAppBundleID("com.oneboard.mac"))
        XCTAssertTrue(ScreenMemoryCaptureScheduler.isOwnAppBundleID("com.oneboard.mac.dev2"))
        XCTAssertTrue(ScreenMemoryCaptureScheduler.shouldSkipCapture(bundleID: "com.oneboard.mac", windowTitle: "OneBoard", isSecureInput: false))
        XCTAssertFalse(ScreenMemoryCaptureScheduler.isOwnAppBundleID("com.apple.Safari"))
    }

    func testScreenMemoryQueryExpansionAssociatesAIBrands() {
        // 搜「ai」应联想出 gemini/chatgpt 等相关品牌词，实现语义关联召回。
        let expansion = ScreenMemoryQueryExpansion.associatedTerms(for: ["ai"])
        XCTAssertTrue(expansion.contains("gemini"))
        XCTAssertTrue(expansion.contains("chatgpt"))
        XCTAssertTrue(expansion.contains("大模型"))
        // 反向：搜品牌词也能关联回 ai 类主题。
        let reverse = ScreenMemoryQueryExpansion.associatedTerms(for: ["chatgpt"])
        XCTAssertTrue(reverse.contains("ai"))
        XCTAssertTrue(reverse.contains("openai"))
        // 不含原词、未命中词表时返回空。
        XCTAssertFalse(expansion.contains("ai"))
        XCTAssertTrue(ScreenMemoryQueryExpansion.associatedTerms(for: ["报价单"]).isEmpty)
    }

    func testQueryExpansionSanitizesNumberedAITerms() {
        // AI 输出带 "1. " 序号与引号时必须清洗，否则废词会原样进 FTS 浪费召回。
        let raw = "1. 人工智能、2. 机器学习, 3. \"gemini\"\n4、chatgpt · 5. 大模型"
        let cleaned = ScreenMemoryQueryExpansion.sanitized(raw, originalQuery: "ai")
        XCTAssertEqual(cleaned, ["人工智能", "机器学习", "gemini", "chatgpt", "大模型"])
        // 与原查询相同的项被剔除，重复项去重，数量受 limit 约束。
        let dup = ScreenMemoryQueryExpansion.sanitized("AI, ai, Ai, 1. b, 2. c, 3. d, 4. e", originalQuery: "ai", limit: 3)
        XCTAssertEqual(dup, ["b", "c", "d"])
    }

    func testSearchApproximateMatchesAndEditDistance() {
        // 前缀扩展：搜 "gem" 能命中 gemini（权重 0.55）。
        let dictionary: Set<String> = ["gemini", "chatgpt", "geminiui", "微信"]
        let prefix = ScreenMemoryTextIndex.approximateMatches(for: "gem", in: dictionary)
        XCTAssertEqual(prefix.first?.token, "gemini")
        XCTAssertEqual(prefix.first?.weight, 0.55)
        // 单字容错：打错 "gemni"（编辑距离 1）也能命中 gemini（权重 0.45）。
        let typo = ScreenMemoryTextIndex.approximateMatches(for: "gemni", in: dictionary)
        XCTAssertEqual(typo.first?.token, "gemini")
        XCTAssertEqual(typo.first?.weight, 0.45)
        // 太短的词不做近似匹配，避免噪声。
        XCTAssertTrue(ScreenMemoryTextIndex.approximateMatches(for: "ai", in: dictionary).isEmpty)
        // 精确命中不进近似结果。
        XCTAssertTrue(ScreenMemoryTextIndex.approximateMatches(for: "chatgpt", in: dictionary).isEmpty)
        // 编辑距离基础行为。
        XCTAssertEqual(ScreenMemoryTextIndex.editDistance("gemni", "gemini"), 1)
        XCTAssertEqual(ScreenMemoryTextIndex.editDistance("微信", "微信"), 0)
        XCTAssertEqual(ScreenMemoryTextIndex.editDistance("abc", "abd"), 1)
    }

    func testAppleSiliconTieringAndIdleAnalysisGates() {
        let m1Base = AppleSiliconHardwareProfile.evaluate(isAppleSilicon: true, physicalMemoryGB: 8)
        XCTAssertEqual(m1Base.recommendedModelID, "qwen2.5:0.5b")
        XCTAssertLessThanOrEqual(m1Base.maxAllowedParametersB, 0.8)

        let mPro = AppleSiliconHardwareProfile.evaluate(isAppleSilicon: true, physicalMemoryGB: 16)
        XCTAssertEqual(mPro.recommendedModelID, "qwen2.5:1.5b")

        XCTAssertTrue(IdleIntelligenceScheduler.canRunIdleAnalysis(
            idleSeconds: 200,
            thresholdSeconds: 180,
            onlyWhenPluggedIn: true,
            isPluggedIn: true,
            isLowPowerMode: false,
            thermalState: .nominal,
            memoryPressureCritical: false
        ))
        XCTAssertFalse(IdleIntelligenceScheduler.canRunIdleAnalysis(
            idleSeconds: 200,
            thresholdSeconds: 180,
            onlyWhenPluggedIn: true,
            isPluggedIn: false,
            isLowPowerMode: false,
            thermalState: .nominal,
            memoryPressureCritical: false
        ))
        XCTAssertFalse(IdleIntelligenceScheduler.canRunIdleAnalysis(
            idleSeconds: 200,
            thresholdSeconds: 180,
            onlyWhenPluggedIn: false,
            isPluggedIn: true,
            isLowPowerMode: false,
            thermalState: .serious,
            memoryPressureCritical: false
        ))
    }

    func testChineseBigramTokenizationAndStopWords() {
        let tokens = ScreenMemoryTextIndex.tokens(for: "帮我找下刚才谁和我说 siri 很蠢")
        XCTAssertTrue(tokens.contains("siri"))
        XCTAssertTrue(tokens.contains("很蠢"))
        XCTAssertFalse(tokens.contains("帮我"))
        XCTAssertFalse(tokens.contains("刚才"))
        XCTAssertFalse(tokens.contains("和"))
        let expression = ScreenMemoryTextIndex.ftsExpression(for: tokens)
        XCTAssertNotNil(expression)
        XCTAssertTrue(expression!.contains("\"siri\""))

        let questionTokens = ScreenMemoryTextIndex.tokens(for: "wine怎么用")
        XCTAssertEqual(questionTokens, ["wine"])
    }

    func testQueryParserKeepsChineseKeywords() {
        let parsed = ScreenMemoryQueryParser.parse("帮我找下刚才谁和我说 siri 很蠢")
        XCTAssertTrue(parsed.keywords.contains("siri"))
        XCTAssertTrue(parsed.keywords.contains("很蠢"))
        XCTAssertFalse(parsed.keywords.contains("帮我"))
        XCTAssertFalse(parsed.keywords.contains("刚才"))
    }

    func testOverlapAndMatchedSnippet() {
        let overlap = ScreenMemoryTextIndex.overlap("谁和我说siri很蠢", "谁和我说siri很棒")
        XCTAssertGreaterThan(overlap, 0.3)
        let ocr = "第一行是菜单\n第二行 谁和我说 siri 很蠢\n第三行其他"
        let snippet = ScreenMemoryTextIndex.matchedSnippet(in: ocr, matching: ["siri", "很蠢"])
        XCTAssertEqual(snippet, "第二行 谁和我说 siri 很蠢")
    }
}

import GRDB
import AppKit
import CoreGraphics
import Foundation
import IOKit
import IOKit.ps
import Vision

/// 电脑空闲自动分析调度器：
/// - 零输入监控权限：使用 CGEventSource.secondsSinceLastEventType 判断键鼠静默时长
/// - 多重硬件门禁：插电状态、温控 .nominal、非低电量、内存无压力
/// - 即时让路机制：用户恢复键鼠操作即刻取消当前批次
@MainActor
final class IdleIntelligenceScheduler: ObservableObject {
    static let shared = IdleIntelligenceScheduler()

    static let enabledKey = "idleIntelligence.enabled"
    static let idleMinutesKey = "idleIntelligence.idleMinutes"
    static let onlyWhenPluggedInKey = "idleIntelligence.onlyWhenPluggedIn"

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            if isEnabled { start() } else { stop() }
        }
    }
    @Published var idleThresholdMinutes: Int {
        didSet { UserDefaults.standard.set(idleThresholdMinutes, forKey: Self.idleMinutesKey) }
    }
    @Published var onlyWhenPluggedIn: Bool {
        didSet { UserDefaults.standard.set(onlyWhenPluggedIn, forKey: Self.onlyWhenPluggedInKey) }
    }
    @Published private(set) var isRunningBatch = false
    @Published private(set) var lastRunAt: Date?
    @Published private(set) var lastProcessedCount = 0
    @Published private(set) var memoryPressureCritical = false

    private var checkTimer: Timer?
    private var isDistilling = false
    private var activeBatchTask: Task<Void, Never>?
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    private init() {
        let defaults = UserDefaults.standard
        self.isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        let savedMin = defaults.integer(forKey: Self.idleMinutesKey)
        self.idleThresholdMinutes = savedMin > 0 ? savedMin : 3
        self.onlyWhenPluggedIn = defaults.object(forKey: Self.onlyWhenPluggedInKey) as? Bool ?? true
        setupMemoryPressureMonitor()
    }

    func start() {
        guard isEnabled else { return }
        checkTimer?.invalidate()
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateIdleCondition()
            }
        }
        timer.tolerance = 3.0
        RunLoop.main.add(timer, forMode: .common)
        checkTimer = timer
    }

    func stop() {
        checkTimer?.invalidate()
        checkTimer = nil
        cancelActiveBatch()
    }

    func cancelActiveBatch() {
        activeBatchTask?.cancel()
        activeBatchTask = nil
        isRunningBatch = false
    }

    /// 供设置页「立即整理一次」手动触发。
    func runManualPass() {
        guard !isRunningBatch else { return }
        startBatch(ignoreIdleCheck: true)
    }

    /// 纯函数硬件与空闲门禁判定，便于单测验证。
    nonisolated static func canRunIdleAnalysis(
        idleSeconds: TimeInterval,
        thresholdSeconds: TimeInterval,
        onlyWhenPluggedIn: Bool,
        isPluggedIn: Bool,
        isLowPowerMode: Bool,
        thermalState: ProcessInfo.ThermalState,
        memoryPressureCritical: Bool
    ) -> Bool {
        guard idleSeconds >= thresholdSeconds else { return false }
        if onlyWhenPluggedIn && !isPluggedIn { return false }
        if isLowPowerMode { return false }
        if thermalState != .nominal { return false }
        if memoryPressureCritical { return false }
        return true
    }

    private func evaluateIdleCondition() {
        guard isEnabled else { return }
        let idleSeconds = Self.currentSystemIdleSeconds()
        if isRunningBatch {
            // 用户一回来立刻让路，绝不抢占键鼠与显存
            if idleSeconds < 1.5 || memoryPressureCritical {
                AppLogger.shared.info("[IdleIntelligence] 检测到用户恢复活跃或内存吃紧，立即中止空闲分析让路")
                cancelActiveBatch()
            }
            return
        }

        let allowed = Self.canRunIdleAnalysis(
            idleSeconds: idleSeconds,
            thresholdSeconds: TimeInterval(idleThresholdMinutes * 60),
            onlyWhenPluggedIn: onlyWhenPluggedIn,
            isPluggedIn: Self.isPowerPluggedIn(),
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalState: ProcessInfo.processInfo.thermalState,
            memoryPressureCritical: memoryPressureCritical
        )
        guard allowed else { return }
        startBatch(ignoreIdleCheck: false)
    }

    private func startBatch(ignoreIdleCheck: Bool) {
        isRunningBatch = true
        activeBatchTask = Task { [weak self] in
            guard let self else { return }
            defer {
                // 后台空闲整理结束或被用户回归打断时，立即卸载进程内 MLX 模型并清空 Metal 缓冲池，
                // 避免 1.8GB+ 权重在用户正常办公期间长期驻留统一内存。
                if !ignoreIdleCheck {
                    Task { @Sendable in
                        await LocalMLXLLMRunner.shared.unload()
                        await ScreenMemorySemanticEmbedder.shared.unload()
                    }
                }
                Task { @MainActor in
                    self.isRunningBatch = false
                    self.activeBatchTask = nil
                }
            }

            var processed = 0
            let batchStart = Date()

            // 优先提炼个人知识：从近期会话摘要 + 核心文档沉淀长期个人事实（每小时自动一轮，或手动触发立即执行）
            let lastDistillTS = UserDefaults.standard.double(forKey: Self.lastKnowledgeDistillAtKey)
            let interval = UserDefaults.standard.bool(forKey: Self.lastDistillEmptyKey) ? 300.0 : 3600.0
            let shouldDistill = ignoreIdleCheck || (Date().timeIntervalSince1970 - lastDistillTS >= interval)
            if shouldDistill && !Task.isCancelled && Date().timeIntervalSince(batchStart) <= 300 {
                let distilledCount = await self.distillKnowledgeFacts(isBackgroundIdle: !ignoreIdleCheck)
                processed += distilledCount
                if !Task.isCancelled {
                    UserDefaults.standard.set(distilledCount == 0, forKey: Self.lastDistillEmptyKey)
                    UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastKnowledgeDistillAtKey)
                }
            }

            guard !Task.isCancelled else { return }

            // -1. 语义模型向量回填（仅在用户已确认下载模型时执行；首次安装绝不静默下载，未下载前自动降级为 FTS5 + 实体规则直答）：
            //     插电且温控正常时放宽到 96 条/轮加速全盘文件向量化，否则 8 条/轮；低电量跳过。
            if !ProcessInfo.processInfo.isLowPowerModeEnabled,
               await ScreenMemorySemanticEmbedder.shared.isAvailable {
                let embedLimit = (Self.isPowerPluggedIn() && ProcessInfo.processInfo.thermalState == .nominal) ? 96 : 8
                let pendingEmbeddings = await Task.detached(priority: .utility) {
                    (try? ScreenMemoryStore.shared.framesPendingEmbedding(limit: embedLimit)) ?? []
                }.value
                if !pendingEmbeddings.isEmpty {
                    let vectors = await ScreenMemorySemanticEmbedder.shared.embedBatch(pendingEmbeddings.map(\.text))
                    await Task.detached(priority: .utility) {
                        for (item, vector) in zip(pendingEmbeddings, vectors) {
                            guard let vector else { continue }
                            try? ScreenMemoryStore.shared.saveModelVector(frameID: item.frameID, vector: vector)
                        }
                    }.value
                    processed += pendingEmbeddings.count
                }
            }

            // -0.5 文件索引器增量扫描（P1#5）：纯本地解析，不耗模型配额；插电时单轮放宽到 64 个文件。
            if ScreenMemoryFileIndexer.isEnabled {
                let fileScanLimit = (Self.isPowerPluggedIn() && ProcessInfo.processInfo.thermalState == .nominal) ? 64 : 24
                let indexedFiles = await Task.detached(priority: .utility) {
                    (try? ScreenMemoryFileIndexer.shared.scanIncremental(limit: fileScanLimit)) ?? 0
                }.value
                processed += indexedFiles
            }

            // 0. 先补跑采集高峰被积压跳过的帧识别（ocrStatus=3，纯本地 Vision，不耗模型配额），
            //    消掉「记了画面但没识别文字」造成的检索盲区。
            let backlogFrames = await Task.detached(priority: .utility) {
                (try? ScreenMemoryStore.shared.fetchFramesForOCRRetry(limit: 8)) ?? []
            }.value
            for frame in backlogFrames {
                if Task.isCancelled || Date().timeIntervalSince(batchStart) > 300 { break }
                if !ignoreIdleCheck && (Self.currentSystemIdleSeconds() < 1.5 || self.memoryPressureCritical) {
                    break
                }

                let frameID = frame.id
                let isEncrypted = frame.isEncrypted != 0
                let imageURL = ScreenMemoryStore.framesDirectory.appendingPathComponent(frame.imageRelPath)
                guard let image = await ScreenMemoryThumbnailCache.shared.fullImage(for: imageURL, isEncrypted: isEncrypted) else {
                    await Task.detached(priority: .utility) {
                        try? ScreenMemoryStore.shared.updateFrameOCR(frameID: frameID, ocrText: nil, status: 2, embedding: nil)
                    }.value
                    continue
                }
                do {
                    let text = try await Self.recognizeVisionText(in: image)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let combined = "\(frame.appName) \(frame.windowTitle)\n\(text)"
                    let embedding = text.isEmpty ? nil : LightweightTextEmbedder.embed(combined)
                    let ocrText = text.isEmpty ? nil : text
                    let status = text.isEmpty ? 2 : 1
                    await Task.detached(priority: .utility) {
                        try? ScreenMemoryStore.shared.updateFrameOCR(frameID: frameID, ocrText: ocrText, status: status, embedding: embedding)
                    }.value
                    processed += 1
                } catch {
                    await Task.detached(priority: .utility) {
                        try? ScreenMemoryStore.shared.updateFrameOCR(frameID: frameID, ocrText: nil, status: 2, embedding: nil)
                    }.value
                }
            }

            // 1. 优先聚合整理屏幕时光机未分析的记忆片段（单轮最多 10 个片段，限时 5 分钟）
            let pendingSessions = await Task.detached(priority: .utility) {
                (try? ScreenMemoryStore.shared.fetchPendingSessionsForAnalysis(limit: 10)) ?? []
            }.value
            for item in pendingSessions {
                if Task.isCancelled || Date().timeIntervalSince(batchStart) > 300 { break }
                if !ignoreIdleCheck && (Self.currentSystemIdleSeconds() < 1.5 || self.memoryPressureCritical) {
                    break
                }

                let prompt = """
                请分析以下 macOS 应用屏幕聚合文字，输出一行 JSON：{"summary":"一句话中文摘要(<=30字)","entities":"关键单号/金额/错误码(逗号分隔)","tags":"5个同义搜索词(逗号分隔)"}。
                应用：\(item.session.appName) · \(item.session.windowTitle)
                内容：
                \(item.mergedText)
                """
                do {
                    let raw = try await IntelligenceBackendRouter.shared.complete(
                        prompt: prompt,
                        isBackgroundIdle: !ignoreIdleCheck
                    )
                    let parsed = Self.parseJSONSummary(raw)
                    let sessionID = item.session.id
                    let analyzedBy = IntelligenceBackendRouter.shared.mode.rawValue
                    await Task.detached(priority: .utility) {
                        try? ScreenMemoryStore.shared.saveSessionAnalysis(
                            sessionID: sessionID,
                            summary: parsed.summary,
                            entities: parsed.entities,
                            expandedTags: parsed.tags,
                            analyzedBy: analyzedBy
                        )
                    }.value
                    processed += 1
                } catch {
                    AppLogger.shared.debug("[IdleIntelligence] 会话分析跳过: \(error.localizedDescription)")
                    break
                }
            }

            // 2. 顺带为剪贴板未打标记录（v16 semanticStatus == 0）生成语义标题与关键词
            let pendingClips = await Task.detached(priority: .utility) {
                Self.fetchUnlabeledClipboardItems(limit: 10)
            }.value
            for clip in pendingClips {
                if Task.isCancelled || Date().timeIntervalSince(batchStart) > 300 { break }
                if !ignoreIdleCheck && (Self.currentSystemIdleSeconds() < 1.5 || self.memoryPressureCritical) {
                    break
                }

                let prompt = """
                请为以下剪贴板片段生成一行 JSON：{"title":"8到14字中文标题","tags":"3个关键词(逗号分隔)","category":"error|code|json|link|receipt|note"}。
                内容：
                \(clip.text.prefix(800))
                """
                do {
                    let raw = try await IntelligenceBackendRouter.shared.complete(
                        prompt: prompt,
                        isBackgroundIdle: !ignoreIdleCheck
                    )
                    let meta = Self.parseClipboardSemanticJSON(raw)
                    let clipID = clip.id
                    await Task.detached(priority: .utility) {
                        Self.saveClipboardSemanticMeta(id: clipID, title: meta.title, tags: meta.tags, category: meta.category)
                    }.value
                    processed += 1
                } catch {
                    break
                }
            }

            await MainActor.run {
                if processed > 0 {
                    self.lastProcessedCount = processed
                    self.lastRunAt = Date()
                }
            }
        }
    }

    private static let lastDistillEmptyKey = "idleIntelligence.lastDistillEmpty"
    static let lastKnowledgeDistillAtKey = "idleIntelligence.lastKnowledgeDistillAt"

    /// 供「知识库」标签页一键手动触发知识提炼。
    func distillKnowledgeNow() async -> Int {
        let count = await distillKnowledgeFacts(isBackgroundIdle: false)
        UserDefaults.standard.set(count == 0, forKey: Self.lastDistillEmptyKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastKnowledgeDistillAtKey)
        return count
    }

    /// 从近期已分析会话与已索引核心文件提炼 L3 长期事实（带入已有事实支持冲突覆写/淘汰；模型不可用时降级为规则提炼）。
    private func distillKnowledgeFacts(isBackgroundIdle: Bool) async -> Int {
        guard !isDistilling else { return 0 }
        isDistilling = true
        defer { isDistilling = false }
        let since = Date().timeIntervalSince1970 - 14 * 86_400
        let (sessions, files, recentPersons, existingFacts) = await Task.detached(priority: .utility) {
            try? ScreenMemoryStore.shared.pruneNonPersonContacts()
            _ = try? ScreenMemoryStore.shared.prunePollutedFacts()
            _ = try? ScreenMemoryStore.shared.pruneOrphanVectors()
            _ = try? ScreenMemoryStore.shared.pruneExcludedFileFrames(
                includeCodeFiles: ScreenMemoryFileIndexer.includeCodeFiles,
                documentExtensions: ScreenMemoryFileIndexer.documentExtensions
            )
            let distilledPaths = (try? ScreenMemoryStore.shared.distilledSourcePaths()) ?? []
            let s = (try? ScreenMemoryStore.shared.recentAnalyzedSessions(since: since, limit: 24)) ?? []
            let f = (try? ScreenMemoryStore.shared.recentFileFramesForDistillation(limit: 16, excludingPaths: distilledPaths)) ?? []
            let p = (try? ScreenMemoryStore.shared.recentEntities(types: [.person], limit: 8)) ?? []
            let e = (try? ScreenMemoryStore.shared.fetchFacts(limit: 25)) ?? []
            return (s, f, p, e)
        }.value

        guard !sessions.isEmpty || !files.isEmpty || !recentPersons.isEmpty else { return 0 }

        var materialLines: [String] = []
        for f in files.prefix(6) {
            let path = f.urlOrPath ?? f.windowTitle
            let preview = String((f.ocrText ?? "").prefix(240)).replacingOccurrences(of: "\n", with: " ")
            materialLines.append("[文件:\(path)] \(f.windowTitle)：\(preview)")
        }

        for s in sessions.prefix(24) {
            if let summary = s.summary, !summary.isEmpty {
                materialLines.append("[会话:\(s.id)] \(s.appName) - \(s.windowTitle)：\(summary)")
            }
        }

        let existingLines = existingFacts.prefix(20).map { item in
            "[\(item.id)] (\(item.category)) \(item.subject)：\(item.fact)"
        }.joined(separator: "\n")

        var saved = 0
        if !materialLines.isEmpty {
            let prompt = """
            根据以下用户近期的电脑活动摘要与本机文档片段，维护用户的长期个人知识库（最多输出 12 条有价值的变更）。
            若新素材与下方「已有知识」矛盾或已过时，请使用 action="supersede" 并填 targetId 淘汰旧条，再新增新条；若只是补充或新事实，用 action="add"。
            分类（category）请从以下 10 类中选择最贴切的一项：
            project|person|preference|skill_tool|doc_knowledge|decision|learning_note|schedule_todo|life_finance|account_env
            输出严格 JSON 数组，不要其他解释：
            [{"action":"add|supersede","targetId":"旧条ID(仅supersede必填)","category":"上述分类之一","subject":"简短主题","fact":"具体事实或步骤要点(<=120字)","source":"对应来源路径或应用名"}]
            已有知识：
            \(existingLines.isEmpty ? "（暂无）" : existingLines)
            最新素材：
            \(materialLines.joined(separator: "\n").prefix(3500))
            """
            if let raw = try? await IntelligenceBackendRouter.shared.complete(
                prompt: prompt,
                isBackgroundIdle: isBackgroundIdle
            ) {
                let parsed = Self.parseDistilledFactsJSON(raw)
                if !parsed.isEmpty {
                    saved = await Task.detached(priority: .utility) {
                        var count = 0
                        for item in parsed {
                            if item.action == "supersede", !item.targetId.isEmpty {
                                try? ScreenMemoryStore.shared.supersedeFact(id: item.targetId)
                            }
                            guard item.fact.count >= 4 else { continue }
                            if item.category == .person,
                               ScreenMemoryEntityExtractor.isLikelyNonPersonName(item.subject) {
                                continue
                            }
                            let isFile = item.source.contains("/")
                            let refs = item.source.isEmpty ? [] : [item.source]
                            if (try? ScreenMemoryStore.shared.upsertFact(
                                category: item.category,
                                subject: item.subject,
                                fact: item.fact,
                                sourceType: isFile ? "file" : "session",
                                sourceRefs: refs,
                                confidence: 0.8
                            )) != nil {
                                count += 1
                            }
                        }
                        return count
                    }.value
                }
            }
        }

        guard !Task.isCancelled else { return saved }
        let needsSessionFallback = saved == 0
        saved += await Task.detached(priority: .utility) {
            var count = Self.saveDocumentExcerpts(files)
            guard needsSessionFallback else { return count }
            for session in sessions.prefix(4) where count < 8 {
                guard let summary = session.summary?.trimmingCharacters(in: .whitespacesAndNewlines),
                      summary.count >= 12 else { continue }
                let subject = session.appName.isEmpty ? session.windowTitle : session.appName
                guard !subject.isEmpty else { continue }
                if (try? ScreenMemoryStore.shared.upsertFact(
                    category: .project,
                    subject: subject,
                    fact: String(summary.prefix(90)),
                    sourceType: "session",
                    sourceRefs: [session.windowTitle],
                    confidence: 0.68
                )) != nil {
                    count += 1
                }
            }
            for person in recentPersons where !ScreenMemoryEntityExtractor.isLikelyNonPersonName(person.value) {
                if (try? ScreenMemoryStore.shared.upsertFact(
                    category: .person,
                    subject: person.value,
                    fact: "近期经常联系或沟通的对象",
                    sourceType: "session",
                    sourceRefs: [],
                    confidence: 0.65
                )) != nil {
                    count += 1
                }
            }
            return count
        }.value
        return saved
    }

    /// 手动扫描完成后可先提取可核对的文档原文，无需等待空闲模型或向量回填。
    func collectScannedDocuments() async -> Int {
        guard isEnabled, !isRunningBatch, !isDistilling, ScreenMemoryFileIndexer.isEnabled else { return 0 }
        isDistilling = true
        defer { isDistilling = false }
        return await Task.detached(priority: .utility) {
            let store = ScreenMemoryStore.shared
            guard let covered = try? store.distilledSourcePaths(),
                  let files = try? store.recentFileFramesForDistillation(limit: 24, excludingPaths: covered)
            else { return 0 }
            return Self.saveDocumentExcerpts(files)
        }.value
    }

    private nonisolated static func saveDocumentExcerpts(_ files: [ScreenMemoryFrameRecord]) -> Int {
        let covered = (try? ScreenMemoryStore.shared.distilledSourcePaths()) ?? []
        var count = 0
        for file in files {
            if count >= 8 { break }
            let path = file.urlOrPath ?? file.windowTitle
            guard !covered.contains(path),
                  let factText = Self.fallbackDocumentFact(from: file) else { continue }
            let subject = Self.fallbackDocumentSubject(from: file)
            if (try? ScreenMemoryStore.shared.upsertFact(
                category: .docKnowledge,
                subject: subject,
                fact: factText,
                sourceType: "file",
                sourceRefs: [path],
                confidence: 0.72
            )) != nil {
                count += 1
            }
        }
        return count
    }

    private nonisolated static func fallbackDocumentSubject(from frame: ScreenMemoryFrameRecord) -> String {
        let raw = frame.ocrText ?? ""
        if let fm = WebArchiveService.parseFrontmatter(from: raw), !fm.title.isEmpty {
            return String(fm.title.prefix(36))
        }
        for line in raw.split(separator: "\n", omittingEmptySubsequences: true).prefix(6) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("#") {
                let heading = trimmed.drop(while: { $0 == "#" || $0 == " " })
                if !heading.isEmpty { return String(heading.prefix(36)) }
            }
        }
        return String(frame.windowTitle.prefix(36))
    }

    private nonisolated static func fallbackDocumentFact(from frame: ScreenMemoryFrameRecord) -> String? {
        let raw = (frame.ocrText ?? "")
            .replacingOccurrences(of: "\r\n", with: "\n")
        var body = raw
        if body.hasPrefix("---\n"), let end = body.range(of: "\n---", range: body.index(body.startIndex, offsetBy: 4)..<body.endIndex) {
            body = String(body[end.upperBound...])
        }
        let lines = body.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("```") && !$0.hasPrefix("---") }
        let joined = lines.prefix(3).joined(separator: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard joined.count >= 20, joined.contains(where: { $0.isLetter }),
              !joined.hasPrefix("{"), !joined.hasPrefix("<?"), !joined.hasPrefix("import "),
              !joined.hasPrefix("!["), !joined.hasPrefix("|") else { return nil }
        return String(joined.prefix(100))
    }

    nonisolated static func parseDistilledFactsJSON(_ raw: String) -> [(action: String, targetId: String, category: ScreenMemoryFactCategory, subject: String, fact: String, source: String)] {
        let cleaned = raw
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateSlice: String
        if let start = cleaned.firstIndex(of: "["), let end = cleaned.lastIndex(of: "]"), start <= end {
            candidateSlice = String(cleaned[start...end])
        } else if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}"), start <= end {
            candidateSlice = "[\(cleaned[start...end])]"
        } else {
            return []
        }
        guard let data = candidateSlice.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return arr.compactMap { obj in
            let action = ((obj["action"] as? String) ?? "add").lowercased()
            let targetId = ((obj["targetId"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let fact = ((obj["fact"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if action != "supersede" && fact.count < 4 { return nil }
            let catRaw = (obj["category"] as? String) ?? "doc_knowledge"
            let cat = ScreenMemoryFactCategory(rawValue: catRaw) ?? .docKnowledge
            let subject = ((obj["subject"] as? String) ?? cat.displayName).trimmingCharacters(in: .whitespacesAndNewlines)
            let source = ((obj["source"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return (action, targetId, cat, subject.isEmpty ? cat.displayName : subject, String(fact.prefix(80)), source)
        }
    }

    private func setupMemoryPressureMonitor() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.memoryPressureCritical = true
                self?.cancelActiveBatch()
                ScreenMemoryThumbnailCache.shared.clear()
                Task {
                    await LocalMLXLLMRunner.shared.unload()
                    await ScreenMemorySemanticEmbedder.shared.unload()
                }
            }
        }
        source.resume()
        self.memoryPressureSource = source
    }

    private nonisolated static func recognizeVisionText(in image: NSImage) async throws -> String {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return "" }
        return try await Task.detached(priority: .utility) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])
            return (request.results ?? [])
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "\n")
        }.value
    }

    /// 零权限只读接口：返回距离上次键鼠交互的秒数。
    static func currentSystemIdleSeconds() -> TimeInterval {
        if let hidIdle = hidIdleSeconds() { return hidIdle }
        // 兜底：取各类常见输入事件中最近一次的间隔（最小值即真实空闲时长）
        let types: [CGEventType] = [
            .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .keyDown, .flagsChanged, .scrollWheel,
        ]
        return types
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .min() ?? 0
    }

    /// 读取 IOHIDSystem 的 HIDIdleTime（纳秒），无需任何隐私权限。
    private static func hidIdleSeconds() -> TimeInterval? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let property = IORegistryEntryCreateCFProperty(
            service,
            "HIDIdleTime" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue(),
              let nanoseconds = property as? NSNumber else { return nil }
        return TimeInterval(nanoseconds.uint64Value) / 1_000_000_000
    }

    /// 检查是否接通 AC 外接电源。
    static func isPowerPluggedIn() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeRetainedValue() as String? else {
            return true
        }
        return type == kIOPSACPowerValue
    }

    private static func parseJSONSummary(_ raw: String) -> (summary: String, entities: String, tags: String) {
        if let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}"), start <= end {
            let slice = String(raw[start...end])
            if let data = slice.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let summary = (obj["summary"] as? String) ?? ""
                let entities = (obj["entities"] as? String) ?? ""
                let tags = (obj["tags"] as? String) ?? ""
                if !summary.isEmpty {
                    return (summary, entities, tags)
                }
            }
        }
        return (String(raw.prefix(60)), "", "")
    }

    private static func parseClipboardSemanticJSON(_ raw: String) -> (title: String, tags: String, category: String) {
        if let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}"), start <= end {
            let slice = String(raw[start...end])
            if let data = slice.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let title = (obj["title"] as? String) ?? ""
                let tags = (obj["tags"] as? String) ?? ""
                let category = (obj["category"] as? String) ?? "note"
                if !title.isEmpty {
                    return (title, tags, category)
                }
            }
        }
        return (String(raw.prefix(24)), "", "note")
    }

    nonisolated private static func fetchUnlabeledClipboardItems(limit: Int) -> [(id: Int64, text: String)] {
        (try? DatabaseManager.shared.queue.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT id, COALESCE(NULLIF(plainText, ''), ocrText) AS body
                    FROM clipboard_history
                    WHERE semanticStatus = 0
                      AND COALESCE(NULLIF(plainText, ''), ocrText) IS NOT NULL
                    ORDER BY createdAt DESC
                    LIMIT ?
                    """,
                arguments: [limit]
            )
            return rows.compactMap { row -> (Int64, String)? in
                guard let id: Int64 = row["id"], let body: String = row["body"] else { return nil }
                let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.count >= 12 else { return nil }
                return (id, trimmed)
            }
        }) ?? []
    }

    nonisolated private static func saveClipboardSemanticMeta(id: Int64, title: String, tags: String, category: String) {
        try? DatabaseManager.shared.queue.write { db in
            try db.execute(
                sql: """
                    UPDATE clipboard_history
                    SET semanticTitle = ?, semanticTags = ?, semanticCategory = ?, semanticStatus = 1
                    WHERE id = ?
                    """,
                arguments: [title, tags, category, id]
            )
        }
    }
}

import AppKit
import Combine
import SwiftUI


extension ScreenMemoryExplorerView {
    // MARK: - 预览弹窗

    func memoryPreviewSheet(_ hit: ScreenMemorySearchHit) -> some View {
        let hasImage = !hit.frame.imageRelPath.isEmpty
        let imgURL = ScreenMemoryStore.framesDirectory.appendingPathComponent(hit.frame.imageRelPath)
        let dateStr = Date(timeIntervalSince1970: hit.frame.capturedAt).formatted(date: .abbreviated, time: .shortened)
        let ocrText = hit.frame.ocrText ?? hit.sessionSummary ?? L10n.tr("等待后台文字识别…")
        let isLocalFile = hit.frame.urlOrPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
        let isWebURL = hit.frame.urlOrPath.map { $0.hasPrefix("http://") || $0.hasPrefix("https://") } ?? false

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(hit.frame.sourceType == 1 ? L10n.tr("文档内容预览") : (hit.frame.sourceType == 2 ? L10n.tr("剪贴板记忆预览") : L10n.tr("画面预览")))
                        .font(.system(size: 15, weight: .semibold))
                    Text("\(dateStr) · \(hit.frame.appName) · \(hit.frame.windowTitle)")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button {
                    previewHit = nil
                } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Color.secondary.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
            }

            if hasImage {
                MemoryPreviewImage(url: imgURL, isEncrypted: hit.frame.isEncrypted != 0)
                    .frame(maxWidth: .infinity, maxHeight: 440)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: hit.frame.sourceType == 2 ? "doc.on.clipboard" : "doc.text")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(SettingsPalette.accent)
                    if let urlOrPath = hit.frame.urlOrPath, !urlOrPath.isEmpty {
                        Text(urlOrPath)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }

            Text(L10n.tr("记忆原文")).font(.system(size: 12, weight: .semibold))
            ScrollView {
                Text(ocrText)
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: hasImage ? 110 : 280)

            HStack(spacing: 8) {
                Button(L10n.tr("遗忘此条")) {
                    let targetID = hit.frame.id
                    previewHit = nil
                    Task {
                        try? await ScreenMemoryStore.shared.deleteFrameAsync(id: targetID)
                        statusBanner = L10n.tr("已遗忘该条记忆")
                        runFastSearch()
                    }
                }
                .buttonStyle(SettingsActionStyle())
                Spacer()
                Button(L10n.tr("复制文字")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ocrText, forType: .string)
                    statusBanner = L10n.tr("已复制文字")
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                if isLocalFile, let path = hit.frame.urlOrPath {
                    let isArchived = hit.frame.sourceType == 1 && WebArchiveService.isArchivedFilePath(path)
                    Button(isArchived ? L10n.tr("查看离线版") : L10n.tr("打开原文件")) {
                        let targetURL = URL(fileURLWithPath: path)
                        if isArchived {
                            WebArchiveReaderWindowManager.shared.open(indexFileURL: targetURL)
                        } else {
                            NSWorkspace.shared.open(targetURL)
                        }
                    }
                    .buttonStyle(SettingsActionStyle())
                    if isArchived,
                       let fm = WebArchiveService.parseFrontmatter(from: ocrText),
                       let originalURL = URL(string: fm.url) {
                        Button(L10n.tr("打开原网页")) {
                            NSWorkspace.shared.open(originalURL)
                        }
                        .buttonStyle(SettingsActionStyle())
                    }
                } else if isWebURL, let raw = hit.frame.urlOrPath, let url = URL(string: raw) {
                    Button(L10n.tr("打开网页")) {
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(SettingsActionStyle())
                }
                if hasImage || isLocalFile {
                    Button(L10n.tr("在 Finder 中显示")) {
                        let revealURL = isLocalFile
                            ? URL(fileURLWithPath: hit.frame.urlOrPath ?? "")
                            : imgURL
                        NSWorkspace.shared.activateFileViewerSelecting([revealURL])
                    }
                    .buttonStyle(SettingsActionStyle())
                }
                Button(L10n.tr("关闭")) { previewHit = nil }
                .buttonStyle(SettingsActionStyle())
            }
        }
        .padding(18)
        .frame(width: 860, height: 720)
    }

    // MARK: - 辅助方法与检索管线

    func badgePill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }

    @ViewBuilder
    func deepStageLabel(_ stage: Int, title: String) -> some View {
        HStack(spacing: 4) {
            if deepStage > stage {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.green)
            } else if deepStage == stage {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: "circle")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(deepStage >= stage ? .primary : .secondary)
        }
    }

    func openHitPrimary(_ hit: ScreenMemorySearchHit) {
        if hit.frame.sourceType == 1, let path = hit.frame.urlOrPath, FileManager.default.fileExists(atPath: path) {
            let fileURL = URL(fileURLWithPath: path)
            if WebArchiveService.isArchivedFilePath(path) {
                WebArchiveReaderWindowManager.shared.open(indexFileURL: fileURL)
            } else {
                NSWorkspace.shared.open(fileURL)
            }
            return
        }
        if let raw = hit.frame.urlOrPath, (raw.hasPrefix("http://") || raw.hasPrefix("https://")), let url = URL(string: raw) {
            NSWorkspace.shared.open(url)
            return
        }
        if hit.frame.sourceType == 2 {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(hit.frame.ocrText ?? hit.frame.windowTitle, forType: .string)
            statusBanner = L10n.tr("已重新复制到剪贴板")
            return
        }
        guard !hit.frame.appBundleID.isEmpty,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: hit.frame.appBundleID) else { return }
        NSWorkspace.shared.open(url)
    }

    func scheduleFastSearch() {
        searchDebounceTask?.cancel()
        searchDebounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            runFastSearch()
        }
    }

    func runFastSearch() {
        let q = query
        let types = sourceFilter.sourceTypes
        Task.detached(priority: .userInitiated) {
            let result = (try? await ScreenMemoryStore.shared.searchAsync(query: q, sourceTypes: types)) ?? []
            await MainActor.run {
                hits = result
            }
        }
    }

    /// 打开回想窗口时，对最近积压跳过（ocrStatus == 3）的热帧优先补识别（最多 3 帧）。
    func prioritizeRecentHotFramesOCR() {
        guard IntelligenceServices.memory else { return }
        Task.detached(priority: .utility) {
            let backlog = (try? ScreenMemoryStore.shared.fetchFramesForOCRRetry(limit: 3)) ?? []
            let cutoff = Date().timeIntervalSince1970 - 15 * 60
            for frame in backlog where frame.capturedAt >= cutoff && !frame.imageRelPath.isEmpty {
                let imageURL = ScreenMemoryStore.framesDirectory.appendingPathComponent(frame.imageRelPath)
                guard let image = await ScreenMemoryThumbnailCache.shared.fullImage(for: imageURL, isEncrypted: frame.isEncrypted != 0) else { continue }
                if let text = try? await ScreenMemoryVisionOCR.recognizeText(in: image).trimmingCharacters(in: .whitespacesAndNewlines) {
                    let combined = "\(frame.appName) \(frame.windowTitle)\n\(text)"
                    let embedding = text.isEmpty ? nil : LightweightTextEmbedder.embed(combined)
                    try? ScreenMemoryStore.shared.updateFrameOCR(
                        frameID: frame.id,
                        ocrText: text.isEmpty ? nil : text,
                        status: text.isEmpty ? 2 : 1,
                        embedding: embedding
                    )
                }
            }
        }
    }


    func runDeepSemanticSearch(isFollowUp: Bool = false) {
        let userQuestion = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !userQuestion.isEmpty else { return }

        // 新提问清空旧多轮会话；追问保留历史并做指代消解改写检索词。
        let history = isFollowUp ? qaTurns : []
        if !isFollowUp {
            qaTurns = []
            lastMatchedEntities = []
            expandedHistoryTurnIDs = []
        }
        let effectiveSearchQuery: String
        if isFollowUp, let prev = history.last {
            effectiveSearchQuery = ScreenMemoryQAComposer.rewriteFollowUpQuery(
                followUp: userQuestion,
                previousQuestion: prev.question,
                previousAnswer: prev.answer,
                previousEntities: lastMatchedEntities
            )
        } else {
            effectiveSearchQuery = userQuestion
        }

        let activeSourceTypes = sourceFilter.sourceTypes
        isDeepSearching = true
        showEvidence = false
        deepStage = 1

        answerTask?.cancel()
        answerTask = Task {
            async let entityMatchTask = Task.detached(priority: .userInitiated) {
                activeSourceTypes == nil ? (try? ScreenMemoryStore.shared.matchingEntityFrameIDs(query: effectiveSearchQuery)) ?? (entities: [], frameIDs: Set<String>()) : (entities: [], frameIDs: Set<String>())
            }.value
            async let relevantFactsTask = activeSourceTypes == nil ? ScreenMemoryStore.shared.searchRelevantFactsAsync(query: effectiveSearchQuery, limit: 6) : []

            let (allEntities, allFacts) = await (entityMatchTask, relevantFactsTask)
            guard !Task.isCancelled else { return }
            // 全局事实和实体没有来源标记，不能作为限定来源问答的证据。
            let entityMatch = activeSourceTypes == nil ? allEntities : (entities: [], frameIDs: Set<String>())
            let relevantFacts = activeSourceTypes == nil ? allFacts : []
            lastMatchedEntities = entityMatch.entities
            deepStage = 2

            // 1. 确定性直答（问「谁」/ 问「刚才复制了什么」）
            if ScreenMemoryQAComposer.isDirectEntityQuestion(userQuestion, entities: entityMatch.entities) {
                let directHits = (try? await ScreenMemoryStore.shared.searchAsync(
                    query: effectiveSearchQuery,
                    extraExpandedTerms: [],
                    boostFrameIDs: entityMatch.frameIDs,
                    sourceTypes: activeSourceTypes
                )) ?? []
                if !directHits.isEmpty,
                   let direct = ScreenMemoryQAComposer.directEntityAnswer(
                    question: userQuestion,
                    entities: entityMatch.entities,
                    hits: directHits
                   ) {
                    hits = directHits
                    qaTurns.append(ScreenMemoryQATurn(
                        question: userQuestion,
                        effectiveSearchQuery: effectiveSearchQuery,
                        answer: direct,
                        usedRelaxedSearch: false,
                        matchedFactCount: relevantFacts.count,
                        evidenceCount: min(directHits.count, 6)
                    ))
                    deepStage = 0
                    isDeepSearching = false
                    return
                }
            }

            if activeSourceTypes?.contains(2) != false, ScreenMemoryQAComposer.isDirectClipboardQuestion(userQuestion) {
                let clipHits = (try? await ScreenMemoryStore.shared.searchAsync(
                    query: "",
                    limit: 6,
                    sourceTypes: [2]
                )) ?? []
                if let direct = ScreenMemoryQAComposer.directClipboardAnswer(question: userQuestion, hits: clipHits) {
                    hits = clipHits
                    qaTurns.append(ScreenMemoryQATurn(
                        question: userQuestion,
                        effectiveSearchQuery: effectiveSearchQuery,
                        answer: direct,
                        usedRelaxedSearch: false,
                        matchedFactCount: relevantFacts.count,
                        evidenceCount: clipHits.count
                    ))
                    deepStage = 0
                    isDeepSearching = false
                    return
                }
            }

            // 2. 先用离线词表 + 同义词做首轮检索；仅当高相关命中不足 3 条时再调用本地 LLM 扩词
            let qaStartTime = Date()
            let queryTokens = ScreenMemoryTextIndex.tokens(for: effectiveSearchQuery)
            let subjectTokens = ScreenMemoryStore.extractSubjectTokens(from: effectiveSearchQuery)
            let subjectEquivalents = ScreenMemoryQueryExpansion.subjectEquivalents(for: subjectTokens)
            var terms = Array(ScreenMemoryQueryExpansion.associatedTerms(for: queryTokens)) + subjectEquivalents
            var seenTerms = Set(queryTokens.map { $0.lowercased() })
            var merged: [String] = []
            for term in terms where !seenTerms.contains(term.lowercased()) {
                seenTerms.insert(term.lowercased())
                merged.append(term)
            }

            var searchResult = try? await ScreenMemoryStore.shared.searchRelaxedAsync(
                query: effectiveSearchQuery,
                extraExpandedTerms: merged,
                boostFrameIDs: entityMatch.frameIDs,
                sourceTypes: activeSourceTypes
            )
            let strongInitialHits = (searchResult?.hits ?? []).filter { $0.score >= 4.5 && $0.matchReason != "暂无直接命中" }.count
            var didLLMExpand = false
            if strongInitialHits < 3 {
                if let cached = Self.expansionCache[effectiveSearchQuery.lowercased()] {
                    terms.append(contentsOf: cached)
                } else {
                    didLLMExpand = true
                    let expandPrompt = "请针对搜索词「\(effectiveSearchQuery)」直接给出 3 个强相关的英文或中文检索关键词，仅用英文逗号分隔，不要输出任何解释或提示词：\n"
                    let rawExpanded = (try? await IntelligenceBackendRouter.shared.complete(prompt: expandPrompt)) ?? ""
                    let aiTerms = ScreenMemoryQueryExpansion.sanitized(rawExpanded, originalQuery: effectiveSearchQuery)
                    Self.expansionCache[effectiveSearchQuery.lowercased()] = aiTerms
                    terms.append(contentsOf: aiTerms)
                }
                merged.removeAll()
                var seenAll = Set(queryTokens.map { $0.lowercased() })
                for term in terms where !seenAll.contains(term.lowercased()) {
                    seenAll.insert(term.lowercased())
                    merged.append(term)
                }
                if !merged.isEmpty {
                    searchResult = try? await ScreenMemoryStore.shared.searchRelaxedAsync(
                        query: effectiveSearchQuery,
                        extraExpandedTerms: merged,
                        boostFrameIDs: entityMatch.frameIDs,
                        sourceTypes: activeSourceTypes
                    )
                }
            }
            expandedTerms = Array(merged.prefix(8))

            let rawRefreshed = (searchResult?.hits ?? []).filter { $0.matchReason != "暂无直接命中" }
            let usedRelaxed = searchResult?.usedRelaxed ?? false
            // 3. 本地精排（Position-Aware Blending + 本地相关性打分，无模型时自动回退 RRF 序）
            var refreshed = await ScreenMemoryReranker.shared.rerank(
                query: effectiveSearchQuery,
                candidates: rawRefreshed,
                maxCandidatesToScore: 12
            )
            hits = refreshed

            // 4. 拼 L3 长期知识 + L2/L1 证据上下文（含高分文档相邻分块自动衔接） → Agentic RAG 问答生成
            deepStage = 3
            let contextTerms = Array(Set(queryTokens + subjectEquivalents))
            let hitsSnapshot = refreshed
            let neighborContext = await Task.detached(priority: .userInitiated) {
                (try? ScreenMemoryStore.shared.fetchNeighborContext(for: hitsSnapshot)) ?? [:]
            }.value
            let initialContext = ScreenMemoryQAComposer.composeEvidenceContext(
                hits: refreshed,
                entities: entityMatch.entities,
                facts: relevantFacts,
                queryTerms: contextTerms,
                neighborContextByFrameID: neighborContext
            )

            if !initialContext.isEmpty {
                var answer = ""
                var toolCallsExecuted = 0
                var unavailableReason: String?
                do {
                    let agentResult = try await ScreenMemoryAgenticRAG.run(
                        question: userQuestion,
                        initialHits: refreshed,
                        entities: entityMatch.entities,
                        facts: relevantFacts,
                        queryTerms: contextTerms,
                        historyTurns: history,
                        sourceTypes: activeSourceTypes,
                        maxToolRounds: 2
                    )
                    answer = agentResult.answer
                    toolCallsExecuted = agentResult.toolCallsExecuted
                    if agentResult.refreshedHits.count > refreshed.count {
                        refreshed = agentResult.refreshedHits
                        hits = refreshed
                    }
                } catch {
                    unavailableReason = error.localizedDescription
                }
                let qaPrompt = ScreenMemoryQAComposer.qaPrompt(
                    question: userQuestion,
                    context: initialContext,
                    historyTurns: history
                )
                if ScreenMemoryQAComposer.looksLikeTemplateLeak(answer)
                    || ScreenMemoryQAComposer.looksLikeRepetitionLoop(answer)
                    || ScreenMemoryQAComposer.looksLikeBareTitleOnly(answer, hits: refreshed) {
                    let retryNote: String
                    if ScreenMemoryQAComposer.looksLikeRepetitionLoop(answer) {
                        retryNote = "\n\n注意：你上一次的回答陷入了重复列举。请合并同类项，用一句话简洁概括，最多列 6 项，禁止重复任何词项。"
                    } else if ScreenMemoryQAComposer.looksLikeBareTitleOnly(answer, hits: refreshed) {
                        retryNote = "\n\n注意：你上一次只输出了文件名或标题，没有回答具体内容。请直接提取记录正文里的具体步骤、命令或关键信息来回答。"
                    } else {
                        retryNote = "\n\n注意：你上一次的回答照抄了说明文字或编造了信息。只允许使用记录原文里的真实人名、文件名、应用名与时间。"
                    }
                    let retried = (try? await IntelligenceBackendRouter.shared.complete(
                        prompt: qaPrompt + retryNote,
                        systemInstructions: ScreenMemoryQAComposer.qaSystemInstructions
                    )) ?? ""
                    let trimmedRetry = retried.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedRetry.isEmpty,
                       !ScreenMemoryQAComposer.looksLikeTemplateLeak(trimmedRetry),
                       !ScreenMemoryQAComposer.looksLikeRepetitionLoop(trimmedRetry),
                       !ScreenMemoryQAComposer.looksLikeBareTitleOnly(trimmedRetry, hits: refreshed) {
                        answer = trimmedRetry
                    }
                }
                let candidateAnswer = ScreenMemoryQAComposer.finalizeAnswer(answer)
                    ?? ScreenMemoryQAComposer.directKnowledgeFallbackAnswer(question: userQuestion, facts: relevantFacts)
                let hasHighConfidenceHit = refreshed.contains {
                    $0.score >= 5.5
                        && $0.matchReason != "暂无直接命中"
                        && ($0.matchReason == "文字命中" || $0.matchReason == "关键词命中" || $0.matchReason == "你输入过")
                }
                let validation = candidateAnswer.map { ScreenMemoryQAComposer.validateAnswer($0) }
                let isBareTitle = candidateAnswer.map { ScreenMemoryQAComposer.looksLikeBareTitleOnly($0, hits: refreshed) } ?? true
                let modelFailed = (candidateAnswer == nil) || isBareTitle || ((validation?.notFound ?? false) && hasHighConfidenceHit)
                let finalAnswer: String
                let usedFallback: Bool
                if let candidateAnswer, unavailableReason == nil, !modelFailed {
                    finalAnswer = candidateAnswer
                    usedFallback = false
                } else {
                    usedFallback = true
                    finalAnswer = ScreenMemoryQAComposer.deterministicEvidenceFallbackAnswer(
                        question: userQuestion,
                        hits: refreshed,
                        facts: relevantFacts,
                        unavailableReason: unavailableReason ?? (modelFailed && hasHighConfidenceHit ? L10n.tr("已直接为你提取最相关的本地文档与知识记录") : nil),
                        queryTerms: contextTerms
                    )
                }
                let elapsedMs = Int(Date().timeIntervalSince(qaStartTime) * 1000)
                AppLogger.shared.info("[ScreenMemoryQA] hits=\(refreshed.count) strongInit=\(strongInitialHits) expand=\(didLLMExpand) tools=\(toolCallsExecuted) relaxed=\(usedRelaxed) fallback=\(usedFallback) notFound=\(validation?.notFound ?? false) bareTitle=\(isBareTitle) elapsedMs=\(elapsedMs)")
                qaTurns.append(ScreenMemoryQATurn(
                    question: userQuestion,
                    effectiveSearchQuery: effectiveSearchQuery,
                    answer: finalAnswer,
                    usedRelaxedSearch: usedRelaxed,
                    matchedFactCount: relevantFacts.count,
                    evidenceCount: min(refreshed.count, 8)
                ))
            } else {
                let emptyAnswer = ScreenMemoryQAComposer.deterministicEvidenceFallbackAnswer(
                    question: userQuestion,
                    hits: refreshed,
                    facts: relevantFacts,
                    unavailableReason: nil,
                    queryTerms: contextTerms
                )
                qaTurns.append(ScreenMemoryQATurn(
                    question: userQuestion,
                    effectiveSearchQuery: effectiveSearchQuery,
                    answer: emptyAnswer,
                    usedRelaxedSearch: usedRelaxed,
                    matchedFactCount: relevantFacts.count,
                    evidenceCount: min(refreshed.count, 6)
                ))
            }
            deepStage = 0
            isDeepSearching = false
        }
    }

    func runFollowUp() {
        let question = followUpText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !qaTurns.isEmpty else { return }
        followUpText = ""
        query = question
        runDeepSemanticSearch(isFollowUp: true)
    }
}

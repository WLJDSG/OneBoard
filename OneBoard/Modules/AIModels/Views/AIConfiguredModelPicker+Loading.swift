import SwiftUI


extension AIConfiguredModelPickerContent {
    func fallbackModels(for group: AIModelSwitcherViewModel.ReusableAPISupplierGroup) -> [String] {
        var result: [String] = []
        let identity = [group.presetID ?? "", group.host, group.title].joined(separator: " ").lowercased()
        let isDeepSeek = identity.contains("deepseek")
        if let m = group.representative?.model.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty {
            let normalized = AIUsageViewModel.normalizedModelID(m)
            let cleaned = isDeepSeek ? normalized.replacingOccurrences(of: "[1M]", with: "") : normalized
            if !cleaned.isEmpty && !result.contains(cleaned) { result.append(cleaned) }
        }
        if isDeepSeek {
            for candidate in ["deepseek-flash", "deepseek-v4-pro"] where !result.contains(candidate) {
                result.append(candidate)
            }
        }
        return result
    }

    /// 线上目录返回后与预设 / 缓存去重合并，不覆盖立即可选的模型。
    func mergedSupplierModels(
        _ loaded: [String],
        for group: AIModelSwitcherViewModel.ReusableAPISupplierGroup
    ) -> [String] {
        let identity = [group.presetID ?? "", group.host, group.title].joined(separator: " ").lowercased()
        let isDeepSeek = identity.contains("deepseek")
        var result = supplierModels[group.id] ?? fallbackModels(for: group)
        for candidate in loaded {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleaned = isDeepSeek ? trimmed.replacingOccurrences(of: "[1M]", with: "") : trimmed
            guard !cleaned.isEmpty, !result.contains(cleaned) else { continue }
            result.append(cleaned)
        }
        return result
    }

    func mergedCodexModels(_ loaded: [CodexTextModel], accountID: UUID) -> [CodexTextModel] {
        var result = codexModels[accountID] ?? fallbackCodexModels(accountID: accountID)
        for model in loaded where !result.contains(where: { $0.id == model.id }) {
            result.append(model)
        }
        return result
    }

    func loadExpandedModels() async {
        // 官方账号的本地缓存目录只在任务里读取，不在 SwiftUI body 中做磁盘 I/O。
        cachedOfficialModelIDs = OfficialModelCatalog.codexModels()
        switch expanded {
        case nil, .gemini, .claudeOfficial:
            return
        case let .workbuddy(id):
            if let existing = workBuddyModels[id], !existing.isEmpty { return }
            let keyID = "workbuddy::\(id.uuidString)"
            loadingKey = keyID
            defer { if loadingKey == keyID { loadingKey = nil } }
            guard let account = workBuddyAccounts.first(where: { $0.id == id }),
                  let cred = try? SQLiteWorkBuddyCredentialVault().load(for: id) else { return }
            let scope = account.enterpriseId?.isEmpty == false ? account.enterpriseId! : "personal"
            let base = cred.baseURL.hasSuffix("/") ? String(cred.baseURL.dropLast()) : cred.baseURL
            guard let url = URL(string: "\(base)/console/enterprises/\(scope)/models") else { return }
            var req = URLRequest(url: url)
            req.timeoutInterval = 15
            req.setValue(WorkBuddyDeviceAuthService.browserUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("Bearer \(cred.token)", forHTTPHeaderField: "Authorization")
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let rawModels = (root["models"] as? [[String: Any]])
                    ?? ((root["data"] as? [String: Any])?["models"] as? [[String: Any]])
                    ?? []
                let ids = rawModels.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
                if !ids.isEmpty && !Task.isCancelled {
                    workBuddyModels[id] = ids
                }
            }
        case let .codex(id):
            if let existing = codexModels[id], !existing.isEmpty { return }
            let keyID = "codex::\(id.uuidString)"
            loadingKey = keyID
            failures[keyID] = nil
            defer { if loadingKey == keyID { loadingKey = nil } }
            do {
                let loaded = try await CodexTextBridge.models(accountID: id)
                guard !Task.isCancelled else { return }
                codexModels[id] = mergedCodexModels(loaded, accountID: id)
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { failures[keyID] = error.localizedDescription }
            }
        case let .supplier(groupID):
            if let existing = supplierModels[groupID], !existing.isEmpty { return }
            guard let group = effectiveSupplierGroups.first(where: { $0.id == groupID }) else { return }
            let keyID = "supplier::\(groupID)"
            loadingKey = keyID
            failures[keyID] = nil
            defer { if loadingKey == keyID { loadingKey = nil } }
            do {
                let loaded = try await fetchModels(for: group)
                guard !Task.isCancelled else { return }
                if !loaded.isEmpty {
                    supplierModels[groupID] = mergedSupplierModels(loaded, for: group)
                }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { failures[keyID] = error.localizedDescription }
            }
        }
    }

    func fetchModels(for group: AIModelSwitcherViewModel.ReusableAPISupplierGroup) async throws -> [String] {
        let baseURL: String
        let format: AIUpstreamAPIFormat
        let keyField: ClaudeAPIKeyField
        let apiKey: String
        let customUA: String?
        let headersJSON: String?

        if let rep = group.representative {
            baseURL = rep.baseURL
            format = rep.apiFormat ?? .defaultValue(for: rep.client)
            keyField = rep.claudeAPIKeyField
            apiKey = try SQLiteAIProviderSecretVault().load(for: rep.id)
            customUA = rep.customUserAgent
            headersJSON = rep.requestHeaderOverridesJSON
        } else if let ds = group.deepSeekAccount {
            baseURL = "https://api.deepseek.com/v1"
            format = .openAIChat
            keyField = .authToken
            apiKey = try SQLiteDeepSeekCredentialVault().load(for: ds.id)
            customUA = nil
            headersJSON = nil
        } else {
            return []
        }

        guard let url = AIEndpointResolver.catalogURL(baseURL: baseURL, format: format) else { return [] }
        return try await AIModelCatalogService().fetch(
            url: url,
            format: format,
            keyField: keyField,
            key: apiKey,
            userAgent: customUA ?? "",
            headersJSON: headersJSON ?? ""
        )
    }

    func quotaDescription(_ status: CodexAccountStatusSnapshot) -> String {
        let windows = [status.fiveHour, status.weekly].compactMap { $0 }.map { window in
            (window.windowMinutes.map { QuotaWindowDuration.label(minutes: $0) } ?? L10n.tr("额度窗口")) + " · " + L10n.format("剩余 %@%", String(window.remainingPercent))
        }.joined(separator: " · ")
        return (windows.isEmpty ? L10n.tr("暂无额度窗口") : windows) + " · " + status.fetchedAt.formatted(date: .omitted, time: .shortened)
    }
}

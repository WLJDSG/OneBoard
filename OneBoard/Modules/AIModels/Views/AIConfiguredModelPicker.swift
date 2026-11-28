import SwiftUI

struct AIConfiguredModelPicker: View {
    @Binding var selection: String
    var showsManageButton = true
    @ObservedObject private var providers = AIModelSwitcherViewModel.shared
    @ObservedObject private var accounts = CodexAccountViewModel.shared
    private var profiles: [AIProviderProfile] { providers.configuredToolProfiles }

    var body: some View {
        AIConfiguredModelPickerContent(
            selection: $selection,
            profiles: profiles,
            accounts: accounts.profiles.filter { $0.accountID != nil },
            showsManageButton: showsManageButton
        ) {
            SettingsWindowManager.shared.show(selectedTab: .aiModels)
        }
        .onAppear { normalize() }
        .onChange(of: profiles.map(\.id)) { _, _ in normalize() }
        .onChange(of: accounts.profiles.map(\.id)) { _, _ in normalize() }
    }

    private func normalize() {
        let normalized = ConfiguredAISelectionService.isAvailable(selection, profiles: profiles) ? selection : ""
        if normalized != selection { selection = normalized }
    }
}

/// 独立内容视图便于验证无配置与已有配置的真实视觉状态。
struct AIConfiguredModelPickerContent: View {
    @Binding var selection: String
    let profiles: [AIProviderProfile]
    var accounts: [CodexAccountProfile] = []
    var showsManageButton = true
    let configure: () -> Void
    @State private var expandedAccount: UUID?
    @State private var models: [UUID: [CodexTextModel]] = [:]
    @State private var failures: [UUID: String] = [:]
    @State private var loading = false
    @State private var retry = 0
    private var codexSelection: CodexModelSelection? { CodexModelSelection(selection) }
    private var codexAccount: CodexAccountProfile? { accounts.first { $0.id == codexSelection?.accountID } }
    private var empty: Bool { profiles.isEmpty && accounts.isEmpty }
    @State private var showingChoices = false
    private var selected: AIProviderProfile? { profiles.first { $0.id.uuidString == selection } }

    var body: some View {
        HStack(spacing: 10) {
            Button { showingChoices.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").foregroundStyle(selected == nil ? SettingsPalette.muted : SettingsPalette.accent)
                    if let codexAccount, let codexSelection {
                        Text("Codex · " + codexAccount.title).fontWeight(.medium).lineLimit(1)
                        Text(codexSelection.model).foregroundStyle(.secondary).lineLimit(1)
                    } else if let selected {
                        Text(selected.title).fontWeight(.medium).lineLimit(1)
                        Text(selected.model).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    } else {
                        Text(empty ? L10n.tr("请先配置 AI 模型") : L10n.tr("请选择 AI 模型")).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                }.font(.system(size: 12)).padding(.horizontal, 12).frame(height: 36)
                    .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SettingsPalette.border))
            }.buttonStyle(.plain)
                .disabled(empty).accessibilityLabel(L10n.tr("AI 模型"))
                .popover(isPresented: $showingChoices, arrowEdge: .bottom) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            if !profiles.isEmpty { Text(L10n.tr("API 配置")).font(.system(size: 11)).foregroundStyle(.secondary).padding(8) }
                            ForEach(profiles) { profile in
                                Button {
                                    selection = profile.id.uuidString
                                    showingChoices = false
                                } label: {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(profile.title).font(.system(size: 12, weight: .medium))
                                            Text(profile.model).font(.system(size: 11)).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if profile.id.uuidString == selection { Image(systemName: "checkmark").foregroundStyle(SettingsPalette.accent) }
                                    }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                        .background(profile.id.uuidString == selection ? SettingsPalette.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                            if !accounts.isEmpty {
                                Text(L10n.tr("Codex 登录账号")).font(.system(size: 11)).foregroundStyle(.secondary).padding(8)
                                ForEach(accounts) { account in
                                    Button { expandedAccount = expandedAccount == account.id ? nil : account.id } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(account.title).font(.system(size: 12, weight: .medium))
                                                Text(account.workspaceLabel).font(.system(size: 11)).foregroundStyle(.secondary)
                                                if let status = account.status {
                                                    Text(quotaDescription(status)).font(.system(size: 10)).foregroundStyle(.secondary)
                                                } else { Text(L10n.tr("额度暂无快照")).font(.system(size: 10)).foregroundStyle(.secondary) }
                                            }
                                            Spacer()
                                            Image(systemName: expandedAccount == account.id ? "chevron.up" : "chevron.down")
                                        }.padding(10).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    if expandedAccount == account.id {
                                        if loading { ProgressView().controlSize(.small).padding(8) }
                                        if let failure = failures[account.id] {
                                            Text(failure).font(.system(size: 11)).foregroundStyle(.secondary).padding(8)
                                            Button(L10n.tr("重试")) { retry += 1; models[account.id] = nil }.buttonStyle(.borderless)
                                        }
                                        ForEach(models[account.id] ?? []) { model in
                                            Button {
                                                selection = CodexModelSelection(accountID: account.id, model: model.id).rawValue
                                                showingChoices = false
                                            } label: {
                                                HStack {
                                                    Text(model.title).lineLimit(1)
                                                    Spacer()
                                                    if selection == CodexModelSelection(accountID: account.id, model: model.id).rawValue { Image(systemName: "checkmark") }
                                                }.font(.system(size: 12)).padding(10).contentShape(Rectangle())
                                            }.buttonStyle(.plain)
                                        }
                                    }
                                }
                                Button(L10n.tr("管理 Codex 账号")) { SettingsWindowManager.shared.show(selectedTab: .codexAccounts) }.buttonStyle(.borderless).padding(8)
                            }
                        }.padding(8)
                    }.frame(width: 380, height: min(CGFloat(profiles.count + accounts.count) * 70 + (expandedAccount == nil ? 50 : 230), 460))
                        .task(id: "\(expandedAccount?.uuidString ?? "")-\(retry)") {
                            guard let id = expandedAccount else { return }
                            loading = true; failures[id] = nil
                            defer { if expandedAccount == id { loading = false } }
                            do {
                                let loaded = try await CodexTextBridge.models(accountID: id)
                                guard !Task.isCancelled, expandedAccount == id else { return }
                                models[id] = loaded
                            } catch is CancellationError { }
                            catch { if !Task.isCancelled, expandedAccount == id { failures[id] = error.localizedDescription } }
                        }
                }
            if showsManageButton {
                Button(empty ? L10n.tr("去配置") : L10n.tr("管理")) { configure() }
                    .buttonStyle(.borderless).font(.system(size: 11)).fixedSize()
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func quotaDescription(_ status: CodexAccountStatusSnapshot) -> String {
        let windows = [status.fiveHour, status.weekly].compactMap { $0 }.map { window in
            (window.windowMinutes.map { QuotaWindowDuration.label(minutes: $0) } ?? L10n.tr("额度窗口")) + " · " + L10n.format("剩余 %@%", String(window.remainingPercent))
        }.joined(separator: " · ")
        return (windows.isEmpty ? L10n.tr("暂无额度窗口") : windows) + " · " + status.fetchedAt.formatted(date: .omitted, time: .shortened)
    }

}

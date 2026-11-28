import AppKit
import SwiftUI

/// 与 AI 模型页共用官方配置及 SQLite 凭据，使用统一账号页模板与直接浏览器授权流程。
struct ClaudeAccountSettingsView: View {
    @ObservedObject private var model = AIModelSwitcherViewModel.shared
    @StateObject private var authorization = ClaudeAccountAuthorization()
    @State private var reauthorizing: AIProviderProfile?
    @State private var editing: AIProviderProfile?
    @State private var deleting: AIProviderProfile?
    @State private var isCompletingAuth = false
    @State private var error: String?

    private var accounts: [AIProviderProfile] {
        model.profiles(for: .claude).filter { $0.kind == .official && $0.officialAccountID != nil }
    }

    var body: some View {
        AccountSettingsPageTemplate(
            accountCount: accounts.count,
            addDisabled: authorization.authorizationURL != nil || isCompletingAuth,
            onAdd: { beginAuthorization(reauthorizing: nil) },
            authBanner: authorization.authorizationURL.map { url in
                AccountAuthBannerState(
                    title: L10n.tr("等待浏览器授权…"),
                    cancelTitle: L10n.tr("取消授权"),
                    authorizationURL: url,
                    onCancel: {
                        authorization.cancel()
                        reauthorizing = nil
                    },
                    codePlaceholder: L10n.tr("粘贴授权码或回调地址"),
                    codeSubmitTitle: isCompletingAuth ? L10n.tr("正在验证…") : L10n.tr("提交授权码"),
                    isSubmittingCode: isCompletingAuth,
                    onSubmitCode: { completeAuthorization(with: $0) }
                )
            },
            errorMessage: error,
            emptyTitle: "还没有保存 Claude Code 账号",
            emptyIcon: "person.crop.circle.badge.plus",
            listContent: {
                ForEach(accounts) { account in
                    accountRow(account)
                }
            }
        )
        .onDisappear { authorization.cancel() }
        .sheet(item: $editing) { profile in
            AIProviderEditorView(client: .claude, profile: profile, savedAPIKey: nil,
                onSave: { value, key in try await model.save(value, apiKey: key); editing = nil },
                onSaveAndSwitch: { value, key in try await model.saveAndSwitch(value, apiKey: key); editing = nil },
                onCancel: { editing = nil })
        }
        .alert(L10n.tr("删除 Claude Code 账号？"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button(L10n.tr("取消"), role: .cancel) { deleting = nil }
            Button(L10n.tr("删除"), role: .destructive) { if let account = deleting { model.delete(account) }; deleting = nil }
        } message: {
            Text(L10n.tr("移除 OneBoard 中保存的账号与授权。已经写入 Claude Code 的活动配置会保留。"))
        }
    }

    private func accountRow(_ account: AIProviderProfile) -> some View {
        HStack(spacing: 12) {
            Image(systemName: model.activeID(for: .claude) == account.id ? "person.crop.circle.fill.badge.checkmark" : "person.crop.circle")
                .font(.system(size: 23))
                .foregroundStyle(model.activeID(for: .claude) == account.id ? OneBoardColors.success : SettingsPalette.accent)
                .frame(width: 44, height: 44)
                .background(SettingsPalette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(account.title).font(.system(size: 15, weight: .semibold))
                    .lineLimit(1).help(account.title)
                Text(account.model).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).help(account.model)
                if let note = account.note, !note.isEmpty {
                    Text(note).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                }
            }.layoutPriority(1)
            Spacer(minLength: 8)
            if model.activeID(for: .claude) == account.id {
                Label(L10n.tr("当前"), systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(SettingsPalette.teal)
            } else {
                Button(L10n.tr("切换")) {
                    Task {
                        let result = await model.switchProfile(id: account.id)
                        error = model.activeID(for: .claude) == account.id ? nil : result
                    }
                }
                .buttonStyle(SettingsActionStyle()).disabled(model.isSwitching)
            }
            Menu {
                Button(L10n.tr("编辑名称与模型")) { editing = account }
                Button(L10n.tr("重新授权")) { beginAuthorization(reauthorizing: account) }
                Divider()
                Button(L10n.tr("删除账号"), role: .destructive) { deleting = account }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: InterfaceMetrics.controlHeight, height: InterfaceMetrics.controlHeight)
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help(L10n.tr("更多操作"))
            .accessibilityLabel("\(account.title) \(L10n.tr("更多操作"))")
        }
    }

    private func beginAuthorization(reauthorizing target: AIProviderProfile?) {
        error = nil
        reauthorizing = target
        do {
            try authorization.begin()
            if let url = authorization.authorizationURL, !NSWorkspace.shared.open(url) {
                error = L10n.tr("无法打开浏览器，请复制授权链接后打开")
            }
        } catch {
            reauthorizing = nil
            self.error = error.localizedDescription
        }
    }

    private func completeAuthorization(with code: String) {
        guard !isCompletingAuth else { return }
        isCompletingAuth = true
        error = nil
        Task {
            defer { isCompletingAuth = false }
            do {
                let credential = try await authorization.complete(code)
                let defaultTitle = accounts.isEmpty
                    ? "Claude Code"
                    : L10n.format("Claude Code 账号 %@", String(describing: accounts.count + 1))
                var profile = reauthorizing ?? AIProviderProfile(client: .claude, kind: .official, title: defaultTitle, model: "sonnet")
                profile.officialAccountID = profile.officialAccountID ?? profile.id
                try ClaudeAccountCredentialStore().save(credential, id: profile.officialAccountID!)
                try await model.save(profile, apiKey: nil)
                reauthorizing = nil
                error = nil
            } catch is CancellationError {
                reauthorizing = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

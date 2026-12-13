import AppKit
import SwiftUI

struct CodexOAuthAccountView: View {
    @ObservedObject var viewModel: CodexAccountViewModel
    let onClose: () -> Void
    var onAuthorized: ((UUID) -> Void)? = nil

    @State private var email = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label(L10n.tr("添加 Codex 账号"), systemImage: "person.crop.circle.badge.plus")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                FeaturePanelIconButton(icon: "xmark", title: L10n.tr("关闭"), action: close)
            }

            SettingsForm(inset: 0) {
                Section(L10n.tr("待授权账号")) {
                    LabeledContent(L10n.tr("OpenAI 账号邮箱")) { TextField(L10n.tr("OpenAI 账号邮箱"), text: $email).labelsHidden() }
                        .textContentType(.emailAddress)
                        .disabled(viewModel.isAuthorizing)
                }

                Section {
                    Text(L10n.tr("点击下方按钮后，在浏览器中完成 OpenAI 账号 OAuth 授权。密码和验证码只在 OpenAI 官方页面输入。同一邮箱可重复添加，请在授权页面选择不同工作区；选择已保存的工作区会更新该条凭据。"))
                        .font(.callout)
                        .foregroundColor(SettingsPalette.muted)

                    Button {
                        Task {
                            if await viewModel.authorizeAccount(email: email) {
                                if let id = viewModel.lastAuthorizedAccountID { onAuthorized?(id) }
                                onClose()
                            }
                        }
                    } label: {
                        HStack {
                            if viewModel.isAuthorizing {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "globe")
                            }
                            Text(viewModel.isAuthorizing ? L10n.tr("等待浏览器授权…") : L10n.tr("在浏览器中打开"))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .controlSize(.large)
                    .disabled(viewModel.isAuthorizing || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if let url = viewModel.authorizationURL {
                        LabeledContent(L10n.tr("授权链接")) {
                            HStack(spacing: 8) {
                                Text(url.absoluteString)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .font(.caption.monospaced())
                                    .foregroundColor(SettingsPalette.muted)
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                } header: {
                    Text(L10n.tr("OAuth 授权"))
                }
            }

            if let status = viewModel.statusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundColor(SettingsPalette.muted)
            }

            HStack {
                Spacer()
                Button(viewModel.isAuthorizing ? L10n.tr("取消授权") : L10n.tr("取消"), action: close)
            }
        }
        .padding(24)
        .background(SettingsBackdrop())
        .textFieldStyle(.roundedBorder)
        .tint(SettingsPalette.accent)
        .frame(width: 560, height: 430)
    }

    private func close() {
        if viewModel.isAuthorizing {
            viewModel.cancelAuthorization()
        }
        onClose()
    }
}

import SwiftUI

/// Antigravity CLI 登录的独立弹层：避免在账号页顶部插入授权条推动列表，
/// 同时保留授权链接、自动抓取授权码和手动粘贴兜底。
struct AntigravityLoginSheet: View {
    @ObservedObject var viewModel: GeminiAccountViewModel

    private var bannerState: AccountAuthBannerState {
        AccountAuthBannerState(
            title: L10n.tr("在浏览器完成授权；OneBoard 会尝试自动复制并提交授权码，也可手动粘贴（60 秒内）"),
            authorizationURL: viewModel.antigravityAuthorizationURL,
            codePlaceholder: L10n.tr("粘贴授权码"),
            onSubmitCode: { viewModel.submitAntigravityAuthCode($0) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                AIVendorBadgeView(brand: .antigravity, size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.tr("登录 Antigravity"))
                        .font(.system(size: 16, weight: .semibold))
                    Text(L10n.tr("完成浏览器授权后，OneBoard 会自动把授权码交给命令行；也可以手动粘贴。"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            AccountAuthBannerView(state: bannerState)

            if viewModel.antigravityAuthorizationURL == nil {
                Text(L10n.tr("正在打开浏览器…"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            if let error = viewModel.antigravityStatusError, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(OneBoardColors.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button(L10n.tr("取消登录"), role: .cancel) {
                    viewModel.cancelAntigravityLogin()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(SettingsBackdrop())
        .interactiveDismissDisabled()
    }
}

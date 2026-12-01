import AppKit
import SwiftUI

/// Antigravity CLI 登录的独立弹层：单行状态 + 浏览器授权/手动授权码卡片。
struct AntigravityLoginSheet: View {
    @ObservedObject var viewModel: GeminiAccountViewModel
    @State private var authCode = ""
    @State private var copiedLink = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                AIVendorBadgeView(brand: .antigravity, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.tr("登录 Antigravity"))
                        .font(.system(size: 15, weight: .semibold))
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(statusText)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }

            SettingsCard {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text(L10n.tr("浏览器授权"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.tr("打开授权页")) {
                            if let url = viewModel.antigravityAuthorizationURL {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(SettingsActionStyle())
                        .disabled(viewModel.antigravityAuthorizationURL == nil)

                        Button {
                            guard let url = viewModel.antigravityAuthorizationURL else { return }
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(url.absoluteString, forType: .string)
                            copiedLink = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                                copiedLink = false
                            }
                        } label: {
                            Image(systemName: copiedLink ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: InterfaceMetrics.controlHeight, height: InterfaceMetrics.controlHeight)
                        }
                        .buttonStyle(SettingsActionStyle())
                        .disabled(viewModel.antigravityAuthorizationURL == nil)
                        .help(L10n.tr("复制授权链接"))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)

                    Divider().opacity(0.45).padding(.horizontal, 14)

                    HStack(spacing: 8) {
                        TextField(L10n.tr("粘贴授权码（60 秒内）"), text: $authCode)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 10)
                            .frame(height: InterfaceMetrics.controlHeight)
                            .background(
                                RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous)
                                    .fill(SettingsPalette.canvas)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous)
                                    .strokeBorder(SettingsPalette.border, lineWidth: 1)
                            )
                            .onSubmit {
                                submitIfReady()
                            }

                        Button(L10n.tr("提交")) {
                            submitIfReady()
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                        .disabled(authCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                }
            }

            if let error = viewModel.antigravityStatusError, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(OneBoardColors.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button(L10n.tr("取消"), role: .cancel) {
                    viewModel.cancelAntigravityLogin()
                }
                .buttonStyle(SettingsActionStyle())
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(SettingsBackdrop())
        .interactiveDismissDisabled()
    }

    private var statusText: String {
        if copiedLink {
            return L10n.tr("已复制授权链接")
        }
        if viewModel.antigravityAuthorizationURL == nil {
            return L10n.tr("正在打开浏览器…")
        }
        return L10n.tr("等待浏览器完成授权…")
    }

    private func submitIfReady() {
        let trimmed = authCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        viewModel.submitAntigravityAuthCode(trimmed)
    }
}

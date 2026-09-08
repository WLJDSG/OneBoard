import AppKit
import SwiftUI
import Translation

struct TranslationPanelView: View {
    @ObservedObject private var providers = AIModelSwitcherViewModel.shared
    @ObservedObject var viewModel: TranslationPanelViewModel
    let onTranslate: () -> Void
    let onSelectService: (TranslationServiceType) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Header — 可拖拽
            header


            // 内容区
            VStack(alignment: .leading, spacing: 12) {
                serviceBar
                languageBar
                sourceSection
                translationSection
                statusBar
                actionBar
            }
            .padding(.horizontal, InterfaceMetrics.panelInset)
            .padding(.bottom, InterfaceMetrics.panelInset)
        }
        .translationTask(viewModel.appleTranslationConfiguration) { session in
            await viewModel.translateWithAppleSession(session)
        }
        .frame(minWidth: 520, maxWidth: 560, minHeight: 480, maxHeight: 700)
        .featurePanelStyle()
    }

    // MARK: - Header

    private var header: some View {
        FeaturePanelHeader(title: "翻译", subtitle: "输入原文，选择语言后翻译", icon: "globe") {
            FeaturePanelIconButton(icon: "xmark", title: "关闭", action: onClose)
        }
        .background(TranslationPanelDragHandle())
    }

    private var serviceBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("翻译服务", selection: Binding(get: { viewModel.translationServiceType }, set: onSelectService)) {
                Text("Apple").tag(TranslationServiceType.apple)
                Text("Google").tag(TranslationServiceType.google)
                Text("AI 模型").tag(TranslationServiceType.deepSeek)
            }.pickerStyle(.segmented).labelsHidden().disabled(viewModel.isTranslating)
            if viewModel.translationServiceType == .deepSeek {
                AIConfiguredModelPicker(selection: Binding(get: { viewModel.selectedProviderID }, set: { value in
                    Task { await viewModel.selectProvider(value) }
                })).disabled(viewModel.isTranslating)
            }
        }
    }

    // MARK: - Language Bar

    private var languageBar: some View {
        HStack(spacing: 8) {
            Picker("源语言", selection: $viewModel.sourceLanguage) {
                ForEach(TranslationLanguage.sourceOptions) { lang in
                    Text(lang.displayName).tag(lang)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .disabled(viewModel.isTranslating)

            Button {
                viewModel.swapLanguages()
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(FeatureSelectionStyle(selected: false))
            .disabled(viewModel.sourceLanguage == .auto || viewModel.isTranslating)
            .help("交换语言")

            Image(systemName: "arrow.right")
                .font(.system(size: 11))
                .foregroundColor(FeaturePalette.secondary)

            Picker("目标语言", selection: $viewModel.targetLanguage) {
                ForEach(TranslationLanguage.targetOptions) { lang in
                    Text(lang.displayName).tag(lang)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .disabled(viewModel.isTranslating)

            Spacer()
        }
    }

    // MARK: - Source

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("原文")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(FeaturePalette.secondary)

                Spacer()
                if !viewModel.sourceText.isEmpty {
                    Button("清空") { viewModel.clearSourceText() }
                        .buttonStyle(FeatureSelectionStyle(selected: false))
                        .font(.system(size: 11))
                        .foregroundColor(FeaturePalette.secondary)
                }
            }
            TextEditor(text: $viewModel.sourceText)
                .font(.system(size: 14))
                .scrollContentBackground(.hidden)
                .background(FeaturePalette.surface)
                .clipShape(RoundedRectangle(cornerRadius: OneBoardRadius.lg))
                .overlay(
                    RoundedRectangle(cornerRadius: OneBoardRadius.lg)
                        .stroke(FeaturePalette.border, lineWidth: 1)
                )
                .frame(minHeight: 80)
        }
    }

    // MARK: - Translation

    private var translationSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("译文")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(FeaturePalette.secondary)


            if viewModel.isTranslating {
                HStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.6)
                    Text("正在翻译...")
                        .font(.system(size: 13))
                        .foregroundColor(FeaturePalette.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 80, alignment: .center)
                .background(FeaturePalette.surface)
                .clipShape(RoundedRectangle(cornerRadius: OneBoardRadius.lg))
                .overlay(
                    RoundedRectangle(cornerRadius: OneBoardRadius.lg)
                        .stroke(FeaturePalette.border, lineWidth: 1)
                )
            } else {
                ScrollView {
                    Text(displayedTranslation)
                        .font(.system(size: 14))
                        .foregroundColor(viewModel.translatedText.isEmpty ? FeaturePalette.secondary : FeaturePalette.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .background(FeaturePalette.surface)
                .clipShape(RoundedRectangle(cornerRadius: OneBoardRadius.lg))
                .overlay(
                    RoundedRectangle(cornerRadius: OneBoardRadius.lg)
                        .stroke(FeaturePalette.border, lineWidth: 1)
                )
                .frame(minHeight: 80)
            }
        }
    }

    private var displayedTranslation: String {
        viewModel.translatedText.isEmpty ? "翻译结果将显示在这里" : viewModel.translatedText
    }

    // MARK: - Status

    private var statusBar: some View {
        Group {
            if let error = viewModel.errorMessage {
                ScrollView {
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundColor(OneBoardColors.destructive)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 44)
            } else {
                Text(serviceHint)
                    .font(.system(size: 11))
                    .foregroundColor(FeaturePalette.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var serviceHint: String {
        switch viewModel.translationServiceType {
        case .apple: return "使用系统翻译 · 支持离线"
        case .google: return "Google 翻译 · 免费、无需 API Key"
        case .deepSeek: return "已配置 API · 使用所选供应商的默认模型"
        }
    }

    // MARK: - Actions

    private var actionBar: some View {
        HStack(spacing: 8) {
            Button(action: onTranslate) {
                Label("翻译", systemImage: "arrow.clockwise")
            }
            .buttonStyle(SettingsActionStyle(prominent: true))
            .disabled(viewModel.isTranslating || !hasSourceText || (viewModel.translationServiceType == .deepSeek && !providers.configuredToolProfiles.contains { $0.id.uuidString == viewModel.selectedProviderID }))

            Spacer()

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(viewModel.sourceText, forType: .string)
            } label: {
                Label("复制原文", systemImage: "doc.on.doc")
            }
            .buttonStyle(SettingsActionStyle())
            .disabled(viewModel.sourceText.isEmpty)

            Button {
                viewModel.copyTranslatedText()
            } label: {
                Label("复制译文", systemImage: "doc.on.clipboard")
            }
            .buttonStyle(SettingsActionStyle())
            .disabled(viewModel.translatedText.isEmpty)
        }
    }

    private var hasSourceText: Bool {
        !viewModel.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

import AppKit
import SwiftUI
import Translation

struct TranslationPanelView: View {
    @ObservedObject var viewModel: TranslationPanelViewModel
    let onTranslate: () -> Void
    let onSelectService: (TranslationServiceType) -> Void
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var sourceFocused: Bool
    @State private var showsProgress = false
    @State private var copied: String?

    var body: some View {
        VStack(spacing: 0) {
            headerBar
                .background(TranslationPanelDragHandle())
            Divider().opacity(0.5)
            VStack(spacing: 12) {
                controlBar
                sourceSection
                translationSection
                footer
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        .translationTask(viewModel.appleTranslationConfiguration) { session in
            await viewModel.translateWithAppleSession(session)
        }
        .task(id: viewModel.isTranslating) {
            showsProgress = false
            guard viewModel.isTranslating else { return }
            do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return }
            guard !Task.isCancelled, viewModel.isTranslating else { return }
            showsProgress = true
        }
        .task(id: copied) {
            guard copied != nil else { return }
            do { try await Task.sleep(nanoseconds: 1_200_000_000) } catch { return }
            copied = nil
        }
        .frame(minWidth: 540, minHeight: 540)
        .featurePanelStyle()
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                SettingsBadgeIcon(symbol: "character.bubble", color: FeaturePalette.accent, size: 26)
                Text(L10n.tr("翻译"))
                    .font(.system(size: 14, weight: .semibold))
            }

            Spacer(minLength: 8)

            SettingsSegmentedPicker(
                selection: Binding(get: { viewModel.translationServiceType }, set: onSelectService),
                options: [
                    SettingsPickerOption(TranslationServiceType.apple, L10n.tr("Apple 翻译")),
                    SettingsPickerOption(TranslationServiceType.google, L10n.tr("Google 翻译")),
                    SettingsPickerOption(TranslationServiceType.deepSeek, L10n.tr("AI 翻译")),
                ],
                compact: true
            )
            .disabled(viewModel.isTranslating)

            FeaturePanelIconButton(icon: "xmark", title: L10n.tr("关闭"), action: onClose)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var controlBar: some View {
        HStack(spacing: 8) {
            SettingsDropdownPicker(
                selection: Binding(get: { viewModel.sourceLanguage }, set: viewModel.selectSourceLanguage),
                options: TranslationLanguage.sourceOptions.map { SettingsPickerOption($0, L10n.tr($0.displayName)) },
                width: 118,
                compact: true
            )
            FeaturePanelIconButton(icon: "arrow.left.arrow.right", title: L10n.tr("交换原文与译文")) { viewModel.swapLanguages() }
                .disabled(viewModel.sourceLanguage == .auto || viewModel.translatedText.isEmpty || viewModel.isTranslating)
            SettingsDropdownPicker(
                selection: Binding(get: { viewModel.targetLanguage }, set: viewModel.selectTargetLanguage),
                options: TranslationLanguage.targetOptions.map { SettingsPickerOption($0, L10n.tr($0.displayName)) },
                width: 126,
                compact: true
            )

            Spacer(minLength: 6)

            if viewModel.translationServiceType == .deepSeek {
                PluginAIModelPicker(
                    selection: Binding(get: { viewModel.selectedProviderID }, set: { value in
                        Task { await viewModel.selectProvider(value) }
                    }),
                    compact: true
                )
                .controlSize(.small)
                .frame(maxWidth: 210)
            }
        }
        .frame(height: 32)
        .controlSize(.regular)
    }

    private var sourceSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(L10n.tr("原文")).font(.system(size: 12, weight: .semibold))
                Text(L10n.format("%@ 字符", String(describing: viewModel.sourceText.count))).font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                copyButton(field: L10n.tr("原文"), enabled: !viewModel.sourceText.isEmpty) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(viewModel.sourceText, forType: .string)
                }
                FeaturePanelIconButton(icon: "trash", title: L10n.tr("清空原文")) { viewModel.clearSourceText() }.disabled(viewModel.sourceText.isEmpty)
            }.padding(.horizontal, 12).frame(height: 38)
            Divider()
            TextEditor(text: Binding(get: { viewModel.sourceText }, set: viewModel.editSourceText))
                .font(.system(size: 13.5)).lineSpacing(5)
                .scrollContentBackground(.hidden).focused($sourceFocused)
                .padding(12).frame(minHeight: 112, maxHeight: .infinity)
                .accessibilityLabel(L10n.tr("翻译原文"))
        }
        .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(sourceFocused ? FeaturePalette.accent.opacity(0.5) : FeaturePalette.border))
    }

    private var translationSection: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.tr("译文")).font(.system(size: 12, weight: .semibold))
                if showsProgress { ProgressView().controlSize(.small).transition(.opacity) }
                Spacer()
                copyButton(field: L10n.tr("译文"), enabled: !viewModel.translatedText.isEmpty && !viewModel.isTranslating) { viewModel.copyTranslatedText() }
            }.padding(.horizontal, 12).frame(height: 38)
            Divider()
            ZStack {
                if viewModel.translatedText.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "text.bubble").font(.system(size: 24, weight: .light))
                        Text(showsProgress ? L10n.tr("正在翻译…") : L10n.tr("译文将在这里呈现")).font(.system(size: 12))
                    }.foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        Text(viewModel.translatedText).font(.system(size: 14)).lineSpacing(5).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    }.opacity(viewModel.isTranslating ? 0.45 : 1)
                }
            }.frame(minHeight: 140, maxHeight: .infinity)
        }
        .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FeaturePalette.border))
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: showsProgress)
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: viewModel.isTranslating)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(serviceHint).font(.system(size: 11)).foregroundStyle(.secondary)
                    Text(L10n.tr("⌘↩ 翻译")).font(.system(size: 10)).foregroundStyle(.tertiary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if viewModel.isTranslating {
                    Button(L10n.tr("取消")) { viewModel.cancelTranslation() }.buttonStyle(SettingsActionStyle())
                }
                Button(action: onTranslate) { Label(L10n.tr("翻译"), systemImage: "arrow.right") }
                    .buttonStyle(SettingsActionStyle(prominent: true)).keyboardShortcut(.return, modifiers: .command)
                    .disabled(viewModel.isTranslating || viewModel.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (viewModel.translationServiceType == .deepSeek && !PluginAIBridge.isSelectionAvailable(viewModel.selectedProviderID)))
            }
            // 只有真实错误才占用空间，正常状态将底部空间归还文本区。
            if let error = viewModel.errorMessage {
                ScrollView {
                    Label(error, systemImage: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(.red)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 30)
            }
        }
    }

    private func copyButton(field: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            copied = field
        } label: {
            Label(copied == field ? L10n.tr("已复制") : L10n.tr("复制"), systemImage: copied == field ? "checkmark" : "doc.on.doc")
                .font(.system(size: 11)).frame(width: 62)
        }.buttonStyle(.borderless).disabled(!enabled).accessibilityLabel(L10n.format("复制%@", String(describing: field)))
    }

    private var serviceHint: String {
        switch viewModel.translationServiceType {
        case .apple: return L10n.tr("Apple 系统翻译")
        case .google: return L10n.tr("Google 翻译")
        case .deepSeek:
            switch PluginAIBridge.loadModelCatalog() {
            case .pluginDisabled:
                return L10n.tr("需启用「AI 模型与账号中心」插件")
            case .noModelsConfigured:
                return L10n.tr("尚未配置可用 AI 模型")
            case .ready:
                return L10n.tr("使用所选 AI 模型")
            }
        }
    }
}

import OneBoardCore
import OneBoardDesignSystem
import SwiftUI

struct JWTOptionsView: View {
    @ObservedObject var model: TextToolsViewModel
    @State private var showsKey = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                SettingsSegmentedPicker(
                    selection: $model.jwtMode,
                    options: JWTMode.allCases.map { SettingsPickerOption($0, L10n.tr($0.rawValue)) },
                    compact: true
                )
                Spacer(minLength: 0)
            }
            if model.jwtMode != .decode {
                ToolParameterSection(title: model.jwtMode == .generate ? L10n.tr("签名参数") : L10n.tr("验证参数"), detail: "") {
                    HStack {
                        HStack(spacing: 8) {
                            Text(model.jwtMode == .generate ? L10n.tr("签名算法") : L10n.tr("预期算法"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            SettingsDropdownPicker(
                                selection: $model.jwtAlgorithm,
                                options: JWTAlgorithm.allCases.map { SettingsPickerOption($0, L10n.tr($0.rawValue)) },
                                width: nil,
                                compact: true
                            )
                        }
                        Spacer()
                        if model.jwtAlgorithm.hmac {
                            HStack(spacing: 8) {
                                Text(L10n.tr("密钥格式"))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                                SettingsDropdownPicker(
                                    selection: $model.jwtKeyFormat,
                                    options: BinaryFormat.allCases.map { SettingsPickerOption($0, L10n.tr($0.rawValue)) },
                                    width: nil,
                                    compact: true
                                )
                            }
                        }
                    }
                    Divider()
                    if model.jwtAlgorithm.hmac {
                        Text(L10n.tr("共享密钥")).font(.system(size: 11, weight: .medium))
                        HStack(spacing: 6) {
                            SecretKeyField(text: $model.key, revealed: showsKey).frame(height: 30)
                            Button { showsKey.toggle() } label: {
                                Image(systemName: showsKey ? "eye.slash" : "eye")
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain)
                            .help(L10n.tr(showsKey ? "隐藏密钥" : "显示密钥"))
                            .accessibilityLabel(L10n.tr(showsKey ? "隐藏密钥" : "显示密钥"))
                        }
                    } else {
                        Text(model.jwtMode == .generate ? L10n.tr("签名私钥 · PEM 或 DER Base64（未加密）") : L10n.tr("验签公钥 · PEM 或 DER Base64")).font(.system(size: 11, weight: .medium))
                        TextEditor(text: $model.key).font(.system(.caption, design: .monospaced))
                            .frame(height: 64).padding(6)
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(FeaturePalette.border))
                            .accessibilityLabel(model.jwtMode == .generate ? L10n.tr("签名私钥 PEM 或 DER Base64") : L10n.tr("验签公钥 PEM 或 DER Base64"))
                    }
                }
            }
        }
        .onDisappear { showsKey = false }
    }
}

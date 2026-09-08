import SwiftUI

struct JWTOptionsView: View {
    @ObservedObject var model: TextToolsViewModel
    @State private var showsKey = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Picker(L10n.tr("处理方式"), selection: $model.jwtMode) {
                    ForEach(JWTMode.allCases) { Text(L10n.tr($0.rawValue)).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 300)
                Text(model.jwtMode == .generate ? L10n.tr("输入 Payload JSON，在本机签名") : model.jwtMode == .verify ? L10n.tr("使用指定算法和密钥验证") : L10n.tr("查看 Header 与 Payload，不验证签名"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            if model.jwtMode != .decode {
                ToolParameterSection(title: model.jwtMode == .generate ? L10n.tr("签名参数") : L10n.tr("验证参数"), detail: model.jwtMode == .generate ? L10n.tr("Header 自动包含 alg 与 typ: JWT") : L10n.tr("算法须与可信配置一致")) {
                    HStack {
                        Picker(model.jwtMode == .generate ? L10n.tr("签名算法") : L10n.tr("预期算法"), selection: $model.jwtAlgorithm) {
                            ForEach(JWTAlgorithm.allCases) { Text(L10n.tr($0.rawValue)).tag($0) }
                        }.frame(width: 220)
                        Spacer()
                        if model.jwtAlgorithm.hmac {
                            Picker(L10n.tr("密钥格式"), selection: $model.jwtKeyFormat) {
                                ForEach(BinaryFormat.allCases) { Text(L10n.tr($0.rawValue)).tag($0) }
                            }.frame(width: 190)
                        }
                    }
                    Divider()
                    if model.jwtAlgorithm.hmac {
                        Text(L10n.tr("共享密钥")).font(.system(size: 11, weight: .medium))
                        HStack(spacing: 6) {
                            Group {
                                if showsKey {
                                    TextField(L10n.tr("输入用于签发 JWT 的共享密钥"), text: $model.key)
                                } else {
                                    SecureField(L10n.tr("输入用于签发 JWT 的共享密钥"), text: $model.key)
                                }
                            }.textFieldStyle(.roundedBorder)
                            Button { showsKey.toggle() } label: {
                                Image(systemName: showsKey ? "eye.slash" : "eye")
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain)
                            .help(L10n.tr(showsKey ? "隐藏密钥" : "显示密钥"))
                            .accessibilityLabel(L10n.tr(showsKey ? "隐藏密钥" : "显示密钥"))
                        }
                        Text(L10n.tr("普通文本选 UTF-8；十六进制选 Hex；已编码密钥选 Base64 / Base64URL。"))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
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

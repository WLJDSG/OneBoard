import SwiftUI

struct JWTOptionsView: View {
    @ObservedObject var model: TextToolsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Picker("处理方式", selection: $model.jwtVerify) {
                    Text("只解码").tag(false)
                    Text("验证签名").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
                Text(model.jwtVerify ? "使用指定算法和密钥验证" : "查看 Header 与 Payload，不验证签名")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            if model.jwtVerify {
                ToolParameterSection(title: "验证参数", detail: "算法须与可信配置一致") {
                    HStack {
                        Picker("预期算法", selection: $model.jwtAlgorithm) {
                            ForEach(JWTAlgorithm.allCases) { Text($0.rawValue).tag($0) }
                        }.frame(width: 220)
                        Spacer()
                        if model.jwtAlgorithm.hmac {
                            Picker("密钥格式", selection: $model.cryptoOptions.keyFormat) {
                                ForEach(BinaryFormat.allCases) { Text($0.rawValue).tag($0) }
                            }.frame(width: 190)
                        }
                    }
                    Divider()
                    if model.jwtAlgorithm.hmac {
                        Text("共享密钥").font(.system(size: 11, weight: .medium))
                        SecureField("输入用于签发 JWT 的共享密钥", text: $model.key)
                            .textFieldStyle(.roundedBorder)
                    } else {
                        Text("验签公钥 · PEM 或 DER Base64").font(.system(size: 11, weight: .medium))
                        TextEditor(text: $model.key).font(.system(.caption, design: .monospaced))
                            .frame(height: 64).padding(6)
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(FeaturePalette.border))
                            .accessibilityLabel("验签公钥 PEM 或 DER Base64")
                    }
                }
            }
        }
    }
}

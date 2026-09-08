import SwiftUI

struct JWTOptionsView: View {
    @ObservedObject var model: TextToolsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Picker("处理方式", selection: $model.jwtMode) {
                    ForEach(JWTMode.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 300)
                Text(model.jwtMode == .generate ? "输入 Payload JSON，在本机签名" : model.jwtMode == .verify ? "使用指定算法和密钥验证" : "查看 Header 与 Payload，不验证签名")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            if model.jwtMode != .decode {
                ToolParameterSection(title: model.jwtMode == .generate ? "签名参数" : "验证参数", detail: model.jwtMode == .generate ? "Header 自动包含 alg 与 typ: JWT" : "算法须与可信配置一致") {
                    HStack {
                        Picker(model.jwtMode == .generate ? "签名算法" : "预期算法", selection: $model.jwtAlgorithm) {
                            ForEach(JWTAlgorithm.allCases) { Text($0.rawValue).tag($0) }
                        }.frame(width: 220)
                        Spacer()
                        if model.jwtAlgorithm.hmac {
                            Picker("密钥格式", selection: $model.jwtKeyFormat) {
                                ForEach(BinaryFormat.allCases) { Text($0.rawValue).tag($0) }
                            }.frame(width: 190)
                        }
                    }
                    Divider()
                    if model.jwtAlgorithm.hmac {
                        Text("共享密钥").font(.system(size: 11, weight: .medium))
                        SecureField("输入用于签发 JWT 的共享密钥", text: $model.key)
                            .textFieldStyle(.roundedBorder)
                        Text("普通文本选 UTF-8；十六进制选 Hex；已编码密钥选 Base64 / Base64URL。")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    } else {
                        Text(model.jwtMode == .generate ? "签名私钥 · PEM 或 DER Base64（未加密）" : "验签公钥 · PEM 或 DER Base64").font(.system(size: 11, weight: .medium))
                        TextEditor(text: $model.key).font(.system(.caption, design: .monospaced))
                            .frame(height: 64).padding(6)
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(FeaturePalette.border))
                            .accessibilityLabel(model.jwtMode == .generate ? "签名私钥 PEM 或 DER Base64" : "验签公钥 PEM 或 DER Base64")
                    }
                }
            }
        }
    }
}

import SwiftUI

struct CryptoOptionsView: View {
    @ObservedObject var model: TextToolsViewModel
    private let groups = ["对称加密", "非对称加密", "签名与验签", "消息认证码", "哈希", "编码"]
    private var op: CryptoOperation { model.cryptoOperation }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Picker("操作", selection: $model.cryptoOperation) {
                    ForEach(groups, id: \.self) { group in
                        Section(group) { ForEach(CryptoOperation.allCases.filter { $0.group == group }) { Text($0.rawValue).tag($0) } }
                    }
                }
                if !op.isEncoding {
                    HStack {
                        format("输入", selection: $model.cryptoOptions.inputFormat)
                        if !op.verifies { format("输出", selection: $model.cryptoOptions.outputFormat) }
                    }
                }
                if op.needsKey {
                    if op.asymmetric {
                        Text("密钥：PEM 或 DER 的 Base64，支持 PKCS#1 / PKCS#8 / X.509 公钥").font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $model.key).font(.system(.caption, design: .monospaced)).frame(height: 64)
                            .accessibilityLabel("公钥或私钥")
                        HStack {
                            if !op.isSM2 {
                                Picker("RSA 位数", selection: $model.rsaBits) { ForEach([2048, 3072, 4096], id: \.self) { Text(String($0)).tag($0) } }
                            }
                            Button("生成密钥对") { model.generateKeyPair() }.disabled(model.busy)
                            Text("公钥与私钥显示在结果区").font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        HStack {
                            SecureField("密钥", text: $model.key)
                            format("格式", selection: $model.cryptoOptions.keyFormat)
                        }
                        HStack {
                            if op.rawValue.hasPrefix("AES") {
                                Picker("生成长度", selection: $model.keyBits) { ForEach([128, 192, 256], id: \.self) { Text("\($0) 位").tag($0) } }
                            }
                            Button("生成密钥") {
                                let count = op.rawValue.hasPrefix("SM4") ? 16 : op.rawValue.hasPrefix("AES") ? model.keyBits / 8 : 32
                                model.cryptoOptions.keyFormat = .base64
                                model.key = TextToolService.generateKey(bytes: count)
                            }
                            Button("复制密钥") { copy(model.key) }.disabled(model.key.isEmpty)
                        }
                    }
                }
                if op.needsIV {
                    ivField(bytes: 16)
                    if !op.rawValue.contains("CTR") { Toggle("PKCS#7 Padding（关闭使用 NoPadding）", isOn: $model.cryptoOptions.padding) }
                    else { Text("CTR 使用 NoPadding；密钥 + IV 不可重复使用。").font(.caption).foregroundStyle(.secondary) }
                }
                if op == .sm4ECBEncrypt || op == .sm4ECBDecrypt { Toggle("PKCS#7 Padding（关闭使用 NoPadding）", isOn: $model.cryptoOptions.padding) }
                if op.isAEAD {
                    TextField("AAD（可选，UTF-8）", text: $model.cryptoOptions.aad)
                    Toggle("分离 Nonce / 密文 / Tag（互操作模式）", isOn: $model.cryptoOptions.separateAEAD)
                    if model.cryptoOptions.separateAEAD {
                        ivField(bytes: 12)
                        if op.decrypts { TextField("认证 Tag", text: $model.cryptoOptions.tag) }
                        format("Tag 格式", selection: $model.cryptoOptions.signatureFormat)
                        Text("同一密钥下每次加密必须使用不同 Nonce。").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if op.verifies {
                    TextField("待验证签名", text: $model.cryptoOptions.signature)
                    format("签名格式", selection: $model.cryptoOptions.signatureFormat)
                }
                if op.isSM2 && (op.signs || op.verifies) { TextField("SM2 用户 ID", text: $model.cryptoOptions.sm2ID) }
                Text(help).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.trailing, 4)
        }.scrollIndicators(.visible)
            .frame(height: op.isEncoding || op.isHash ? 80 : 230)
    }
    private var help: String {
        if op.signs || op.verifies { return "签名：私钥；验签：公钥。RSA-PSS 使用 SHA-256、MGF1-SHA256、32 字节盐；SM2 使用 SM3 和指定用户 ID，签名为 DER。" }
        if op == .rsaPKCS1Encrypt || op == .rsaPKCS1Decrypt { return "RSA PKCS#1 v1.5 仅用于旧系统联调；优先使用 OAEP。" }
        if op.rawValue.contains("CTR") { return "CTR 不提供完整性校验。密钥/IV 长度以解码后的字节数为准。" }
        return op.help
    }
    private func format(_ title: String, selection: Binding<BinaryFormat>) -> some View {
        Picker(title, selection: selection) { ForEach(BinaryFormat.allCases) { Text($0.rawValue).tag($0) } }
    }
    private func ivField(bytes: Int) -> some View {
        HStack {
            TextField(bytes == 12 ? "Nonce（12 字节）" : "IV（16 字节）", text: $model.iv)
            format("格式", selection: $model.cryptoOptions.ivFormat)
            Button("随机") {
                model.cryptoOptions.ivFormat = .base64
                model.iv = TextToolService.generateKey(bytes: bytes)
            }
        }
    }
    private func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
}

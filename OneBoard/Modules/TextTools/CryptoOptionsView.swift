import SwiftUI

struct CryptoOptionsView: View {
    @ObservedObject var model: TextToolsViewModel
    private var algorithm: CryptoAlgorithm { model.cryptoAlgorithm }
    @State private var showEncodingHelp = false
    @State private var showBusy = false
    @State private var showAdvanced = false
    private var op: CryptoOperation { model.cryptoOperation }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
            Picker(L10n.tr("分类"), selection: Binding(get: { algorithm.category }, set: { category in
                if let first = CryptoAlgorithm.all.first(where: { $0.category == category }) { model.cryptoOperation = first.forward }
            })) {
                ForEach(CryptoCategory.allCases) { Text(L10n.tr($0.rawValue)).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().controlSize(.regular).frame(width: 280)
                Spacer()
                // 预留固定位置，执行中不改变格式栏宽度或触发换行。
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Button(L10n.tr("取消")) { model.invalidate() }.buttonStyle(.borderless)
                }.frame(width: 70, height: 24)
                    .opacity(showBusy ? 1 : 0).allowsHitTesting(showBusy).accessibilityHidden(!showBusy)
            }
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { algorithmSelector; Spacer(minLength: 8); actions }
                    VStack(alignment: .leading, spacing: 10) {
                        algorithmSelector
                        HStack { Spacer(); actions }
                    }
                }
                if op.isEncoding {
                    HStack(spacing: 6) {
                        Button { showEncodingHelp.toggle() } label: { Image(systemName: "info.circle") }
                            .buttonStyle(.borderless).accessibilityLabel(L10n.tr("编码说明"))
                            .popover(isPresented: $showEncodingHelp) { Text(L10n.tr(op.help)).font(.caption).padding(16).frame(width: 300) }
                        Text(L10n.tr(algorithm.encodingHelp)).font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Divider()
                    formats
                    if op.isHash { Text(L10n.tr(op.help)).font(.caption).foregroundStyle(.secondary) }
                }
            }.padding(12).background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FeaturePalette.border))
            if !op.isEncoding && !op.isHash { parameters }
        }.onChange(of: algorithm.id) { _, _ in showAdvanced = false }
        .task(id: model.busy) {
            showBusy = false
            guard model.busy else { return }
            // 快速本地转换不闪现进度圈和禁用色；耗时操作仍可取消。
            do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return }
            guard !Task.isCancelled, model.busy else { return }
            showBusy = true
        }
    }

    @ViewBuilder private var algorithmSelector: some View {
        if algorithm.category == .encoding {
            HStack(spacing: 5) {
                ForEach(CryptoAlgorithm.all.filter { $0.category == .encoding }) { item in
                    Button(item.title) { if algorithm.id != item.id { model.cryptoOperation = item.forward } }
                        .buttonStyle(SettingsActionStyle(prominent: algorithm.id == item.id))
                        .accessibilityAddTraits(algorithm.id == item.id ? .isSelected : [])
                }
            }.fixedSize(horizontal: true, vertical: false)
        } else {
            Picker(L10n.tr("算法"), selection: Binding(get: { algorithm.id }, set: { model.cryptoOperation = $0 })) {
                ForEach(CryptoAlgorithm.all.filter { $0.category == algorithm.category }) { item in
                    Text(item.title).tag(item.id)
                }
            }.frame(width: 260)
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button(L10n.tr(algorithm.forwardTitle)) { model.runCrypto(algorithm.forward) }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(showBusy || model.input.isEmpty)
            if let backward = algorithm.backward {
                Button(L10n.tr(algorithm.backwardTitle)) { model.runCrypto(backward) }
                    .buttonStyle(SettingsActionStyle())
                    .keyboardShortcut(.return, modifiers: [.command, .shift])
                    .disabled(showBusy || model.input.isEmpty)
            }
        }.fixedSize(horizontal: true, vertical: false)
    }

    private var formats: some View {
        HStack(spacing: 24) {
            if algorithm.category == .encryption {
                format(L10n.tr("明文格式"), selection: op.decrypts ? $model.cryptoOptions.outputFormat : $model.cryptoOptions.inputFormat)
                format(L10n.tr("密文格式"), selection: op.decrypts ? $model.cryptoOptions.inputFormat : $model.cryptoOptions.outputFormat)
            } else {
                format(L10n.tr("输入格式"), selection: $model.cryptoOptions.inputFormat)
                format(algorithm.category == .signature ? L10n.tr("签名输出") : L10n.tr("结果格式"), selection: $model.cryptoOptions.outputFormat)
            }
            Spacer(minLength: 0)
        }
    }

    private var parameters: some View {
        ToolParameterSection(title: algorithm.category == .signature ? L10n.tr("签名与验签参数") : L10n.tr("密钥与参数"),
                             detail: op.asymmetric ? (algorithm.category == .signature ? L10n.tr("签名用私钥，验签用公钥") : L10n.tr("加密用公钥，解密用私钥")) : L10n.tr("仅在本机使用")) {
            if op.asymmetric {
                Text(L10n.tr("密钥 · PEM 或 DER Base64")).font(.system(size: 11, weight: .medium))
                TextEditor(text: $model.key).font(.system(.caption, design: .monospaced))
                    .frame(height: 56).padding(6)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(FeaturePalette.border))
                    .accessibilityLabel(L10n.tr("公钥或私钥"))
            } else {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.tr("密钥")).font(.system(size: 11, weight: .medium))
                        SecureField(L10n.tr("输入密钥"), text: $model.key).textFieldStyle(.roundedBorder)
                    }
                    format(L10n.tr("密钥格式"), selection: $model.cryptoOptions.keyFormat)
                }
            }
            if op.needsIV {
                Divider()
                ivField(bytes: 16)
            }
            if algorithm.category == .signature {
                Divider()
                HStack(spacing: 16) {
                    TextField(L10n.tr("待验证签名（仅验签时填写）"), text: $model.cryptoOptions.signature).textFieldStyle(.roundedBorder)
                    format(L10n.tr("签名格式"), selection: $model.cryptoOptions.signatureFormat)
                }
            }
            Divider()
            DisclosureGroup(isExpanded: $showAdvanced) {
                ScrollView {
                    advancedParameters.padding(.top, 10)
                }.frame(height: 170)
            } label: {
                Text(model.cryptoOptions.separateAEAD && op.isAEAD ? L10n.tr("高级选项 · 已启用分离模式") : L10n.tr("高级选项"))
                    .font(.system(size: 11, weight: .medium))
            }
        }
    }

    private var advancedParameters: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.tr("密钥生成")).font(.system(size: 11, weight: .semibold))
            HStack {
                if op.asymmetric {
                    if !op.isSM2 {
                        Picker(L10n.tr("RSA 位数"), selection: $model.rsaBits) {
                            ForEach([2048, 3072, 4096], id: \.self) { Text(String($0)).tag($0) }
                        }.frame(width: 190)
                    }
                    Button(L10n.tr("生成密钥对")) { model.generateKeyPair() }.disabled(model.busy)
                    Text(L10n.tr("密钥对显示在结果区")).font(.caption).foregroundStyle(.secondary)
                } else {
                    if op.rawValue.hasPrefix("AES") {
                        Picker(L10n.tr("长度"), selection: $model.keyBits) {
                            ForEach([128, 192, 256], id: \.self) { Text(L10n.format("%@ 位", String(describing: $0))).tag($0) }
                        }.frame(width: 170)
                    }
                    Button(L10n.tr("生成密钥")) {
                        let count = op.rawValue.hasPrefix("SM4") ? 16 : op.rawValue.hasPrefix("AES") ? model.keyBits / 8 : 32
                        model.cryptoOptions.keyFormat = .base64
                        model.key = TextToolService.generateKey(bytes: count)
                    }
                    Button(L10n.tr("复制密钥")) { copy(model.key) }.disabled(model.key.isEmpty)
                }
                Spacer(minLength: 0)
            }
            if op.needsIV && !op.rawValue.contains("CTR") || op == .sm4ECBEncrypt || op == .sm4ECBDecrypt {
                Toggle(L10n.tr("PKCS#7 Padding（关闭使用 NoPadding）"), isOn: $model.cryptoOptions.padding)
            }
            if op.isAEAD {
                Divider()
                TextField(L10n.tr("AAD（可选，UTF-8）"), text: $model.cryptoOptions.aad).textFieldStyle(.roundedBorder)
                Toggle(L10n.tr("分离 Nonce / 密文 / Tag"), isOn: $model.cryptoOptions.separateAEAD)
                if model.cryptoOptions.separateAEAD {
                    ivField(bytes: 12)
                    HStack {
                        TextField(L10n.tr("认证 Tag（解密时填写）"), text: $model.cryptoOptions.tag).textFieldStyle(.roundedBorder)
                        format(L10n.tr("Tag 格式"), selection: $model.cryptoOptions.signatureFormat)
                    }
                }
            }
            if op.isSM2 && algorithm.category == .signature {
                TextField(L10n.tr("SM2 用户 ID"), text: $model.cryptoOptions.sm2ID).textFieldStyle(.roundedBorder)
            }
            Text(help).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var help: String {
        if op.signs || op.verifies { return L10n.tr("签名：私钥；验签：公钥。RSA-PSS 使用 SHA-256、MGF1-SHA256、32 字节盐；SM2 使用 SM3 和指定用户 ID，签名为 DER。") }
        if op == .rsaPKCS1Encrypt || op == .rsaPKCS1Decrypt { return L10n.tr("RSA PKCS#1 v1.5 仅用于旧系统联调；优先使用 OAEP。") }
        if op.rawValue.contains("CTR") { return L10n.tr("CTR 不提供完整性校验。密钥/IV 长度以解码后的字节数为准。") }
        return op.help
    }
    private func format(_ title: String, selection: Binding<BinaryFormat>) -> some View {
        Picker(title, selection: selection) { ForEach(BinaryFormat.allCases) { Text(L10n.tr($0.rawValue)).tag($0) } }.frame(width: 190)
    }
    private func ivField(bytes: Int) -> some View {
        HStack {
            TextField(bytes == 12 ? L10n.tr("Nonce（12 字节）") : L10n.tr("IV（16 字节）"), text: $model.iv).textFieldStyle(.roundedBorder)
            format(L10n.tr("格式"), selection: $model.cryptoOptions.ivFormat)
            Button(L10n.tr("随机")) {
                model.cryptoOptions.ivFormat = .base64
                model.iv = TextToolService.generateKey(bytes: bytes)
            }
        }
    }
    private func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
}

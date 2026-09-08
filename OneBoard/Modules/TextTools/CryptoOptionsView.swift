import SwiftUI

struct CryptoOptionsView: View {
    @ObservedObject var model: TextToolsViewModel
    private var algorithm: CryptoAlgorithm { model.cryptoAlgorithm }
    @State private var showEncodingHelp = false
    @State private var showBusy = false
    @State private var showAdvanced = false
    @State private var parameterHeight: CGFloat = 190
    @State private var showsKey = false
    @FocusState private var keyFocused: Bool
    private var op: CryptoOperation { model.cryptoOperation }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 4) {
                    ForEach(CryptoCategory.allCases) { category in
                        Button(L10n.tr(category.rawValue)) {
                            if let first = CryptoAlgorithm.all.first(where: { $0.category == category }), algorithm.category != category {
                                model.cryptoOperation = first.forward
                            }
                        }.buttonStyle(SettingsActionStyle(prominent: algorithm.category == category))
                            .accessibilityAddTraits(algorithm.category == category ? .isSelected : [])
                    }
                }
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
                    HStack(alignment: .bottom, spacing: 16) {
                        algorithmSelector
                        if !op.isEncoding { formats }
                        Spacer(minLength: 8)
                        actions
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack { algorithmSelector; Spacer(); actions }
                        if !op.isEncoding { formats }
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
                    if op.isHash || model.cryptoOptions.outputFormat == .hex { Divider() }
                    if op != .md5 && model.cryptoOptions.outputFormat == .hex {
                        Picker(L10n.tr("Hex 字母"), selection: $model.cryptoOptions.uppercaseHex) {
                            Text(L10n.tr("小写")).tag(false)
                            Text(L10n.tr("大写")).tag(true)
                        }.pickerStyle(.segmented).frame(width: 220)
                    }
                    if op == .md5 && model.cryptoOptions.outputFormat == .hex {
                        HStack(spacing: 12) {
                            Text(L10n.tr("MD5 输出")).font(.system(size: 11, weight: .medium))
                            Picker("", selection: $model.cryptoOptions.md5Output) {
                                ForEach(MD5Output.allCases) { Text(L10n.tr($0.rawValue)).tag($0) }
                            }.labelsHidden().frame(width: 140)
                            Text(L10n.tr("16 位取 32 位摘要的中间 16 个字符。"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if op.isHash { Text(L10n.tr(op.help)).font(.caption).foregroundStyle(.secondary) }
                }
            }.padding(12).background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FeaturePalette.border))
            if !op.isEncoding && !op.isHash {
                ScrollView {
                    parameters.fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                            parameterHeight = $0
                        }
                }
                .frame(height: min(190, max(1, parameterHeight)))
            }
        }.onChange(of: algorithm.id) { _, _ in showAdvanced = false; showsKey = false }
        .onDisappear { showsKey = false }
        .sheet(item: $model.generatedKeyPair) { pair in
            GeneratedKeyPairView(pair: pair) { model.key = $0 }
        }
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
            CryptoChoice(title: L10n.tr("算法"), selection: Binding(get: { algorithm.id }, set: { model.cryptoOperation = $0 }),
                options: CryptoAlgorithm.all.filter { $0.category == algorithm.category }.map { ($0.id, $0.title) })
                .frame(width: 210)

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
                HStack(alignment: .bottom, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.tr("密钥")).font(.system(size: 11, weight: .medium))
                        HStack(spacing: 6) {
                            Group {
                                if showsKey { TextField(L10n.tr("输入密钥"), text: $model.key) }
                                else { SecureField(L10n.tr("输入密钥"), text: $model.key) }
                            }.textFieldStyle(.plain).font(.system(size: 12, design: .monospaced))
                                .lineLimit(1).frame(height: 30)
                                .focused($keyFocused).onExitCommand { keyFocused = false }
                            Button { showsKey.toggle() } label: {
                                Image(systemName: showsKey ? "eye.slash" : "eye").frame(width: 30, height: 30)
                            }.buttonStyle(.plain)
                                .help(L10n.tr(showsKey ? "隐藏密钥" : "显示密钥"))
                                .accessibilityLabel(L10n.tr(showsKey ? "隐藏密钥" : "显示密钥"))
                        }.frame(height: 30).padding(.leading, 10)
                            .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(keyFocused ? FeaturePalette.accent.opacity(0.55) : FeaturePalette.border))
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
                advancedParameters.padding(.top, 10)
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
                    Text(L10n.tr("生成后可分别复制或填入")).font(.caption).foregroundStyle(.secondary)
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
        CryptoChoice(title: title, selection: selection,
                     options: BinaryFormat.allCases.map { ($0, $0.rawValue) }).frame(width: 135)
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

/// 标签与控件分层，统一高度及命中范围，避免原生 Picker 的隐式标签留白。
private struct CryptoChoice<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            CryptoPopup(title: title, selection: $selection, options: options)
                .padding(.horizontal, 6).frame(height: 30)
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(FeaturePalette.border))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CryptoPopup<Value: Hashable>: NSViewRepresentable {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.isBordered = false
        button.font = .systemFont(ofSize: 12)
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.target = context.coordinator
        button.action = #selector(Coordinator.select(_:))
        return button
    }
    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        let titles = options.map { L10n.tr($0.1) }
        if button.itemTitles != titles {
            button.removeAllItems()
            button.addItems(withTitles: titles)
        }
        if let index = options.firstIndex(where: { $0.0 == selection }) { button.selectItem(at: index) }
        button.setAccessibilityLabel(title)
    }
    final class Coordinator: NSObject {
        var parent: CryptoPopup
        init(_ parent: CryptoPopup) { self.parent = parent }
        @objc func select(_ sender: NSPopUpButton) {
            guard parent.options.indices.contains(sender.indexOfSelectedItem) else { return }
            parent.selection = parent.options[sender.indexOfSelectedItem].0
        }
    }
}

/// 密钥对使用独立弹窗，避免覆盖待处理文本和运算结果。
private struct GeneratedKeyPairView: View {
    let pair: TextToolsViewModel.GeneratedKeyPair
    let apply: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showsPrivateKey = false
    @State private var copied: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.tr("密钥对")).font(.headline)
                    Text(pair.title + " · PEM").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.tr("完成")) { dismiss() }.buttonStyle(SettingsActionStyle())
                    .keyboardShortcut(.cancelAction)
            }
            keyCard(title: "公钥", value: pair.publicKey, privateKey: false)
            keyCard(title: "私钥", value: pair.privateKey, privateKey: true)
        }.padding(20).frame(width: 600)
            .background(FeaturePalette.surface)
    }

    private func keyCard(title: String, value: String, privateKey: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(L10n.tr(title)).font(.system(size: 12, weight: .semibold))
                Spacer()
                if privateKey {
                    Button {
                        showsPrivateKey.toggle()
                    } label: {
                        Image(systemName: showsPrivateKey ? "eye.slash" : "eye")
                    }.buttonStyle(.borderless)
                        .accessibilityLabel(L10n.tr(showsPrivateKey ? "隐藏密钥" : "显示密钥"))
                }
                Button(L10n.tr(copied == title ? "已复制" : "复制")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value, forType: .string)
                    copied = title
                }.buttonStyle(SettingsActionStyle())
                Button(L10n.tr("填入密钥")) { apply(value); dismiss() }
                    .buttonStyle(SettingsActionStyle())
            }
            Group {
                if privateKey && !showsPrivateKey {
                    Text(L10n.tr("私钥已隐藏，可直接复制或填入"))
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView([.horizontal, .vertical]) {
                        Text(value).font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled).fixedSize(horizontal: true, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.frame(height: 140).padding(10)
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
        }.padding(12)
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FeaturePalette.border))
    }
}

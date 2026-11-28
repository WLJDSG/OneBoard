import SwiftUI

struct CryptoOptionsView: View {
    @ObservedObject var model: TextToolsViewModel
    private var algorithm: CryptoAlgorithm { model.cryptoAlgorithm }
    @State private var showEncodingHelp = false
    @State private var showBusy = false
    @State private var showAdvanced = false
    @State private var showKeyRecords = false
    @State private var showsKey = false

    private var op: CryptoOperation { model.cryptoOperation }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 4) {
                    ForEach(CryptoCategory.allCases) { category in
                        Button(L10n.tr(category.rawValue)) {
                            if let first = CryptoAlgorithm.all.first(where: { $0.category == category }), algorithm.category != category {
                                NSApp.keyWindow?.makeFirstResponder(nil)
                                model.cryptoOperation = first.forward
                            }
                        }.buttonStyle(SettingsActionStyle(prominent: algorithm.category == category))
                            .accessibilityAddTraits(algorithm.category == category ? .isSelected : [])
                    }
                }
                Spacer()
                Button(L10n.tr("密钥记录")) { showKeyRecords = true }
                    .buttonStyle(SettingsActionStyle())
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
                        HStack(spacing: 10) {
                            Text(L10n.tr("Hex 字母")).font(.system(size: 11, weight: .medium))
                            SettingsSegmentedPicker(
                                selection: $model.cryptoOptions.uppercaseHex,
                                options: [
                                    SettingsPickerOption(false, L10n.tr("小写")),
                                    SettingsPickerOption(true, L10n.tr("大写")),
                                ],
                                compact: true
                            )
                        }
                    }
                    if op == .md5 && model.cryptoOptions.outputFormat == .hex {
                        HStack(spacing: 12) {
                            Text(L10n.tr("MD5 输出")).font(.system(size: 11, weight: .medium))
                            SettingsDropdownPicker(
                                selection: $model.cryptoOptions.md5Output,
                                options: MD5Output.allCases.map { SettingsPickerOption($0, L10n.tr($0.rawValue)) },
                                width: nil,
                                compact: true
                            )
                            Text(L10n.tr("16 位取 32 位摘要的中间 16 个字符。"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if op.isHash { Text(L10n.tr(op.help)).font(.caption).foregroundStyle(.secondary) }
                }
            }.padding(12).background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FeaturePalette.border))
            if !op.isEncoding && !op.isHash {
                parameters.fixedSize(horizontal: false, vertical: true)
            }
        }.onChange(of: algorithm.id) { _, _ in showAdvanced = false; showsKey = false }
        .onDisappear { showsKey = false }
        .sheet(item: $model.generatedKeyRecord) { record in
            CryptoKeyDetailView(record: record, isSaved: model.generatedKeyWasSaved, initialError: model.keyRecordError) { model.applySavedKey(record, value: $0) }
        }
        .sheet(isPresented: $showKeyRecords) {
            CryptoKeyRecordsView { record, value in
                model.applySavedKey(record, value: value)
            }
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
                             detail: op.asymmetric ? (algorithm.category == .signature ? L10n.tr("签名用私钥，验签用公钥") : L10n.tr("加密用公钥，解密用私钥")) : "") {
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
                            SecretKeyField(text: $model.key, revealed: showsKey).frame(height: 30)
                            Button { showsKey.toggle() } label: {
                                Image(systemName: showsKey ? "eye.slash" : "eye").frame(width: 30, height: 30)
                            }.buttonStyle(.plain)
                                .help(L10n.tr(showsKey ? "隐藏密钥" : "显示密钥"))
                                .accessibilityLabel(L10n.tr(showsKey ? "隐藏密钥" : "显示密钥"))
                        }.frame(height: 30).padding(.leading, 10)
                            .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(FeaturePalette.border))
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
            HStack {
                keyGeneration
                Spacer(minLength: 0)
                Button { showAdvanced = true } label: {
                Label(model.cryptoOptions.separateAEAD && op.isAEAD ? L10n.tr("高级选项 · 已启用分离模式") : L10n.tr("高级选项"), systemImage: "slider.horizontal.3")
            }.buttonStyle(SettingsActionStyle())
                .sheet(isPresented: $showAdvanced) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Text(L10n.tr("高级选项") + " · " + algorithm.title).font(.headline)
                            Spacer()
                            Button(L10n.tr("完成")) { showAdvanced = false }
                                .buttonStyle(SettingsActionStyle()).keyboardShortcut(.cancelAction)
                        }
                        advancedParameters
                    }.padding(20).frame(width: 620).background(FeaturePalette.surface)
                }
            }
        }
    }

    private var keyGeneration: some View {
            HStack {
                if op.asymmetric {
                    if !op.isSM2 {
                        HStack(spacing: 8) {
                            Text(L10n.tr("RSA 位数")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                            SettingsDropdownPicker(
                                selection: $model.rsaBits,
                                options: [2048, 3072, 4096].map { SettingsPickerOption($0, String($0)) },
                                width: nil,
                                compact: true
                            )
                        }
                    }
                    Button(L10n.tr("生成密钥对")) { model.generateKeyPair() }.disabled(model.busy)
                } else {
                    if op.rawValue.hasPrefix("AES") {
                        HStack(spacing: 8) {
                            Text(L10n.tr("长度")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                            SettingsDropdownPicker(
                                selection: $model.keyBits,
                                options: [128, 192, 256].map { SettingsPickerOption($0, L10n.format("%@ 位", String(describing: $0))) },
                                width: nil,
                                compact: true
                            )
                        }
                    }
                    Button(L10n.tr("生成密钥")) {
                        let count = op.rawValue.hasPrefix("SM4") ? 16 : op.rawValue.hasPrefix("AES") ? model.keyBits / 8 : 32
                        model.generateSymmetricKey(bytes: count)
                    }.disabled(model.busy)
                    Button(L10n.tr("复制密钥")) { copy(model.key) }.disabled(model.key.isEmpty)
                }
            }
    }

    private var advancedParameters: some View {
        VStack(alignment: .leading, spacing: 12) {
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

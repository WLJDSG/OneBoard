import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 模块六新增 6 项本地开发工具的专属工作区视图（直接复用 TextToolsView 的中性卡片与固定窗口布局）。
struct DeveloperToolsWorkbenchView: View {
    let tool: TextTool

    // Diff 状态
    @State private var diffOriginal = ""
    @State private var diffModified = ""
    @State private var diffIgnoreCase = false
    @State private var diffIgnoreBlank = false

    // Regex 状态
    @State private var regexPattern = #"(\d{4}-\d{2}-\d{2})"#
    @State private var regexSample = ""
    @State private var regexReplacement = ""
    @State private var regexIgnoreCase = false
    @State private var regexMultiline = true

    // Cron 状态
    @State private var cronExpr = "0 9 * * 1-5"
    @State private var cronUseUTC = false

    // UUID / ULID 状态
    @State private var idKind: IdentifierKind = .uuidV7
    @State private var idCount = 5
    @State private var idUppercase = false
    @State private var idNoHyphens = false
    @State private var idList: [String] = IdentifierGeneratorService.generate(kind: .uuidV7, count: 5)
    @State private var idInspectInput = ""

    // QR 生成与扫码状态
    @State private var qrText = ""
    @State private var qrLevel: QRCodeCorrectionLevel = .medium
    @State private var qrImage: NSImage?
    @State private var qrError: String?
    @State private var scannedPayloads: [String] = []
    @State private var scanError: String?
    @State private var copiedHint: String?

    var body: some View {
        Group {
            switch tool {
            case .diff:
                diffView
            case .regex:
                regexView
            case .cron:
                cronView
            case .uuidUlid:
                uuidUlidView
            case .qrGen:
                qrGenView
            case .qrScan:
                qrScanView
            default:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 1. 文本 Diff 对比

    private var diffView: some View {
        let result = TextDiffService.diff(
            original: diffOriginal,
            modified: diffModified,
            ignoreCase: diffIgnoreCase,
            ignoreBlankLines: diffIgnoreBlank
        )
        return VStack(spacing: 12) {
            HStack(spacing: 12) {
                Toggle(L10n.tr("忽略大小写"), isOn: $diffIgnoreCase).toggleStyle(.checkbox).controlSize(.small)
                Toggle(L10n.tr("忽略空白行"), isOn: $diffIgnoreBlank).toggleStyle(.checkbox).controlSize(.small)
                Spacer()
                Text("+\(result.addedCount)  -\(result.removedCount)")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Button(L10n.tr("复制 Unified Diff")) {
                    copyText(result.unifiedText)
                }
                .disabled(result.unifiedText.isEmpty)
            }
            .padding(12)
            .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12))

            HSplitView {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.tr("原始文本")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                    TextEditor(text: $diffOriginal)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(6)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                }
                .padding(10)
                .featureCardStyle()

                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.tr("修改后文本")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                    TextEditor(text: $diffModified)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(6)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                }
                .padding(10)
                .featureCardStyle()
            }
            .frame(minHeight: 160, maxHeight: 220)

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.tr("差异对比结果")).font(.system(size: 12, weight: .semibold))
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(result.lines) { line in
                            let prefix = line.kind == .added ? "+ " : (line.kind == .removed ? "- " : "  ")
                            Text(prefix + line.text)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(line.kind == .added ? .green : (line.kind == .removed ? .red : .primary))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    line.kind == .added ? Color.green.opacity(0.10)
                                    : (line.kind == .removed ? Color.red.opacity(0.10) : .clear),
                                    in: RoundedRectangle(cornerRadius: 4)
                                )
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .featureCardStyle()
        }
    }

    // MARK: - 2. 正则实时测试

    private var regexView: some View {
        let evaluation: Result<RegexTestResult, Error> = Result {
            try RegexWorkbenchService.evaluate(
                pattern: regexPattern,
                sample: regexSample,
                replacement: regexReplacement.isEmpty ? nil : regexReplacement,
                caseInsensitive: regexIgnoreCase,
                multiline: regexMultiline
            )
        }
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField(L10n.tr("输入正则表达式…"), text: $regexPattern)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, design: .monospaced))
                    Toggle("i", isOn: $regexIgnoreCase).toggleStyle(.checkbox).controlSize(.small)
                    Toggle("m", isOn: $regexMultiline).toggleStyle(.checkbox).controlSize(.small)
                }
                HStack(spacing: 6) {
                    Text(L10n.tr("常用模板")).font(.system(size: 11)).foregroundStyle(.secondary)
                    ForEach(RegexWorkbenchService.presets, id: \.title) { preset in
                        Button(L10n.tr(preset.title)) { regexPattern = preset.pattern }
                            .controlSize(.small)
                    }
                }
                TextField(L10n.tr("替换模板（可选，如 $1）"), text: $regexReplacement)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
            }
            .padding(12)
            .featureCardStyle()

            HSplitView {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.tr("测试文本")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                    TextEditor(text: $regexSample)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(6)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                }
                .padding(10)
                .featureCardStyle()

                VStack(alignment: .leading, spacing: 8) {
                    switch evaluation {
                    case .failure(let err):
                        Label(err.localizedDescription, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                    case .success(let res):
                        Text(L10n.format("命中 %@ 处匹配", String(res.matches.count)))
                            .font(.system(size: 12, weight: .semibold))
                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(res.matches) { match in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("#\(match.id + 1)  \(match.fullMatch)")
                                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                                            .textSelection(.enabled)
                                        if !match.groups.isEmpty {
                                            Text("Groups: \(match.groups.joined(separator: " | "))")
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 6))
                                }
                                if let replaced = res.replacedText {
                                    Divider()
                                    Text(L10n.tr("替换结果")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                                    Text(replaced)
                                        .font(.system(size: 12, design: .monospaced))
                                        .textSelection(.enabled)
                                        .padding(8)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 6))
                                }
                            }
                        }
                    }
                }
                .padding(10)
                .featureCardStyle()
            }
        }
    }

    // MARK: - 3. Cron 表达式解析

    private var cronView: some View {
        let tz = cronUseUTC ? TimeZone(secondsFromGMT: 0)! : TimeZone.current
        let parsed = Result { try CronParserService.parse(cronExpr, count: 10, timeZone: tz) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = tz
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss (EEE)"

        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField(L10n.tr("输入 5 段或 6 段 Cron 表达式…"), text: $cronExpr)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 14, weight: .medium, design: .monospaced))
                    SettingsSegmentedPicker(
                        selection: $cronUseUTC,
                        options: [
                            SettingsPickerOption(false, L10n.tr("本地")),
                            SettingsPickerOption(true, "UTC"),
                        ],
                        compact: true
                    )
                }
                HStack(spacing: 6) {
                    ForEach(CronParserService.presets, id: \.title) { preset in
                        Button(L10n.tr(preset.title)) { cronExpr = preset.expression }
                            .controlSize(.small)
                    }
                }
            }
            .padding(14)
            .featureCardStyle()

            VStack(alignment: .leading, spacing: 10) {
                switch parsed {
                case .failure(let err):
                    Label(err.localizedDescription, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                case .success(let res):
                    Text(res.summary)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(SettingsPalette.accent)
                    Divider().opacity(0.45)
                    Text(L10n.tr("未来 10 次触发时间"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(res.nextRuns.enumerated()), id: \.offset) { idx, date in
                                Text("\(idx + 1).  \(formatter.string(from: date))")
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .featureCardStyle()
        }
    }

    // MARK: - 4. UUID / ULID 生成与时间戳反解

    private var uuidUlidView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SettingsSegmentedPicker(
                    selection: $idKind,
                    options: IdentifierKind.allCases.map { SettingsPickerOption($0, $0.rawValue) },
                    compact: true
                )
                SettingsSegmentedPicker(
                    selection: $idCount,
                    options: [1, 5, 10, 20].map { SettingsPickerOption($0, "\($0)") },
                    compact: true
                )
                Toggle(L10n.tr("大写"), isOn: $idUppercase).toggleStyle(.checkbox).controlSize(.small)
                Toggle(L10n.tr("去连字符"), isOn: $idNoHyphens).toggleStyle(.checkbox).controlSize(.small)
                Spacer()
                Button(L10n.tr("生成")) {
                    idList = IdentifierGeneratorService.generate(kind: idKind, count: idCount, uppercase: idUppercase, removeHyphens: idNoHyphens)
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                Button(L10n.tr("复制全部")) {
                    copyText(idList.joined(separator: "\n"))
                }
            }
            .padding(12)
            .featureCardStyle()

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(idList, id: \.self) { item in
                        HStack {
                            Text(item).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                            Spacer()
                            Button(L10n.tr("复制")) { copyText(item) }.controlSize(.small)
                        }
                        .padding(10)
                        .featureCardStyle()
                    }
                }
            }

            HStack(spacing: 10) {
                TextField(L10n.tr("粘贴 UUID v7 或 ULID 反解时间戳…"), text: $idInspectInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
                if let date = IdentifierGeneratorService.extractTimestamp(from: idInspectInput) {
                    Text(date.formatted(date: .numeric, time: .standard))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(SettingsPalette.accent)
                }
            }
            .padding(12)
            .featureCardStyle()
        }
    }

    // MARK: - 5. 二维码生成

    private var qrGenView: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.tr("输入文本或链接")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                TextEditor(text: $qrText)
                    .font(.system(size: 13))
                    .frame(height: 120)
                    .padding(6)
                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                SettingsSegmentedPicker(
                    title: L10n.tr("纠错级别"),
                    selection: $qrLevel,
                    options: QRCodeCorrectionLevel.allCases.map { SettingsPickerOption($0, $0.rawValue) },
                    compact: true
                )
                HStack(spacing: 8) {
                    Button(L10n.tr("生成二维码")) { renderQRCode() }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                    Button(L10n.tr("复制图片")) {
                        if let qrImage {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.writeObjects([qrImage])
                        }
                    }
                    .disabled(qrImage == nil)
                    Button(L10n.tr("保存 PNG")) { saveQRCodePNG() }
                        .disabled(qrImage == nil)
                }
                if let qrError {
                    Text(qrError).font(.caption).foregroundStyle(.red)
                }
                Spacer()
            }
            .padding(16)
            .featureCardStyle()

            VStack(spacing: 10) {
                if let qrImage {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 240, height: 240)
                        .padding(12)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12))
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "qrcode").font(.system(size: 54)).foregroundStyle(.tertiary)
                        Text(L10n.tr("输入内容并点击生成")).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    .frame(width: 264, height: 264)
                }
            }
            .padding(16)
            .featureCardStyle()
        }
        .onChange(of: qrText) { _, _ in if !qrText.isEmpty { renderQRCode() } }
        .onChange(of: qrLevel) { _, _ in if !qrText.isEmpty { renderQRCode() } }
    }

    // MARK: - 6. 二维码扫码识别

    private var qrScanView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button(L10n.tr("粘贴剪贴板图片识别")) { scanFromPasteboard() }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                Button(L10n.tr("选择图片文件…")) { scanFromFilePanel() }
            }

            if let scanError {
                Label(scanError, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.red)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.tr("扫码结果")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                if scannedPayloads.isEmpty {
                    Text(L10n.tr("支持粘贴截图或选择图片文件，基于系统 Vision 离线识别二维码与条形码。"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 20)
                } else {
                    ForEach(Array(scannedPayloads.enumerated()), id: \.offset) { _, payload in
                        HStack {
                            Text(payload)
                                .font(.system(size: 13, design: .monospaced))
                                .textSelection(.enabled)
                            Spacer()
                            if let url = URL(string: payload), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                                Button(L10n.tr("在浏览器中打开")) { NSWorkspace.shared.open(url) }.controlSize(.small)
                            }
                            Button(L10n.tr("复制")) { copyText(payload) }.controlSize(.small)
                        }
                        .padding(10)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .featureCardStyle()
        }
    }

    private func renderQRCode() {
        do {
            qrImage = try QRCodeService.generateImage(text: qrText, correctionLevel: qrLevel)
            qrError = nil
        } catch {
            qrError = error.localizedDescription
        }
    }

    private func saveQRCodePNG() {
        guard let qrImage, let tiff = qrImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "OneBoard-QRCode.png"
        if panel.runModal() == .OK, let url = panel.url {
            try? png.write(to: url)
        }
    }

    private func scanFromPasteboard() {
        let pb = NSPasteboard.general
        if let image = NSImage(pasteboard: pb), let tiff = image.tiffRepresentation {
            performScan(data: tiff)
        } else {
            scanError = L10n.tr("剪贴板中没有可识别的图片")
        }
    }

    private func scanFromFilePanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            performScan(data: data)
        }
    }

    private func performScan(data: Data) {
        scanError = nil
        Task.detached(priority: .userInitiated) {
            do {
                let results = try QRCodeService.scanBarcodes(in: data)
                await MainActor.run {
                    if results.isEmpty {
                        scanError = L10n.tr("未在图片中识别到二维码或条形码")
                    } else {
                        scannedPayloads = results
                    }
                }
            } catch {
                await MainActor.run { scanError = error.localizedDescription }
            }
        }
    }

    private func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedHint = L10n.tr("已复制")
    }
}

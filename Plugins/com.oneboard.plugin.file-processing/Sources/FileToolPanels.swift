import SwiftUI
#if canImport(OneBoardCore)
import OneBoardCore
#endif

enum ProcessingSheet: String, Identifiable, CaseIterable {
    case pack, extract, preview, rename, trim
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pack: L10n.tr("压缩文件")
        case .extract: L10n.tr("解压文件")
        case .preview: L10n.tr("压缩包预览")
        case .rename: L10n.tr("批量重命名")
        case .trim: L10n.tr("裁剪视频")
        }
    }
    var symbol: String {
        switch self {
        case .pack: "doc.zipper"
        case .extract: "folder.badge.plus"
        case .preview: "doc.text.magnifyingglass"
        case .rename: "pencil.line"
        case .trim: "scissors"
        }
    }
    var tint: Color {
        switch self {
        case .pack: .orange
        case .extract: .teal
        case .preview: SettingsPalette.accent
        case .rename: .indigo
        case .trim: .purple
        }
    }
}

struct FileToolDraft: Equatable {
    var index = 0
    var member = ""
    var format = "zip"
    var password = ""
    var encrypted = false
    var split = false
    var volume = 100
    var rule = 0
    var pattern = "{name}-{n}"
    var start = 1
    var find = ""
    var replacement = ""
    var regex = false
    var begin = 0.0
    var end = 0.0
    var supportsEncryption: Bool { format == "zip" || format == "7z" }
    var template: String { rule == 0 ? "{name}-{n}" : rule == 1 ? "{name}" : pattern }
}

struct FileToolBadge: View {
    var symbol: String = "square.stack.3d.up.fill"
    var tint: Color = SettingsPalette.accent
    var size: CGFloat = 32
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.51, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: size * 0.29, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.29).strokeBorder(.white.opacity(0.17)))
    }
}

private extension View {
    func fileSurface(radius: CGFloat = 9) -> some View {
        background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(SettingsPalette.border).allowsHitTesting(false))
    }
}

@MainActor
struct FileToolPanel: View {
    let kind: ProcessingSheet
    let names: [String]
    @Binding var draft: FileToolDraft
    let rows: [String]
    var busy = false
    var error: String?
    var duration = 0.0
    var besideSource = false
    var read: () -> Void
    var submit: () -> Void
    var cancel: () -> Void

    @State private var query = ""
    @State private var showPassword = false
    private var title: String {
        switch kind {
        case .pack: L10n.tr("开始压缩")
        case .extract: L10n.tr("开始解压")
        case .preview: draft.member.isEmpty ? L10n.tr("全部解压") : L10n.tr("提取所选")
        case .rename: L10n.tr("生成副本")
        case .trim: L10n.tr("导出片段")
        }
    }
    private var canSubmit: Bool {
        guard !busy, !names.isEmpty else { return false }
        switch kind {
        case .pack:
            return !draft.supportsEncryption || ((!draft.encrypted || !draft.password.isEmpty) &&
                (!draft.split || (1...32768).contains(draft.volume)))
        case .extract: return true
        case .preview: return !rows.isEmpty && error == nil && (query.isEmpty || !draft.member.isEmpty)
        case .rename: return rows.count == names.count && error == nil &&
            draft.start >= 0 && !draft.template.isEmpty && (draft.rule != 1 || !draft.find.isEmpty)
        case .trim: return duration > 0 && draft.begin >= 0 && draft.end <= duration + 0.05 && draft.end - draft.begin >= 0.2
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                FileToolBadge(symbol: kind.symbol, tint: kind.tint, size: 37)
                VStack(alignment: .leading, spacing: 3) {
                    Text(kind.title).font(.system(size: 16, weight: .semibold))
                    subtitle.font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if busy { ProgressView().controlSize(.small) }
                Button(action: cancel) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                        .frame(width: 23, height: 23).background(Color.primary.opacity(0.065), in: Circle())
                }
                .foregroundStyle(.secondary).keyboardShortcut(.cancelAction).help(L10n.tr("取消")).accessibilityLabel(L10n.tr("取消"))
            }
            .padding(20).background(SettingsPalette.surface)
            Divider().opacity(0.55)
            VStack(alignment: .leading, spacing: 14) {
                switch kind {
                case .preview: preview
                case .rename: rename
                case .pack: pack
                case .extract: extract
                case .trim: trim
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .disabled(busy && kind != .rename)
            Divider().opacity(0.55)
            HStack(spacing: 10) {
                Image(systemName: kind == .rename ? "doc.on.doc" : "folder").foregroundStyle(.secondary)
                Text(kind == .rename ? L10n.tr("原文件名保持不变") :
                        (besideSource ? L10n.tr("保存到原文件所在目录") : L10n.tr("添加到处理结果")))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button(L10n.tr("取消"), action: cancel).buttonStyle(SettingsActionStyle())
                Button(title, action: submit).keyboardShortcut(.defaultAction)
                    .buttonStyle(SettingsActionStyle(prominent: true)).disabled(!canSubmit)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            .background(SettingsPalette.surface)
        }
        .buttonStyle(.plain).textFieldStyle(.plain).tint(SettingsPalette.accent)
        .font(.system(size: 12.5)).frame(width: kind == .rename ? 566 : 514)
        .background(SettingsPalette.canvas)
    }

    @ViewBuilder private var subtitle: some View {
        if kind == .preview, names.count > 1 {
            Menu {
                ForEach(names.indices, id: \.self) { i in
                    Button(names[i]) {
                        guard i != draft.index else { return }
                        draft = FileToolDraft(index: i)
                        query = ""
                        showPassword = false
                        read()
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(names[draft.index]).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.down").font(.caption2)
                }
            }.menuStyle(.button).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
        } else if let first = names.first {
            Text(names.count == 1 ? first : L10n.format("%@ 等 %@ 项", first, String(names.count)))
                .lineLimit(1).truncationMode(.middle).help(first)
        }
    }

    private func field<Content: View>(_ symbol: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 15)
            content()
        }.padding(.horizontal, 10).frame(height: 34).fileSurface()
    }

    private var password: some View {
        field("lock") { SecureField(L10n.tr("输入密码"), text: $draft.password) }
    }

    private func fileIcon(_ path: String) -> some View {
        let ext = (path as NSString).pathExtension.lowercased()
        let style: (String, Color)
        if path.hasSuffix("/") { style = ("folder.fill", .cyan) }
        else {
            switch ext {
            case "pdf": style = ("doc.richtext.fill", .red)
            case "jpg", "png", "jpeg", "webp", "heic": style = ("photo.fill", .green)
            case "mov", "mp4": style = ("film.fill", .purple)
            case "zip", "7z", "rar": style = ("doc.zipper", .orange)
            default: style = ("doc.fill", .blue)
            }
        }
        return Image(systemName: style.0).foregroundStyle(style.1).font(.system(size: 15))
            .frame(width: 20, height: 20)
    }

    @ViewBuilder private var preview: some View {
        let items = rows.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        HStack(spacing: 8) {
            field("magnifyingglass") {
                TextField(L10n.tr("搜索压缩包内容"), text: $query)
                    .onChange(of: query) { _, _ in draft.member = "" }
                if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) } }
            }
            Button { showPassword.toggle() } label: {
                Image(systemName: showPassword ? "lock.open" : "lock").frame(width: 34, height: 34).fileSurface()
            }.help(L10n.tr("压缩包密码")).accessibilityLabel(L10n.tr("压缩包密码"))
        }
        if showPassword || error != nil || !draft.password.isEmpty {
            HStack {
                password
                Button(L10n.tr("读取目录"), action: read).buttonStyle(SettingsActionStyle())
            }
        }
        VStack(spacing: 0) {
            HStack {
                Text(L10n.tr("文件与文件夹"))
                Spacer()
                Text(L10n.format("%@ 项", String(items.count))).monospacedDigit()
            }.font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 12).frame(height: 31).background(Color.primary.opacity(0.025))
            Divider().opacity(0.45)
            if items.isEmpty {
                Text(busy ? L10n.tr("正在读取目录…") : (query.isEmpty ? L10n.tr("暂无可提取的内容") : L10n.tr("未找到匹配项")))
                    .foregroundStyle(.secondary).frame(height: 52)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items, id: \.self) { path in
                            let selected = draft.member == path
                            Button { draft.member = selected ? "" : path } label: {
                                HStack(spacing: 9) {
                                    fileIcon(path)
                                    Text(path).lineLimit(1).truncationMode(.middle).help(path)
                                    Spacer(minLength: 6)
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected ? SettingsPalette.accent : Color.secondary.opacity(0.38))
                                }.padding(.horizontal, 12).frame(height: 38)
                                    .background(selected ? SettingsPalette.accent.opacity(0.08) : Color.clear)
                                    .contentShape(Rectangle())
                            }
                        }
                    }
                }.scrollIndicators(.hidden).hideAppKitScrollIndicators().frame(height: CGFloat(min(items.count, 6)) * 38)
            }
        }.fileSurface(radius: 11).clipShape(RoundedRectangle(cornerRadius: 11))
    }

    private func options(_ labels: [String], selected: Binding<Int>) -> some View {
        HStack(spacing: 3) {
            ForEach(labels.indices, id: \.self) { i in
                Button { selected.wrappedValue = i } label: {
                    Text(labels[i]).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selected.wrappedValue == i ? SettingsPalette.accent : .secondary)
                        .frame(maxWidth: .infinity).frame(height: 28)
                        .background(selected.wrappedValue == i ? SettingsPalette.surface : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
            }
        }.padding(3).background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var rename: some View {
        options([L10n.tr("添加序号"), L10n.tr("查找替换"), L10n.tr("自定义模板")], selected: $draft.rule)
        if draft.rule == 2 {
            HStack {
                field("textformat") { TextField(L10n.tr("命名模板"), text: $draft.pattern) }
                ForEach(["{name}", "{n}", "{date}"], id: \.self) { token in
                    Button { draft.pattern += token } label: {
                        Text(token == "{name}" ? L10n.tr("原名") : token == "{n}" ? L10n.tr("序号") : L10n.tr("日期"))
                            .foregroundStyle(SettingsPalette.accent).padding(.horizontal, 9).frame(height: 30).fileSurface()
                    }
                }
            }
        }
        if draft.rule != 1 {
            HStack(spacing: 10) {
                Text(L10n.tr("起始序号"))
                field("number") {
                    TextField("", value: $draft.start, format: .number.grouping(.never)).monospacedDigit()
                    Stepper("", value: $draft.start, in: 0...999999).labelsHidden().controlSize(.small)
                }.frame(width: 105)
                Spacer()
                Text(L10n.tr("自动保留扩展名")).font(.caption).foregroundStyle(.secondary)
            }
        }
        if draft.rule != 0 {
            HStack {
                field("magnifyingglass") { TextField(L10n.tr("查找"), text: $draft.find) }
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                field("pencil") { TextField(L10n.tr("替换为"), text: $draft.replacement) }
                Toggle(L10n.tr("正则表达式"), isOn: $draft.regex).controlSize(.small)
            }
        }
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(L10n.tr("原文件名")).frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 14)
                Text(L10n.tr("新文件名")).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, 12).frame(height: 31).foregroundStyle(.secondary)
                .font(.system(size: 11.5, weight: .medium)).background(Color.primary.opacity(0.025))
            Divider().opacity(0.5)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(names.indices, id: \.self) { i in
                        let name = names[i]
                        let result = rows.indices.contains(i) ? rows[i] : "—"
                        HStack(spacing: 10) {
                            HStack(spacing: 7) {
                                fileIcon(name)
                                Text(name).help(name)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "arrow.right").frame(width: 14).foregroundStyle(.tertiary)
                            Text(result).help(result).foregroundStyle(SettingsPalette.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.lineLimit(1).truncationMode(.middle).padding(.horizontal, 12).frame(height: 37)
                    }
                }
            }.scrollIndicators(.hidden).hideAppKitScrollIndicators().frame(height: CGFloat(min(names.count, 4)) * 37)
        }.fileSurface(radius: 11).clipShape(RoundedRectangle(cornerRadius: 11))
    }

    private func optionRow<Content: View>(_ symbol: String, _ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(SettingsPalette.accent)
            Text(label)
            Spacer()
            content()
        }.controlSize(.small).toggleStyle(.switch).padding(.horizontal, 13).frame(height: 43)
    }

    @ViewBuilder private var pack: some View {
        let formats = ["zip", "7z", "tar", "tar.gz", "tar.xz", "tar.bz2", "tar.zst"]
        VStack(spacing: 0) {
            optionRow("doc.zipper", L10n.tr("压缩格式")) {
                Menu {
                    ForEach(formats, id: \.self) { format in
                        Button(format.uppercased()) { draft.format = format }
                    }
                } label: {
                    HStack {
                        Text(draft.format.uppercased()).fontWeight(.semibold)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }.foregroundStyle(SettingsPalette.accent)
                }.menuStyle(.button).menuIndicator(.hidden).fixedSize()
            }
            if draft.supportsEncryption {
                Divider().padding(.leading, 40).opacity(0.45)
                optionRow("lock", L10n.tr("加密压缩")) {
                    Toggle(L10n.tr("加密压缩"), isOn: $draft.encrypted).labelsHidden()
                }
                if draft.encrypted {
                    password.padding(.horizontal, 13)
                    Text(draft.format == "zip" ? L10n.tr("ZIP 使用 AES-256，文件名可见") : L10n.tr("7Z 同时加密文件名"))
                        .font(.caption).foregroundStyle(.secondary).padding(.vertical, 9)
                }
                Divider().padding(.leading, 40).opacity(0.45)
                optionRow("square.split.2x1", L10n.tr("分卷压缩")) {
                    if draft.split {
                        TextField("", value: $draft.volume, format: .number.grouping(.never))
                            .frame(width: 56).multilineTextAlignment(.trailing).padding(5)
                            .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 5))
                        Text("MiB").foregroundStyle(.secondary)
                    }
                    Toggle(L10n.tr("分卷压缩"), isOn: $draft.split).labelsHidden()
                }
            }
        }.fileSurface(radius: 11)
    }

    @ViewBuilder private var extract: some View {
        VStack(spacing: 0) {
            optionRow("folder", L10n.tr("按压缩包名称创建文件夹")) {
                Text(L10n.tr("重名时自动编号")).font(.caption).foregroundStyle(.secondary)
            }
            Divider().opacity(0.5).padding(.leading, 40)
            optionRow("lock", L10n.tr("压缩包密码")) {
                SecureField(L10n.tr("可选"), text: $draft.password).multilineTextAlignment(.trailing).frame(width: 215)
            }
        }.fileSurface(radius: 11)
    }

    @ViewBuilder private var trim: some View {
        let seconds = max(0.2, duration)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.tr("保留片段")).fontWeight(.medium)
                Spacer()
                Text(String(format: "%.2f s", max(0, draft.end - draft.begin)))
                    .monospacedDigit().foregroundStyle(SettingsPalette.accent)
            }
            ForEach([true,false], id: \.self) { start in
                let value = start ? $draft.begin : $draft.end
                HStack(spacing: 12) {
                    Text(start ? L10n.tr("开始（秒）") : L10n.tr("结束（秒）")).foregroundStyle(.secondary)
                    Slider(value: value, in: 0...seconds).controlSize(.small)
                    TextField("", value: value, format: .number.precision(.fractionLength(2)))
                        .multilineTextAlignment(.trailing).monospacedDigit().frame(width: 64)
                        .padding(6).background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }.padding(14).fileSurface(radius: 11)
    }
}

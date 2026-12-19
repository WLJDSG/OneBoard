import SwiftUI

enum RemoteTool: String, CaseIterable {
    case mouse = "操控", present = "演示", type = "输入", shelf = "暂存"

    var symbol: String {
        switch self {
        case .mouse: return "cursorarrow"
        case .present: return "play.rectangle"
        case .type: return "keyboard"
        case .shelf: return "tray.full"
        }
    }
}

/// 每台样机独立维护模拟状态。快捷键、文件、文本均在视图内处理。
@MainActor
final class RemoteDemo: ObservableObject {
    @Published var tool: RemoteTool
    @Published var page: Int
    @Published var titles = Array(repeating: "", count: 4)
    @Published var point = CGPoint(x: 0.68, y: 0.63)
    @Published var direct = false
    @Published var zoom: CGFloat = 1
    @Published var pan = CGSize.zero
    @Published var playing: Bool
    @Published var blackout = false
    @Published var message: String?
    @Published var generation = 0
    @Published var expanded = false
    @Published var settings = false
    @Published var ended = false
    @Published var editing = false
    @Published var keys = ["⌘ Z", "⌘ C", "⌘ V", "⌘ Tab"]
    @Published var text = "冬日来信"
    @Published var attachments: [String] = []
    @Published var sent: [String] = []
    @Published var modifiers: Set<String> = []
    static let modifierOrder = ["⌃", "⌥", "⇧", "⌘"]
    @Published var gestures = true
    @Published var threeFinger = false
    @Published var showingKeys = false
    @Published var lastTitle: (Int, String)?
    static let choices = ["⌘ Z", "⌘ C", "⌘ V", "⌘ Tab", "⌘ W", "Esc", "←", "→"]
    static let files = ["湖边日落.jpg", "影像手记.pdf", "演讲提纲.txt"]

    init(_ tool: RemoteTool = .mouse, page: Int = 0, showKeys: Bool = false, editing: Bool = false) {
        self.tool = tool
        self.page = page
        playing = tool == .present
        self.editing = editing
        showingKeys = showKeys
        if showKeys { modifiers = ["⌘"] }
        if tool == .shelf { attachments = [Self.files[0], Self.files[1]] }
    }

    func hint(_ value: String) {
        message = value
        generation += 1
    }

    func move(x: CGFloat, y: CGFloat) {
        point = CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
    }

    func magnify() {
        zoom = zoom == 1 ? 1.75 : 1
        pan = .zero
        if zoom > 1 { hint("拖动画面调整视野") }
    }

    func click() {
        if !playing, point.x < 0.163, (0.125...0.7).contains(point.y) {
            page = min(3, Int((point.y - 0.125) * 700 / 102))
        } else if playing {
            turn(1)
        } else {
            hint("单击")
        }
    }

    func turn(_ delta: Int) {
        guard (0...3).contains(page + delta) else {
            hint(delta > 0 ? "已到末页" : "已在首页")
            return
        }
        blackout = false
        page += delta
    }

    func trigger(_ key: String) {
        switch key {
        case "←": turn(-1)
        case "→": turn(1)
        case "Esc": playing = false
        case "⌘ Z" where lastTitle != nil:
            if let (index, old) = lastTitle { titles[index] = old }
            lastTitle = nil
            hint("已撤销标题修改")
        default: hint("模拟按键   \(key)")
        }
    }

    func select(_ value: RemoteTool) {
        tool = value
        editing = false
        modifiers = []
    }

    func submit() {
        guard !text.isEmpty, !playing else { return }
        lastTitle = (page, titles[page])
        titles[page] = String(text.prefix(16))
        text = ""
        hint("已输入标题")
    }
}

@MainActor
struct RemoteGlyph: View {
    let symbol: String
    let name: String
    var active = false
    let action: () -> Void

    init(_ symbol: String, _ name: String, active: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.name = name
        self.active = active
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                .frame(width: 34, height: 34)
                .foregroundStyle(active ? SettingsPalette.accent : .primary)
                .background(active ? SettingsPalette.accent.opacity(0.13) : .clear, in: .rect(cornerRadius: 10))
                .contentShape(Rectangle())
        }.accessibilityLabel(name).help(name)
    }
}

@MainActor
struct RemoteAction: View {
    var label: String
    var symbol: String
    var strong = false
    var height: CGFloat = 40
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if !symbol.isEmpty { Image(systemName: symbol) }
                Text(label).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.system(size: height > 65 ? 18 : 13, weight: .semibold))
            .frame(maxWidth: .infinity).frame(height: height)
            .foregroundStyle(strong ? (scheme == .dark ? Color.black : .white) : .primary)
            .background(strong ? SettingsPalette.accent : Color.primary.opacity(0.065), in: .rect(cornerRadius: 11))
            .contentShape(Rectangle())
        }.opacity(enabled ? 1 : 0.48)
    }
}

@MainActor
struct RemoteToolStrip: View {
    @ObservedObject var session: RemoteDemo
    var body: some View {
        HStack(spacing: 4) {
            ForEach(RemoteTool.allCases, id: \.self) { tool in
                let active = session.tool == tool
                Button { session.select(tool) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tool.symbol).font(.system(size: 18, weight: .medium)).frame(height: 21)
                        Text(tool.rawValue).font(.system(size: 11, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .foregroundStyle(active ? SettingsPalette.accent : .secondary)
                    .background(active ? SettingsPalette.accent.opacity(0.12) : .clear, in: .rect(cornerRadius: 14))
                    .contentShape(Rectangle())
                }
            }
        }
    }
}

@MainActor
struct RemotePad: View {
    @ObservedObject var session: RemoteDemo
    @State private var origin: CGPoint?
    @State private var contact: CGPoint?

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                ZStack {
                    Canvas { ctx, size in
                        for x in stride(from: 9.0, to: size.width, by: 14) {
                            for y in stride(from: 9.0, to: size.height, by: 14) {
                                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.6, height: 1.6)),
                                         with: .color(.primary.opacity(0.16)))
                            }
                        }
                    }
                    if let point = contact {
                        Circle().fill(SettingsPalette.accent.opacity(0.22)).frame(width: 46, height: 46)
                            .overlay(Circle().fill(SettingsPalette.accent).frame(width: 11))
                            .position(point)
                    } else if session.gestures {
                        VStack(spacing: 8) {
                            Image(systemName: "hand.draw").font(.system(size: 24, weight: .light))
                            Text("滑动移指针  ·  轻点单击").font(.system(size: 11, weight: .medium))
                        }.foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    let base = origin ?? session.point
                    origin = base
                    contact = value.location
                    session.move(x: base.x + value.translation.width / proxy.size.width,
                                 y: base.y + value.translation.height / max(130, proxy.size.height))
                }.onEnded { value in
                    origin = nil
                    contact = nil
                    if abs(value.translation.width) + abs(value.translation.height) < 5 { session.click() }
                })
            }
            Divider()
            HStack(spacing: 0) {
                Button { session.click() } label: { Text("左键").frame(maxWidth: .infinity, minHeight: 36).contentShape(Rectangle()) }
                Divider().frame(height: 17)
                Button { session.hint("右键菜单") } label: { Text("右键").frame(maxWidth: .infinity, minHeight: 36).contentShape(Rectangle()) }
            }.font(.system(size: 12, weight: .medium))
        }
        .background(SettingsPalette.accent.opacity(0.05))
        .clipShape(.rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(SettingsPalette.border))
    }
}

@MainActor
struct RemoteShortcuts: View {
    @ObservedObject var session: RemoteDemo
    var body: some View {
        HStack(spacing: 5) {
            ForEach(session.keys.prefix(4), id: \.self) { key in
                RemoteAction(label: key, symbol: "", height: 35) { session.trigger(key) }
            }
            Spacer(minLength: 0)
            RemoteGlyph("slider.horizontal.3", "编辑快捷键", active: session.editing) { session.editing.toggle() }
        }
    }
}

@MainActor
private struct RemoteKeyEditor: View {
    @ObservedObject var session: RemoteDemo

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("常用快捷键").bold()
                Spacer()
                Button("完成") { session.editing = false }.foregroundStyle(SettingsPalette.accent)
            }
            ForEach(session.keys, id: \.self) { key in
                HStack {
                    Text(key).bold()
                    Spacer()
                    Button("前移") {
                        if let index = session.keys.firstIndex(of: key), index > 0 { session.keys.swapAt(index - 1, index) }
                    }.disabled(session.keys.first == key)
                    RemoteGlyph("minus.circle", "移除 \(key)") { session.keys.removeAll { $0 == key } }
                }.frame(height: 28)
            }
            if session.keys.count < 4 {
                Menu("添加快捷键") {
                    ForEach(RemoteDemo.choices.filter { !session.keys.contains($0) }, id: \.self) { key in
                        Button(key) { session.keys.append(key) }
                    }
                }
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 8)
    }
}

@MainActor
struct RemoteControls: View {
    @ObservedObject var session: RemoteDemo
    @State private var selection: TextSelection?
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            switch session.tool {
            case .mouse:
                if session.editing { RemoteKeyEditor(session: session) }
                else {
                    VStack(spacing: 10) {
                        RemoteShortcuts(session: session)
                        RemotePad(session: session)
                    }
                }
            case .present: presentation
            case .type: keyboard
            case .shelf: shelf
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var presentation: some View {
        VStack(spacing: 13) {
            HStack {
                Image(systemName: "rectangle.on.rectangle").foregroundStyle(SettingsPalette.accent)
                Text("Keynote").font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(session.playing ? "放映中" : "编辑中").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                RemoteAction(label: "上一页", symbol: "chevron.left", height: 84) { session.turn(-1) }
                RemoteAction(label: "下一页", symbol: "chevron.right", strong: true, height: 84) { session.turn(1) }
            }
            HStack(spacing: 10) {
                RemoteAction(label: session.blackout ? "恢复画面" : "黑屏", symbol: "moon") {
                    session.blackout.toggle()
                }.disabled(!session.playing)
                RemoteAction(label: session.playing ? "结束放映" : "开始放映", symbol: session.playing ? "stop" : "play.fill") {
                    session.blackout = false
                    session.playing.toggle()
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var keyboard: some View {
        VStack(spacing: 10) {
            HStack {
                Text(session.showingKeys ? "电脑键盘" : "标题").bold()
                Spacer()
                Button(session.showingKeys ? "文字输入" : "组合键") {
                    session.modifiers = []
                    session.showingKeys.toggle()
                }
                    .foregroundStyle(SettingsPalette.accent)
                RemoteGlyph("paperclip", "选择附件") { session.select(.shelf) }
            }
            if session.showingKeys {
                HStack {
                    ForEach(RemoteDemo.modifierOrder, id: \.self) { key in
                        RemoteAction(label: key, symbol: "", strong: session.modifiers.contains(key)) {
                            if !session.modifiers.insert(key).inserted { session.modifiers.remove(key) }
                        }
                    }
                }
                ForEach([["Z", "X", "C", "V", "A"], ["Esc", "Tab", "←", "→", "↩"]], id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(row, id: \.self) { key in
                            RemoteAction(label: key, symbol: "") {
                                let prefix = RemoteDemo.modifierOrder.filter(session.modifiers.contains).joined()
                                session.trigger(prefix.isEmpty ? key : prefix + " " + key)
                                session.modifiers = []
                            }
                        }
                    }
                }
            } else {
                TextField("输入幻灯片标题", text: $session.text, selection: $selection)
                    .focused($focused)
                    .textFieldStyle(.plain).font(.system(size: 18))
                    .padding(13).background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 11))
                    .onChange(of: session.text) { _, value in
                        if value.count > 16 { session.text = String(value.prefix(16)) }
                    }
                    .onSubmit { session.submit() }
                HStack {
                    RemoteGlyph("arrow.left", "光标左移") { moveCaret(-1) }
                    RemoteGlyph("arrow.right", "光标右移") { moveCaret(1) }
                    Spacer()
                    RemoteAction(label: "输入到 Mac", symbol: "arrow.up", strong: true) { session.submit() }
                        .disabled(session.text.isEmpty || session.playing)
                }
                if session.playing {
                    Button("结束放映以编辑标题") { session.playing = false }.foregroundStyle(SettingsPalette.accent)
                } else {
                    RemoteAction(label: "选择文件或照片", symbol: "photo.on.rectangle") { session.select(.shelf) }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func moveCaret(_ delta: Int) {
        let text = session.text
        var caret = text.endIndex
        if case .selection(let range) = selection?.indices {
            caret = delta < 0 ? range.lowerBound : range.upperBound
        }
        let limit = delta < 0 ? text.startIndex : text.endIndex
        focused = true
        selection = TextSelection(insertionPoint: text.index(caret, offsetBy: delta, limitedBy: limit) ?? limit)
    }

    private var shelf: some View {
        VStack(spacing: 8) {
            HStack {
                Text("发送到 Mac 暂存区").bold()
                Spacer()
                Menu {
                    ForEach(RemoteDemo.files, id: \.self) { file in
                        Button(file) {
                            session.sent.removeAll { $0 == file }
                            if !session.attachments.contains(file) { session.attachments.append(file) }
                        }
                    }
                } label: { Image(systemName: "plus.circle.fill").font(.system(size: 18)) }
                    .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("添加样例文件")
            }.frame(height: 26)
            ForEach(session.attachments + session.sent, id: \.self) { file in
                HStack(spacing: 10) {
                    if file.hasSuffix(".jpg") {
                        RemoteLandscape(variant: 0).frame(width: 44, height: 33).clipShape(.rect(cornerRadius: 6))
                    } else {
                        Image(systemName: "doc.richtext.fill").font(.title2).foregroundStyle(.orange)
                            .frame(width: 44, height: 33)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(file).font(.system(size: 13, weight: .medium))
                        Text(session.sent.contains(file) ? "已暂存" : "待发送").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if session.sent.contains(file) { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    else { RemoteGlyph("xmark.circle", "取消选择") { session.attachments.removeAll { $0 == file } } }
                }
            }
            Spacer(minLength: 0)
            if !session.attachments.isEmpty {
                RemoteAction(label: "发送 \(session.attachments.count) 项", symbol: "arrow.up.circle", strong: true) {
                    session.sent += session.attachments
                    session.attachments = []
                    session.hint("已加入 Mac 暂存区")
                }
            } else {
                RemoteAction(label: "选择样例照片", symbol: "photo") {
                    session.sent.removeAll { $0 == RemoteDemo.files[0] }
                    session.attachments = [RemoteDemo.files[0]]
                }
            }
        }
    }
}

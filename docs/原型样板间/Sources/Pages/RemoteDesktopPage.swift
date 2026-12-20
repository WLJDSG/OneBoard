import SwiftUI

private enum RemoteScene: String, CaseIterable, Identifiable {
    case devices, phone, landscape, pad, mac, pair, tools, network
    var id: String { rawValue }
    var label: String {
        switch self {
        case .devices: return "设备"
        case .phone: return "iPhone"
        case .landscape: return "横屏"
        case .pad: return "iPad"
        case .mac: return "Mac"
        case .pair: return "配对与授权"
        case .tools: return "输入与快捷键"
        case .network: return "跨网连接"
        }
    }
}

@MainActor
struct RemoteDesktopPrototypeView: View {
    @ObservedObject var state: PrototypeState
    @State private var scene: RemoteScene
    @State private var revision = 0
    @State private var fromDevices = false
    @State private var openedDevices = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(state: PrototypeState) {
        self.state = state
        let overlay = state.showcaseOverlay
        if overlay.hasPrefix("desk-") {
            _scene = State(initialValue: .devices)
        } else if overlay.hasPrefix("pair-") {
            _scene = State(initialValue: .pair)
        } else {
            _scene = State(initialValue: ["cloudflare", "relay"].contains(overlay) ? .network : RemoteScene(rawValue: overlay) ?? .phone)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                Image(systemName: "display.2").font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(SettingsPalette.accent)
                    .frame(width: 40, height: 40)
                    .background(SettingsPalette.accent.opacity(0.12), in: .rect(cornerRadius: 12))
                Text(scene == .devices ? "OneBoard" : "OneBoard  远程桌面").font(.system(size: 19, weight: .semibold))
                Spacer()
                SettingsSegmentedPicker(selection: $scene, options: RemoteScene.allCases.map {
                    SettingsPickerOption($0, $0.label)
                })
                Spacer()
                Text("交互原型  ·  模拟会话").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                RemoteGlyph("arrow.counterclockwise", "重置当前场景") {
                    fromDevices = false
                    openedDevices = false
                    revision += 1
                }
            }
            .padding(.horizontal, 34).frame(height: 72)
            .background(SettingsPalette.surface)
            Divider()
            GeometryReader { proxy in
                let scale = min(proxy.size.width / 1200, proxy.size.height / 710)
                ZStack {
                    // 保留已演示的授权与撤销记录，切换样板间场景时不重置。
                    if scene == .devices || openedDevices {
                        RemoteDeviceCenter(overlay: revision == 0 ? state.showcaseOverlay : "desk-home") {
                            fromDevices = true
                            scene = .mac
                        }
                        .onAppear { openedDevices = true }
                        .opacity(scene == .devices ? 1 : 0)
                        .disabled(scene != .devices)
                        .allowsHitTesting(scene == .devices)
                        .accessibilityHidden(scene != .devices)
                    }
                    switch scene {
                    case .devices: EmptyView()
                    case .phone:
                        HStack(spacing: 71) {
                            RemotePhone(.mouse, caption: "画面点按与触控板")
                            if revision == 0 && state.showcaseOverlay == "quality" {
                                RemotePhone(.mouse, caption: "操控", previewQuality: .fullHD)
                                RemotePhone(.present, caption: "演示翻页", previewQuality: .hd)
                            } else {
                                RemotePhone(.mouse, caption: "纯触控板", padOnly: true)
                                RemotePhone(.mouse, caption: "速启面板")
                            }
                        }
                    case .landscape: RemoteWideDevice(style: .landscape)
                    case .pad: RemoteWideDevice(style: .pad)
                    case .mac:
                        if fromDevices {
                            RemoteMacWindow(deviceName: "书房 Mac mini", onDisconnect: { scene = .devices })
                        } else {
                            RemoteMacWindow()
                        }
                    case .pair:
                        RemotePairing(overlay: revision == 0 ? state.showcaseOverlay : nil,
                                      highlightIterating: state.highlightIteratingOnly)
                    case .network: RemoteNetworkPage(overlay: revision == 0 ? state.showcaseOverlay : nil)
                    case .tools:
                        HStack(spacing: 71) {
                            RemotePhone(.type, caption: "电脑键盘", page: 3)
                            RemotePhone(.type, caption: "组合键", page: 2, showKeys: true)
                            RemotePhone(.mouse, caption: "快捷键编辑", page: 1, editing: true)
                        }
                    }
                }
                .id(revision)
                .onChange(of: scene) { _, next in
                    if next != .mac { fromDevices = false }
                }
                .frame(width: 1200, height: 710)
                .scaleEffect(scale)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: scene)
            }
            .padding(.vertical, 7)
            .background(SettingsPalette.canvas)
            .prototypeStatus(scene == .devices ? .launched : .planned("远程桌面"),
                             highlightIterating: state.highlightIteratingOnly)
        }
        .tint(SettingsPalette.accent).buttonStyle(.plain)
        .environment(\.colorScheme, state.darkMode ? .dark : .light)
    }
}

@MainActor
struct RemoteDeviceFrame<Content: View>: View {
    var radius: CGFloat = 40
    var bezel: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        content
            .background(SettingsPalette.surface)
            .clipShape(.rect(cornerRadius: radius))
            .padding(bezel)
            .background(Color(white: 0.055), in: .rect(cornerRadius: radius + bezel))
            .overlay(RoundedRectangle(cornerRadius: radius + bezel).strokeBorder(Color(white: 0.38), lineWidth: 2))
    }
}

@MainActor
struct RemotePhoneStatus: View {
    var cellular = false

    var body: some View {
        HStack(spacing: 6) {
            Text("9:41").font(.system(size: 13, weight: .bold))
            Spacer()
            Image(systemName: "cellularbars")
            if cellular { Text("5G") } else { Image(systemName: "wifi") }
            Image(systemName: "battery.100")
        }
        .font(.system(size: 11, weight: .bold))
        .padding(.horizontal, 23)
        .frame(height: 36)
        .overlay(Capsule().fill(Color.black).frame(width: 85, height: 23))
    }
}

@MainActor
private struct RemoteConnection: View {
    @ObservedObject var session: RemoteDemo
    var wide = false
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "macmini").font(.system(size: 17))
            Text("工作室 Mac").font(.system(size: wide ? 16 : 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.78)
            Spacer(minLength: 1)
            Image(systemName: "lock.fill").foregroundStyle(.green).font(.system(size: 10))
            Text(wide ? "局域网直连   ·   12 ms" : "1080p ▾")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            if wide {
                RemoteGlyph("ellipsis.circle", "操作设置") { session.settings = true }
            } else {
                RemoteGlyph("arrow.up.left.and.arrow.down.right", "全屏") { session.expanded.toggle() }
                RemoteGlyph("eye", "切回只看") { session.hint("已切回观看") }
            }
            RemoteGlyph("xmark.circle", "断开连接") { session.ended = true }
        }
    }
}

@MainActor
private struct RemoteViewportBar: View {
    @ObservedObject var session: RemoteDemo

    var body: some View {
        HStack(spacing: 7) {
            Menu(session.quality.rawValue + " ▾") {
                ForEach(RemoteDemoQuality.allCases, id: \.self) { value in
                    Button("\(value.rawValue) · \(value.limit)") { session.quality = value }
                }
            }.fixedSize()
            Spacer(minLength: 0)
            Button("适应窗口") { session.zoom = 1; session.pan = .zero }.buttonStyle(.plain)
            Spacer(minLength: 0)
            RemoteGlyph("keyboard", "键盘") { session.tool = session.tool == .type ? .mouse : .type }
            Spacer(minLength: 0)
            RemoteGlyph(session.expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        session.expanded ? "退出全屏" : "全屏") { session.expanded.toggle() }
        }
    }
}

@MainActor
struct RemoteSessionOverlay: ViewModifier {
    @ObservedObject var session: RemoteDemo
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                if session.ended {
                    VStack(spacing: 20) {
                        Image(systemName: "display").font(.system(size: 40)).foregroundStyle(.secondary)
                        Text("会话已结束").font(.title2.bold())
                        RemoteAction(label: "重新体验", symbol: "arrow.clockwise", strong: true) {
                            session.ended = false
                        }.frame(width: 160)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(SettingsPalette.surface)
                } else if session.settings {
                    ZStack(alignment: .topTrailing) {
                        Color.black.opacity(0.08).onTapGesture { session.settings = false }
                        VStack(alignment: .leading, spacing: 13) {
                            Button("纯触控板") { session.padOnly = true; session.settings = false }
                            Button("编辑快捷键") { session.editing = true; session.tool = .type; session.settings = false }
                            Toggle("横屏工具靠左", isOn: $session.toolsLeft)
                            Button("手势说明") { session.settings = false; session.hint("画面双指缩放 · 触控板双指轻点右键") }
                            Divider()
                            Button("演示") { session.tool = .present; session.settings = false }
                            Button("暂存") { session.tool = .shelf; session.settings = false }
                        }
                        .buttonStyle(.plain).toggleStyle(.switch).padding(16).frame(width: 172)
                        .background(SettingsPalette.surface, in: .rect(cornerRadius: 16))
                        .shadow(color: .black.opacity(0.15), radius: 12)
                        .padding(.top, 78).padding(.trailing, 12)
                    }
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: session.tool)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: session.expanded)
            .task(id: session.generation) {
                guard session.message != nil else { return }
                do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
                session.message = nil
            }
    }
}

@MainActor
private struct RemoteToolLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 4) { configuration.icon.font(.system(size: 16)); configuration.title.font(.system(size: 10)) }
    }
}

@MainActor
private struct RemotePhone: View {
    @StateObject private var session: RemoteDemo
    let caption: String
    let initial: RemoteTool
    @State private var board = false
    private var macKeys: some View {
        let rows = [
            ["esc"] + (1...12).map { "F\($0)" },
            Array("\u{60}1234567890-=⌫").map(String.init),
            Array("⇥QWERTYUIOP[]\\").map(String.init),
            Array("⇪ASDFGHJKL;'↵").map(String.init),
            Array("⇧ZXCVBNM,./⇧").map(String.init),
            ["fn","⌃","⌥","⌘","空格","⌘","⌥","←","↕","→"]
        ] as [[String]]
        return VStack(spacing: 4) {
            HStack {
                Button(session.showingKeys ? "锁定组合键" : "组合键") { session.showingKeys.toggle() }
                Spacer()
                RemoteGlyph("plus.circle", "选择附件") { session.select(.shelf) }
            }.font(.system(size: 11))
            ForEach(rows.indices, id: \.self) { row in
                HStack(spacing: 2) {
                    ForEach(rows[row].indices, id: \.self) { index in
                        let key = rows[row][index]
                        Button { session.trigger(key) } label: {
                            Text(key).font(.system(size: 9, weight: .medium))
                                .frame(minWidth: key == "空格" ? 78 : 0, maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.secondary.opacity(0.12), in: .rect(cornerRadius: 4))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(.horizontal, 11)
    }

    private var bottom: some View {
        HStack {
            Button { board = false; session.tool = .mouse } label: { Label("触控板", systemImage: "rectangle.and.hand.point.up.left") }
            Spacer()
            Button { board = false; session.tool = .type } label: { Label("键盘", systemImage: "keyboard") }
            Spacer()
            Button { board.toggle() } label: { Label("速启面板", systemImage: "square.grid.2x2") }
            Spacer()
            Button { session.hint("搜索应用、标签页、文件、工具…") } label: { Label("快捷搜索", systemImage: "magnifyingglass") }
        }.labelStyle(RemoteToolLabel()).buttonStyle(.plain).padding(.horizontal, 18).frame(height: 50)
    }
    init(_ tool: RemoteTool, caption: String, page: Int = 0, showKeys: Bool = false, editing: Bool = false,
         previewQuality: RemoteDemoQuality? = nil, padOnly: Bool = false) {
        let model = RemoteDemo(tool, page: page, showKeys: showKeys, editing: editing, previewQuality: previewQuality)
        model.padOnly = padOnly
        if caption == "速启面板" { model.settings = false; _board = State(initialValue: true) }
        _session = StateObject(wrappedValue: model)
        self.caption = caption
        initial = tool
    }

    var body: some View {
        VStack(spacing: 18) {
            if session.padOnly {
                RemoteDeviceFrame {
                    RemotePad(session: session).frame(width: 314, height: 148)
                        .overlay(alignment: .topTrailing) {
                            HStack {
                                RemoteGlyph("command", "修饰键") { session.showingKeys.toggle() }
                                RemoteGlyph("keyboard", "键盘") { session.padOnly = false; session.tool = .type }
                                RemoteGlyph("display", "返回画面") { session.padOnly = false }
                            }.padding(10)
                        }
                }
            } else {
                RemoteDeviceFrame {
                    VStack(spacing: 0) {
                        RemotePhoneStatus()
                        RemoteConnection(session: session).padding(.horizontal, 15).frame(height: 42)
                        RemoteCanvasView(session: session).clipShape(.rect(cornerRadius: 12)).padding(.horizontal, 11)
                        HStack {
                            RemoteGlyph("rectangle.landscape.rotate", "纯触控板") { session.padOnly = true }
                            Spacer()
                            RemoteGlyph("play.rectangle", "演示") { board = false; session.tool = .present }
                            Spacer()
                            RemoteGlyph("tray.full", "暂存") { board = false; session.tool = .shelf }
                            Spacer()
                            RemoteGlyph("square.grid.3x3", "打开应用") { session.hint("打开应用") }
                            Spacer()
                            RemoteGlyph("macwindow.on.rectangle", "桌面操作") { session.hint("桌面操作") }
                            Spacer()
                            RemoteGlyph("hand.draw", "手势说明") { session.hint("双指轻点右键 · 双指滑动滚动") }
                        }.padding(.horizontal, 14).frame(height: 32).foregroundStyle(.secondary)
                        RemoteShortcuts(session: session).padding(.horizontal, 11).frame(height: 45)
                        if board {
                            let titles = ["V":"剪贴板", "A":"截图", "T":"待办", "L":"启动台", "Space":"快捷搜索"]
                            let icons = ["V":"doc.on.clipboard.fill", "A":"viewfinder", "T":"calendar.badge.clock", "L":"square.grid.3x3.fill", "Space":"magnifyingglass"]
                            let rows = [(1...12).map { "F" + String($0) }] +
                                ["1234567890","QWERTYUIOP","ASDFGHJKL","ZXCVBNM"].map { $0.map(String.init) } + [["Space"]]
                            VStack(spacing: 4) {
                                HStack { Text("速启面板"); Spacer(); Text("固定到快捷栏"); Image(systemName: "arrow.clockwise") }
                                    .font(.system(size: 10)).padding(4)
                                ForEach(rows.indices, id: \.self) { index in
                                    HStack(spacing: 2) {
                                        ForEach(rows[index], id: \.self) { key in
                                            Button { session.hint(titles[key] ?? key) } label: {
                                                VStack(spacing: 1) {
                                                    Text(key).font(.system(size: 8, weight: .medium))
                                                    if let icon = icons[key] {
                                                        Image(systemName: icon).font(.system(size: 9)).foregroundStyle(.white)
                                                            .frame(width: 16, height: 16).background(Color.indigo, in: .rect(cornerRadius: 4))
                                                    }
                                                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                                                .background(.background, in: .rect(cornerRadius: 4))
                                            }.buttonStyle(.plain).disabled(titles[key] == nil)
                                        }
                                    }.padding(.horizontal, index == 5 ? 64 : max(0, CGFloat(index - 2) * 6))
                                }
                            }.padding(6).background(SettingsPalette.accent.opacity(0.06), in: .rect(cornerRadius: 16)).padding(.horizontal, 11)
                        } else if session.tool == .type && !session.editing {
                            macKeys
                        } else if session.tool == .mouse {
                            RemotePad(session: session).padding(.horizontal, 11)
                        } else { RemoteControls(session: session).padding(.horizontal, 13) }
                        bottom
                        Capsule().frame(width: 108, height: 4).padding(.vertical, 10)
                    }.frame(width: 302, height: 614)
                        .modifier(RemoteSessionOverlay(session: session))
                }
            }
            Label(session.settings ? "操作菜单" : (session.tool == initial ? caption : session.tool.rawValue),
                  systemImage: session.settings ? "display" : session.tool.symbol)
                .font(.system(size: 15, weight: .semibold))
        }
    }
}

@MainActor
private struct RemoteWideDevice: View {
    let style: RemoteScene
    @StateObject private var session = RemoteDemo()
    @State private var flipped = false

    var body: some View {
        switch style {
        case .landscape:
            VStack(spacing: 26) {
                RemoteDeviceFrame(radius: 55, bezel: 10) {
                    HStack(spacing: 16) {
                        if !session.expanded && !flipped { wing }
                        VStack(spacing: 8) {
                            RemoteCanvasView(session: session).clipShape(.rect(cornerRadius: 12))
                        }
                        if !session.expanded && flipped { wing }
                    }
                    .padding(.horizontal, 37).padding(.vertical, 16)
                    .frame(width: 1090, height: 510)
                    .background(Color(white: 0.075))
                    .overlay(alignment: .leading) {
                        Capsule().fill(.black).frame(width: 24, height: 114).padding(.leading, 7)
                    }
                    .overlay(alignment: .bottom) { Capsule().fill(.white).frame(width: 156, height: 5).padding(.bottom, 7) }
                    .overlay(alignment: .topTrailing) {
                        if session.expanded {
                            RemoteViewportBar(session: session).frame(width: 258)
                                .padding(.horizontal, 12).padding(.vertical, 2)
                                .background(SettingsPalette.surface, in: Capsule()).padding(24)
                        }
                    }
                    .modifier(RemoteSessionOverlay(session: session))
                }
                Button { flipped.toggle() } label: {
                    Label(flipped ? "操作区移到左侧" : "操作区移到右侧", systemImage: "arrow.left.arrow.right")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(SettingsPalette.accent)
                }
            }
        case .pad:
            RemoteDeviceFrame(radius: 23, bezel: 16) {
                VStack(spacing: 14) {
                    HStack(spacing: 24) {
                        RemoteConnection(session: session, wide: true)
                        Divider().frame(height: 18)
                        RemoteViewportBar(session: session).frame(width: 258)
                    }
                    HStack(spacing: 18) {
                        VStack(spacing: 13) {
                            RemoteCanvasView(session: session).clipShape(.rect(cornerRadius: 12))
                                .frame(maxWidth: .infinity).layoutPriority(1)
                            if !session.expanded && session.tool == .mouse {
                                RemotePad(session: session).frame(minHeight: 116)
                            }
                        }
                        if !session.expanded { padTools.frame(width: 248) }
                    }
                }
                .padding(18).frame(width: 966, height: 630)
                .overlay(alignment: .bottom) { Capsule().frame(width: 145, height: 4).padding(.bottom, 6) }
                .modifier(RemoteSessionOverlay(session: session))
            }
        default: EmptyView()
        }
    }

    private var wing: some View {
        VStack(spacing: 13) {
            RemoteConnection(session: session)
            RemoteViewportBar(session: session)
            RemoteControls(session: session)
            RemoteToolStrip(session: session)
        }.padding(15).frame(width: 274)
            .background(SettingsPalette.surface, in: .rect(cornerRadius: 22))
    }

    private var padTools: some View {
        VStack(alignment: .leading, spacing: 16) {
            RemoteToolStrip(session: session)
            Divider()
            if session.tool == .mouse && !session.editing {
                Text("常用快捷键").font(.headline)
                RemoteShortcuts(session: session)
                Divider()
                Text("桌面操作").font(.headline)
                ForEach(["切换窗口", "显示所有窗口", "显示桌面"], id: \.self) { title in
                    Button { session.hint("模拟操作   \(title)") } label: {
                        HStack {
                            Image(systemName: title == "切换窗口" ? "macwindow.on.rectangle" : title == "显示桌面" ? "display" : "rectangle.grid.2x2")
                                .foregroundStyle(SettingsPalette.accent).frame(width: 24)
                            Text(title)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }.frame(height: 24).contentShape(Rectangle())
                    }
                }
                Spacer()
            } else {
                RemoteControls(session: session)
            }
            Divider()
            HStack {
                Text("远端应用").font(.headline)
                Spacer()
                Button("启动台") { session.hint("打开 OneBoard 启动台") }.foregroundStyle(SettingsPalette.accent)
            }
            HStack(spacing: 8) {
                app("访达", "face.smiling", .blue)
                app("Keynote", "play.rectangle.fill", .cyan)
                app("备忘录", "note.text", .orange)
                app("日历", "calendar", .red)
            }
        }
    }

    private func app(_ name: String, _ icon: String, _ color: Color) -> some View {
        Button { session.hint("模拟打开   \(name)") } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                    .frame(width: 39, height: 39).background(color, in: .rect(cornerRadius: 10)).foregroundStyle(.white)
                Text(name).font(.system(size: 10))
            }.frame(maxWidth: .infinity)
        }
    }
}

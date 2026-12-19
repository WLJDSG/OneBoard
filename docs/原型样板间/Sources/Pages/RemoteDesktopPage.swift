import SwiftUI

private enum RemoteScene: String, CaseIterable, Identifiable {
    case phone, landscape, pad, mac, pair, tools, network
    var id: String { rawValue }
    var label: String {
        switch self {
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(state: PrototypeState) {
        self.state = state
        let overlay = state.showcaseOverlay
        _scene = State(initialValue: ["cloudflare", "relay"].contains(overlay) ? .network : RemoteScene(rawValue: overlay) ?? .phone)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                Image(systemName: "display.2").font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(SettingsPalette.accent)
                    .frame(width: 40, height: 40)
                    .background(SettingsPalette.accent.opacity(0.12), in: .rect(cornerRadius: 12))
                Text("OneBoard  远程桌面").font(.system(size: 19, weight: .semibold))
                Spacer()
                SettingsSegmentedPicker(selection: $scene, options: RemoteScene.allCases.map {
                    SettingsPickerOption($0, $0.label)
                })
                Spacer()
                Text("交互原型  ·  模拟会话").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                RemoteGlyph("arrow.counterclockwise", "重置当前场景") { revision += 1 }
            }
            .padding(.horizontal, 34).frame(height: 72)
            .background(SettingsPalette.surface)
            Divider()
            GeometryReader { proxy in
                let scale = min(proxy.size.width / 1200, proxy.size.height / 710)
                Group {
                    switch scene {
                    case .phone:
                        HStack(spacing: 71) {
                            RemotePhone(.mouse, caption: "触控板与快捷键")
                            RemotePhone(.present, caption: "演示翻页")
                            RemotePhone(.shelf, caption: "发送到暂存区", page: 1)
                        }
                    case .landscape: RemoteWideDevice(style: .landscape)
                    case .pad: RemoteWideDevice(style: .pad)
                    case .mac: RemoteMacWindow()
                    case .pair: RemotePairing()
                    case .network: RemoteNetworkPage(overlay: revision == 0 ? state.showcaseOverlay : nil)
                    case .tools:
                        HStack(spacing: 71) {
                            RemotePhone(.type, caption: "文字与附件", page: 3)
                            RemotePhone(.type, caption: "组合键", page: 2, showKeys: true)
                            RemotePhone(.mouse, caption: "快捷键编辑", page: 1, editing: true)
                        }
                    }
                }
                .id(revision)
                .frame(width: 1200, height: 710)
                .scaleEffect(scale)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: scene)
            }
            .padding(.vertical, 7)
            .background(SettingsPalette.canvas)
            .prototypeStatus(.planned("远程桌面"), highlightIterating: state.highlightIteratingOnly)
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
            Text("工作室 Mac").font(.system(size: wide ? 16 : 14, weight: .semibold))
            Spacer(minLength: 1)
            Image(systemName: "lock.fill").foregroundStyle(.green).font(.system(size: 10))
            Text(wide ? "局域网直连   ·   12 ms" : "直连  12 ms")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            RemoteGlyph("ellipsis.circle", "会话设置") { session.settings = true }
        }
    }
}

@MainActor
private struct RemoteViewportBar: View {
    @ObservedObject var session: RemoteDemo

    var body: some View {
        HStack(spacing: 7) {
            Button { session.direct.toggle() } label: {
                Label(session.direct ? "触屏" : "指针", systemImage: session.direct ? "hand.tap" : "cursorarrow")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SettingsPalette.accent)
                    .padding(.horizontal, 11).frame(height: 28)
                    .background(SettingsPalette.accent.opacity(0.1), in: Capsule())
            }.help("切换指针与触屏")
            Spacer(minLength: 4)
            Button { session.magnify() } label: {
                Label(session.zoom == 1 ? "适应" : "175%", systemImage: session.zoom == 1 ? "plus.magnifyingglass" : "minus.magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
            }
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
                    ZStack {
                        Color.black.opacity(0.35).onTapGesture { session.settings = false }
                        VStack(alignment: .leading, spacing: 17) {
                            HStack {
                                Text("会话设置").font(.headline)
                                Spacer()
                                RemoteGlyph("xmark", "关闭") { session.settings = false }
                            }
                            Label("工作室 Mac  ·  局域网直连", systemImage: "lock.fill").foregroundStyle(.secondary)
                            Toggle("手势提示", isOn: $session.gestures)
                            Toggle("三指拖拽", isOn: $session.threeFinger)
                            Divider()
                            Button("断开连接") {
                                session.settings = false
                                session.ended = true
                            }.foregroundStyle(Color.red).frame(maxWidth: .infinity)
                        }
                        .toggleStyle(.switch).padding(20).frame(width: 268)
                        .background(SettingsPalette.surface, in: .rect(cornerRadius: 18))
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
private struct RemotePhone: View {
    @StateObject private var session: RemoteDemo
    let caption: String
    let initial: RemoteTool

    init(_ tool: RemoteTool, caption: String, page: Int = 0, showKeys: Bool = false, editing: Bool = false) {
        _session = StateObject(wrappedValue: RemoteDemo(tool, page: page, showKeys: showKeys, editing: editing))
        self.caption = caption
        initial = tool
    }

    var body: some View {
        VStack(spacing: 18) {
            RemoteDeviceFrame {
                VStack(spacing: 0) {
                    RemotePhoneStatus()
                    RemoteConnection(session: session).padding(.horizontal, 15).frame(height: 42)
                    if session.expanded { Spacer() }
                    RemoteCanvasView(session: session).clipShape(.rect(cornerRadius: session.expanded ? 0 : 10))
                        .padding(.horizontal, session.expanded ? 0 : 11)
                    RemoteViewportBar(session: session).padding(.horizontal, 14).frame(height: 46)
                    if session.expanded {
                        Spacer()
                    } else {
                        RemoteControls(session: session).padding(.horizontal, 13)
                        RemoteToolStrip(session: session).padding(.horizontal, 12).padding(.top, 12)
                    }
                    Capsule().frame(width: 108, height: 4).padding(.vertical, 10)
                }.frame(width: 302, height: 614)
                    .modifier(RemoteSessionOverlay(session: session))
            }
            Label(session.tool == initial ? caption : session.tool.rawValue, systemImage: session.tool.symbol)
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
                        if session.expanded { RemoteViewportBar(session: session).frame(width: 220).padding(24).foregroundStyle(.white) }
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
                        RemoteViewportBar(session: session).frame(width: 208)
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

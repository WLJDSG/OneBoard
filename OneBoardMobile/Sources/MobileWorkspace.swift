import SwiftUI

@MainActor
struct MobileWorkspace: View {
    @ObservedObject var session: RemoteSession
    #if ONEBOARD_REMOTE_UI_TESTS
    @ObservedObject private var inputMetrics = MobileFixture.inputMetrics
    #endif
    let target: String
    @StateObject private var viewport = MobileViewport()
    @StateObject private var attachments = MobileAttachments()
    @State private var mode: Mode = .pointer
    @State private var fullScreen = false
    @State private var editing = false
    @State private var showGuide = false
    @State private var confirmSaving = false
    @State private var selectedApplication: RemoteApplication?
    @State private var pendingApplication: RemoteApplication?
    @AppStorage("remote.boardPins") private var pins = ""
    @State private var transientStatus = ""
    @State private var modifiers: Set<UInt16> = []
    @State private var showModifiers = false
    @State private var rotationFailed = false
    @AppStorage("remote.toolsLeft") private var toolsLeft = false
    @AppStorage("remote.shortcuts") private var shortcuts = MobileShortcut.defaults
    @State private var customShortcuts = CustomMobileShortcut.load()
    @Environment(\.scenePhase) private var phase

    private enum Mode { case pointer, slides, keyboard, files, board }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let wide = size.width >= 700 && size.width > size.height * 1.15
            let tablet = size.height >= 600 && size.width >= 880
            let stacked = !(wide || tablet)
            Group {
                if session.padOnly {
                    ZStack(alignment: .topTrailing) {
                        if mode == .keyboard {
                            keyboard.padding(.top, 50)
                        } else {
                            pad.frame(maxWidth: .infinity, maxHeight: .infinity)
                                .ignoresSafeArea(.container, edges: .all)
                        }
                        HStack(spacing: 8) {
                            if showModifiers && mode != .keyboard { modifierButtons }
                            if mode != .keyboard { Button { showModifiers.toggle() } label: {
                                Image(systemName: "command").frame(width: 44, height: 44)
                            }.accessibilityLabel("修饰键") }
                            keyboardButton
                            Button { setPadOnly(false) } label: {
                                Image(systemName: "display").frame(width: 44, height: 44)
                            }.accessibilityLabel("返回画面")
                        }.buttonStyle(.plain).padding(.horizontal, 6)
                            .background(.regularMaterial, in: Capsule()).padding(6)
                    }
                } else {
                    VStack(spacing: 6) {
                        header
                        if fullScreen {
                            video
                        } else if stacked {
                            let limit = min(max(80, size.height - 560), size.height * 0.41)
                            let base = max(52, min(size.width * 0.65, limit))
                            let height = base + max(0, size.height - 56 - base) * viewport.expansion
                            video.frame(height: height)
                            if viewport.expansion < 1 {
                                controls.frame(height: max(0, size.height - 62 - height), alignment: .top)
                                    .clipped().opacity(1 - viewport.expansion)
                                    .allowsHitTesting(viewport.expansion < 0.1)
                            }
                        } else {
                            HStack(spacing: 14 * (1 - viewport.expansion)) {
                                if toolsLeft { tools(tablet: tablet) }
                                video
                                if !toolsLeft { tools(tablet: tablet) }
                            }
                        }
                    }
                }
            }
            .statusBarHidden(session.padOnly || fullScreen)
            .persistentSystemOverlays(session.padOnly || fullScreen ? .hidden : .automatic)
            .padding(.horizontal, fullScreen || session.padOnly ? 0 : 12)
            .padding(.bottom, fullScreen || session.padOnly ? 0 : 6)
            .onChange(of: size) { _, _ in release() }
        }
        .tint(Color.accentColor)
        .background(Color(uiColor: .systemBackground))
        .animation(.easeOut(duration: 0.18), value: fullScreen)
        .sheet(isPresented: $editing) { MobileShortcutEditor(pins: $pins, boardKeys: session.boardKeys, order: $shortcuts, customShortcuts: $customShortcuts) }
        .confirmationDialog("打开应用",isPresented:$viewport.showApplications) {
            Button("启动台") { session.openLaunchpad() }
            ForEach(session.applications) { app in
                Button(app.name) { release(); selectedApplication = app }
            }
        }
        .task(id: selectedApplication?.id) {
            // UIKit cannot present the alert while dismissing the nested menu or action sheet.
            guard let choice = selectedApplication else { return }
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            selectedApplication = nil
            guard phase == .active, session.connected, session.controlling,
                  session.applications.contains(choice) else { return }
            pendingApplication = choice
        }
        .alert("记住这台 Mac？", isPresented: $confirmSaving) {
            Button("记住这台 Mac") { session.saveForCloud() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("在本机和 Mac 上都确认后，下次可在已记住的设备中直接请求连接。")
        }
        .alert("在 Mac 上打开应用？", isPresented: Binding(
            get: { pendingApplication != nil }, set: { if !$0 { pendingApplication = nil } }
        ), presenting: pendingApplication) { app in
            Button("打开") {
                if session.connected && session.controlling { session.openApplication(app) }
            }
            Button("取消", role: .cancel) {}
        } message: { app in
            Text("将在 Mac 上打开 \(app.name)。")
        }
        .alert("无法切换横屏", isPresented: $rotationFailed) {
            Button("好", role: .cancel) {}
        }
        .onChange(of: session.padOnly, initial: true) { _, enabled in
            MobileOrientation.rotate(enabled) { session.padOnly = false; rotationFailed = true }
        }
        .onChange(of: viewport.zoom > 1) { _, zooming in session.setZoomDetail(zooming) }
        .onChange(of: phase) { _, state in
            if state != .active {
                selectedApplication = nil
                pendingApplication = nil
                release()
            }
        }
        .task(id: session.status) {
            transientStatus = session.status
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { transientStatus = "" }
        }
        .onChange(of: session.controlling) { _, allowed in
            if allowed { viewport.endGesture() }
            else { editing = false; setPadOnly(false); selectedApplication = nil; pendingApplication = nil; release() }
        }
        .onDisappear {
            release()
            MobileOrientation.rotate(false) {}
            session.setZoomDetail(false)
            attachments.clear()
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Label(session.viewer?.name ?? target, systemImage: "macmini").font(.subheadline.weight(.semibold))
                    .lineLimit(1).truncationMode(.middle)
                    #if ONEBOARD_REMOTE_UI_TESTS
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("remote.metrics")
                    .accessibilityValue(Text(verbatim: inputMetrics.summary))
                    #endif
                if !session.route.isEmpty {
                    Text(session.route).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if session.searchRegion != nil {
                Button("退出搜索") {
                    session.key(code: 53, down: true)
                    session.key(code: 53, down: false)
                    session.searchRegion = nil
                    mode = .pointer
                    viewport.fit()
                }.font(.subheadline)
            } else if !fullScreen { qualityMenu }
            if viewport.zoom > 1 && (session.searchRegion == nil || viewport.expansion > 0) {
                Button { release(); viewport.fit() } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 36, height: 44)
                }.accessibilityLabel("适应窗口")
            }
            expandButton
            if session.controlling {
                Button { release(); session.relinquishControl() } label: {
                    Image(systemName: "eye").frame(width: 38, height: 44)
                }.accessibilityLabel("切回只看")
            }
            Button(role: .destructive) {
                release()
                session.stop()
            } label: {
                Image(systemName: "xmark.circle").frame(width: 40, height: 44)
            }.accessibilityLabel("断开连接")
        }
        .padding(.horizontal, fullScreen ? 12 : 0)
        .buttonStyle(.plain)
    }

    private func actionStrip(wide: Bool) -> some View {
        HStack(spacing: 0) {
            if session.controlling {
                Button { setPadOnly(true) } label: { Label("纯触控板", systemImage: "rectangle.landscape.rotate") }
                Spacer(minLength: 0)
                Button { release(); mode = .slides } label: { Label("演示", systemImage: "play.rectangle") }
                Spacer(minLength: 0)
            }
            Button { release(); mode = .files } label: { Label("暂存", systemImage: "tray.full") }
            if session.viewer?.cloudID == nil && session.viewer?.pairing.choice == nil {
                Spacer(minLength: 0)
                Button { confirmSaving = true } label: { Label("记住这台 Mac", systemImage: "bookmark") }
            }
            if session.controlling {
                Spacer(minLength: 0)
                Button { viewport.showApplications = true } label: { Label("打开应用", systemImage: "square.grid.3x3") }
                if session.desktopControl {
                    Spacer(minLength: 0)
                    Menu {
                        ForEach(DesktopAction.allCases, id: \.self) { action in
                            Button(action.title) { session.sendDesktopAction(action) }
                        }
                    } label: { Label("桌面操作", systemImage: "macwindow.on.rectangle") }
                }
            }
            if wide {
                Spacer(minLength: 0)
                Button { toolsLeft.toggle() } label: {
                    Label(toolsLeft ? "横屏工具靠右" : "横屏工具靠左", systemImage: toolsLeft ? "sidebar.right" : "sidebar.left")
                }
            }
            Spacer(minLength: 0)
            Button { showGuide = true } label: { Label("手势说明", systemImage: "hand.draw") }
            .alert("手势说明", isPresented: $showGuide) {
                Button("好", role: .cancel) {}
            } message: {
                Text("画面上双指缩放。触控板上单指移动，轻点单击，双击打开，第二次按住拖动。双指轻点右键，滑动滚动。三指或四指左右滑切换桌面，上滑打开调度中心，下滑查看应用窗口。四指捏合打开启动台，张开显示桌面。五指捏合选择应用。")
            }
        }
        .labelStyle(RemoteActionLabel())
        .buttonStyle(.plain).foregroundStyle(.secondary)
    }

    private var video: some View {
        GeometryReader { geometry in
            let size = searchSize(in: geometry.size)
            videoCanvas.frame(width: size.width, height: size.height)
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
    }

    private func searchSize(in bounds: CGSize) -> CGSize {
        guard viewport.expansion == 0, let area = session.searchRegion, viewport.media.width > 0, viewport.media.height > 0 else { return bounds }
        let ratio = area.width * viewport.media.width / (area.height * viewport.media.height)
        return CGSize(width: min(bounds.width, bounds.height * ratio), height: min(bounds.height, bounds.width / ratio))
    }

    private var videoCanvas: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                MobileSurface(session: session, viewport: viewport)
                if session.videoTrack == nil || viewport.media.width == 0 {
                    Label("等待画面", systemImage: "display")
                        .foregroundStyle(.white).font(.callout)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }
                if let hint = viewport.hint {
                    Text(hint).font(.caption.bold()).padding(8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(6).allowsHitTesting(false)
                } else if session.controlling && !transientStatus.isEmpty {
                    Text(transientStatus).font(.caption).lineLimit(2).padding(6)
                        .background(.regularMaterial, in: Capsule())
                        .padding(6).allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: fullScreen ? 0 : 14))
            .onChange(of: proxy.size, initial: true) { _, newSize in
                if let area = session.searchRegion, viewport.expansion == 0 { viewport.frameSearch(area, in: newSize) }
                else { viewport.shift(.zero, viewport: newSize) }
            }
            .onChange(of: session.searchRegion) { _, area in
                viewport.expansion = 0
                if let area { viewport.frameSearch(area, in: proxy.size) }
                else { viewport.fit() }
            }
            .onChange(of: viewport.media) { _, _ in
                if let area = session.searchRegion, viewport.expansion == 0 { viewport.frameSearch(area, in: proxy.size) }
            }
        }
    }

    private var expandButton: some View {
        Button {
            release()
            viewport.expansion = 0
            fullScreen.toggle()
        } label: {
            Image(systemName: fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(fullScreen ? Text("退出全屏") : Text("全屏"))
    }

    private var qualityMenu: some View {
        Menu {
            Picker("画质", selection: $session.videoQuality) {
                ForEach(RemoteVideoQuality.selectableCases, id: \.self) { quality in
                    Text(verbatim: quality.label).tag(quality)
                }
            }
            Picker("帧率", selection: $session.videoFrameRate) {
                ForEach(RemoteVideoFrameRate.allCases, id: \.self) { rate in
                    Text(verbatim: rate.label).tag(rate)
                }
            }
            Divider()
            if viewport.media.width > 0 {
                Text("当前画面 \(Int(viewport.media.width), format: .number.grouping(.never)) × \(Int(viewport.media.height), format: .number.grouping(.never))")
                    .accessibilityIdentifier("remote.renderedSize")
            }
            if let fps = session.confirmedVideoFPS {
                Text("当前帧率 \(fps) fps")
            }
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: (session.confirmedVideoQuality ?? session.videoQuality).label)
                Image(systemName: "chevron.down").font(.caption2.bold())
            }.frame(minHeight: 44)
        }.accessibilityIdentifier("remote.quality")
            .font(.subheadline.weight(.medium))
    }

    private func tool(_ title: String, _ symbol: String, _ id: String, selected: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button {
            release()
            UISelectionFeedbackGenerator().selectionChanged()
            action()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 19, weight: .medium)).frame(height: 23)
                Text(verbatim: title).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            .background(selected ? Color.accentColor.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("remote.mode." + id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var toolbar: some View {
        HStack(spacing: 3) {
            tool("触控板", "rectangle.and.hand.point.up.left", "pointer", selected: mode == .pointer) { mode = .pointer }
            tool("键盘", "keyboard", "keyboard", selected: mode == .keyboard) { mode = .keyboard }
            tool("速启面板", "square.grid.2x2", "board", selected: mode == .board) {
                mode = .board
                session.refreshBoardKeys()
            }.disabled(!session.desktopControl)
            tool("快捷搜索", "magnifyingglass", "search") {
                session.searchRegion = nil
                session.quickSearch()
                mode = .keyboard
            }.disabled(!session.desktopControl)
        }
    }

    private var board: some View {
        RemoteKeyGrid(session: session, pins: $pins)
    }

    private func tools(tablet: Bool) -> some View {
        let width: CGFloat = tablet ? 490 : 375
        return controls(tablet: tablet)
            .frame(width: width).frame(width: width * (1 - viewport.expansion)).clipped()
            .opacity(1 - viewport.expansion).allowsHitTesting(viewport.expansion < 0.1)
    }

    private var controls: some View { controls(tablet: false, wide: false) }

    @ViewBuilder private var pairingNotice: some View {
        if let result = session.pairingResult {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(result.title).font(.headline)
                    Text(result.detail).font(.callout)
                    if result == .view || result == .document {
                        Text("按需唤醒取决于网络。锁屏后需在 Mac 上解锁。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("remote.pairResult")
                Button("完成") { session.pairingResult = nil }.buttonStyle(.borderless)
            }
            .padding(14).frame(maxWidth: 480, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        }
    }

    private func setPadOnly(_ enabled: Bool) {
        release()
        showModifiers = false
        mode = .pointer
        fullScreen = false
        viewport.fit()
        session.padOnly = enabled
    }

    private var keyboardButton: some View {
        Button {
            release()
            mode = mode == .keyboard ? .pointer : .keyboard
        } label: {
            Image(systemName: mode == .keyboard ? "keyboard.chevron.compact.down" : "keyboard")
                .frame(width: 44, height: 44)
        }.accessibilityLabel(mode == .keyboard ? "返回触控板" : "键盘")
            .accessibilityIdentifier("remote.mode.keyboard")
    }

    private var keyboard: some View {
        MobileKeyboard(session: session, attachments: attachments)
    }

    private func modifier(_ code: UInt16, _ symbol: String) -> some View {
        Button {
            let down = modifiers.insert(code).inserted
            if !down { modifiers.remove(code) }
            session.key(code: code, down: down)
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            Text(verbatim: symbol).font(.title3.weight(.medium))
                .frame(width: 44, height: session.padOnly ? 44 : 56)
                .foregroundStyle(modifiers.contains(code) ? Color.white : .primary)
                .background(modifiers.contains(code) ? Color.accentColor : Color(uiColor: .secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain).accessibilityAddTraits(modifiers.contains(code) ? .isSelected : [])
    }

    @ViewBuilder private var modifierButtons: some View {
        modifier(55, "⌘"); modifier(58, "⌥"); modifier(59, "⌃"); modifier(56, "⇧")
    }

    private func controls(tablet: Bool, wide: Bool = true) -> some View {
        VStack(spacing: 4) {
            actionStrip(wide: wide)
            if session.controlling { shortcutBar }
            pairingNotice
            if !session.controlling {
                Text(session.status).font(.callout).foregroundStyle(.secondary)
                if mode == .files { MobileFilePanel(session: session, attachments: attachments) }
                else { Spacer() }
            } else {
                Group {
                    switch mode {
                    case .pointer: pad
                    case .slides: ScrollView { slides }
                    case .keyboard: keyboard
                    case .files: MobileFilePanel(session: session, attachments: attachments)
                    case .board: board
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                toolbar
            }
        }
    }

    private var shortcutBar: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(session.boardKeys.filter { BoardPin.contains($0, in: pins) }) { item in
                        Button { session.runBoardKey(item) } label: {
                            Text(verbatim: item.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                .padding(.horizontal, 12).frame(minHeight: 44)
                                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    ForEach(MobileShortcut.list(shortcuts), id: \.self) { shortcut in
                        Button { shortcut.send(session) } label: {
                            Text(verbatim: shortcut.legend).font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 6).frame(minWidth: 64, minHeight: 44)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                        }.accessibilityLabel(shortcut.action)
                    }
                    ForEach(customShortcuts) { shortcut in
                        Button { shortcut.send(session) } label: {
                            Text(verbatim: shortcut.legend).font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 6).frame(minWidth: 64, minHeight: 44)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                        }.accessibilityLabel(shortcut.title)
                    }
                }
            }
            .frame(height: 44)
            .accessibilityIdentifier("remote.shortcuts")
            Button { release(); session.refreshBoardKeys(); editing = true } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
            }.accessibilityLabel("编辑快捷键")
        }.buttonStyle(.plain)
    }

    private var pad: some View {
        MobileSurface(session: session, viewport: viewport, pad: true)
            .accessibilityLabel("触控板")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.accentColor.opacity(0.085),
                        in: RoundedRectangle(cornerRadius: session.padOnly ? 0 : 20, style: .continuous))
    }

    private var slides: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button { session.sendPresentationAction(.play) } label: {
                    Label("开始放映", systemImage: "play.fill")
                        .frame(maxWidth: .infinity, minHeight: 40)
                }.buttonStyle(.bordered)
                Button { session.sendPresentationAction(.black) } label: {
                    Label("黑屏 / 恢复", systemImage: "rectangle.fill")
                        .frame(maxWidth: .infinity, minHeight: 40)
                }.buttonStyle(.bordered)
            }
            HStack(spacing: 8) {
                Button { MobileShortcut.left.send(session) } label: {
                    Label("上一页", systemImage: "chevron.left")
                        .frame(maxWidth: .infinity, minHeight: 62)
                }.buttonStyle(.bordered)
                Button { MobileShortcut.right.send(session) } label: {
                    Label("下一页", systemImage: "chevron.right")
                        .frame(maxWidth: .infinity, minHeight: 62)
                }.buttonStyle(.borderedProminent)
            }
            Button { session.sendPresentationAction(.exit) } label: {
                Text("结束放映（Esc）").frame(maxWidth: .infinity, minHeight: 36)
            }.buttonStyle(.bordered)
        }
        .font(.subheadline.bold())
        .frame(maxWidth: .infinity)
    }

    private func release() {
        modifiers.removeAll()
        viewport.endGesture()
        session.releaseAll()
    }
}


@MainActor
private struct RemoteActionLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label(configuration).labelStyle(.iconOnly).font(.system(size: 17, weight: .medium))
            .frame(minWidth: 30, maxWidth: 46, minHeight: 38)
            .contentShape(Rectangle())
    }
}

@MainActor
private struct RemoteKeyGrid: View {
    @ObservedObject var session: RemoteSession
    @Binding var pins: String
    @State private var pinning = false
    private let rows = [(1...12).map { "F" + String($0) }] +
        ["1234567890", "QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM"].map { $0.map(String.init) } + [["Space"]]

    var body: some View {
        GeometryReader { geometry in
            let height = max(42, min(68, (geometry.size.height - 74) / 6))
            ScrollView {
                VStack(spacing: 5) {
                    HStack {
                        Text("速启面板").font(.subheadline.weight(.semibold))
                        Spacer()
                        Button(pinning ? "完成" : "固定到快捷栏") { pinning.toggle() }.font(.caption)
                        Button { session.refreshBoardKeys() } label: {
                            Image(systemName: "arrow.clockwise").frame(width: 36, height: 38)
                        }.accessibilityLabel("刷新快捷键")
                    }
                    if session.boardKeys.isEmpty {
                        Text("请在 Mac 的 OneBoard 设置中绑定快捷键。").font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(rows.indices, id: \.self) { index in
                        HStack(spacing: 3) {
                            ForEach(rows[index], id: \.self) { key in
                                cap(key, height: height)
                            }
                        }
                        .padding(.horizontal, index == 5 ? geometry.size.width * 0.23 : CGFloat(max(0, index - 2)) * 10)
                    }
                }
                .padding(.horizontal, 4)
            }.scrollBounceBehavior(.basedOnSize)
        }
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func tint(_ color: String) -> Color {
        switch color {
        case "green": .green
        case "indigo": .indigo
        case "red": .red
        case "pink": .pink
        case "orange": .orange
        case "purple": .purple
        case "teal": .teal
        case "mint": .mint
        case "cyan": .cyan
        case "gray": .gray
        default: .blue
        }
    }

    private func cap(_ key: String, height: CGFloat) -> some View {
        let item = session.boardKeys.first { $0.id == key }
        let pinned = item.map { BoardPin.contains($0, in: pins) } ?? false
        return Button {
            guard let item else { return }
            if pinning { BoardPin.toggle(item, pins: &pins) }
            else { session.runBoardKey(item) }
        } label: {
            VStack(spacing: 3) {
                if let item {
                    if let image = session.boardIcons[key] {
                        Image(uiImage: image).resizable().scaledToFit().frame(width: 22, height: 22)
                    } else {
                        Image(systemName: item.visual.symbol).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white).frame(width: 21, height: 21)
                            .background(tint(item.visual.color).gradient, in: RoundedRectangle(cornerRadius: 5))
                    }
                }
                Text(verbatim: key).font(.system(size: item == nil ? 11 : 9, weight: .medium))
            }.padding(.horizontal, 1)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .foregroundStyle(item == nil ? Color.secondary : Color.accentColor)
            .background(item == nil ? Color(uiColor: .tertiarySystemFill) : Color(uiColor: .systemBackground),
                        in: RoundedRectangle(cornerRadius: 7))
            .overlay(alignment: .topTrailing) {
                if pinned { Circle().fill(Color.accentColor).frame(width: 5, height: 5).padding(3) }
            }
        }
        .buttonStyle(.plain).disabled(item == nil)
        .contextMenu {
            if let item { Text(item.title + "  " + item.legend) }
        }
        .accessibilityIdentifier("remote.binding." + key)
        .accessibilityLabel((item?.title ?? key) + " " + (item?.legend ?? ""))
        .accessibilityAddTraits(pinned ? .isSelected : [])
    }
}

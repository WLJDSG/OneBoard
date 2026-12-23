import SwiftUI
import AppKit
import UniformTypeIdentifiers


@MainActor
struct CaptureWorkbenchView: View {
    @ObservedObject var model: CaptureViewModel
    @State var aiVisible = false
    @State var sortOrder = [KeyPathComparator(\CaptureFlow.timestamp)]
    @State var copied = false
    @State var showAIActivity = false
    @State var activityTask: Task<Void, Never>?
    @State var copiedTask: Task<Void, Never>?
    @State var breakpointBody = ""
    @State var favoriteTitle = ""
    @State var favoriteTags = ""
    @State var favoriteNotes = ""
    @State var editingBreakpoint: String?
    @State var runningApps: [NSRunningApplication] = []
    @StateObject var localMockServer = CaptureLocalMockServer()
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
    @State var showLocalMock = false
    @Environment(\.accessibilityReduceMotion) var reducedMotion
    @FocusState var searchFocused: Bool

    var body: some View {
        let _ = themeObserver.revision
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                sidebar.frame(width: 186)
                Divider()
                HSplitView {
                    traffic.frame(minWidth: 550)
                    if aiVisible {
                        ai.frame(minWidth: 330, idealWidth: 360, maxWidth: 410)
                            .transition(.opacity.combined(with: .offset(x: reducedMotion ? 0 : 8)))
                    }
                }
            }
            Divider()
            footer
        }
        .frame(minWidth: aiVisible ? 1080 : 900, minHeight: 640)
        .font(pluginThemeFont(size: 12)).foregroundStyle(PluginPalette.ink)
        .background(PluginBackdrop()).tint(PluginPalette.accent)
        .buttonStyle(PluginActionStyle())
        .sheet(isPresented: $model.showSetup) { setup }
        .sheet(isPresented: $model.showCertificate) { certificateSheet }
        .sheet(isPresented: $model.showSend) { sendSheet }
        .sheet(isPresented: $model.showReplay) { replaySheet }
        .sheet(isPresented: $model.showRules) { rulesSheet }
        .sheet(isPresented: $model.showHistory) { historySheet }
        .sheet(isPresented: $model.showBatch) { batchSheet }
        .sheet(isPresented: $model.showCompare) { compareSheet }
        .sheet(isPresented: $model.showFavoriteEditor) { favoriteSheet }
        .sheet(isPresented: $showLocalMock) { localMockSheet }
        .alert("删除历史会话？", isPresented: $model.showDeleteHistory) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { Task { await model.deleteHistory() } }
        } message: { Text("将删除“\(model.deleteCandidate?.name ?? "")”中的请求和消息，独立收藏会保留。") }
        .alert("清空当前会话？", isPresented: $model.showClear) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { Task { await model.clear() } }
        } message: { Text("删除本次请求，已收藏的独立快照会保留。") }
        .alert("在独立工作区实现？", isPresented: $model.showAgentConfirmation) {
            Button("取消", role: .cancel) {}
            Button("开始实现") { model.implement() }
        } message: {
            Text("执行器：\(model.agentName)\n项目：\(model.targetProject?.path ?? "未选择")\nGit 干净项目创建独立工作区；有未提交内容或非 Git 项目创建文件副本，再交给执行器读取和修改，并使用其当前登录账号。任务内容为上方生成的方案。\(model.agentName == "Claude Code" ? "此适配器仅允许文件工具，测试需要手动运行。" : "执行器可在工作区运行检查。")")
        }
        .task { await model.load() }
        .onChange(of: model.analyzing) { _, busy in
            activityTask?.cancel(); showAIActivity = false
            if busy { activityTask = Task { try? await Task.sleep(for: .milliseconds(200)); if !Task.isCancelled { showAIActivity = true } } }
        }
        .onDisappear { copiedTask?.cancel(); activityTask?.cancel() }
        .onChange(of: model.includeBody) { _, _ in model.refreshPreview() }
    }
    var header: some View {
        HStack(spacing: 12) {
            PluginBadgeIcon(symbol: "network", color: .cyan, size: 28)
            Text("网络抓包").font(.system(size: 15, weight: .semibold))
            HStack(spacing: 6) {
                Circle()
                    .fill(model.state == .running ? PluginPalette.teal : Color.secondary.opacity(0.45))
                    .frame(width: 6, height: 6)
                Text(model.state.rawValue)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(model.state == .running ? PluginPalette.teal : PluginPalette.muted)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background((model.state == .running ? PluginPalette.teal : Color.primary).opacity(0.07), in: Capsule())
            Spacer()
            if model.active {
                if model.state != .replayReady {
                    Button(model.state == .paused ? "继续记录" : "暂停记录") { model.pause() }
                        .disabled(model.state != .paused && model.state != .running)
                }
                Button("停止") { model.stop() }.disabled(model.state == .stopping)
            } else {
                Button { model.start() } label: { Label("开始抓包", systemImage: "play.fill") }
                    .buttonStyle(PluginActionStyle(prominent: true))
            }
            PluginPanelIconButton(icon: "sidebar.right", title: aiVisible ? "收起 AI 助手" : "展开 AI 助手", selected: aiVisible) {
                withAnimation(reducedMotion ? nil : (aiVisible ? CaptureMotion.exit : CaptureMotion.enter)) { aiVisible.toggle() }
            }
            PluginPanelIconButton(icon: "slider.horizontal.3", title: "抓包设置") { model.showSetup = true }.disabled(model.active)
        }.padding(.horizontal, 20).padding(.vertical, 11)
    }
    var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("工作区").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 6)
            navigation("本次抓包", "tray.full", model.flows.count)
            navigation("我的收藏", "star", model.favorites.count)
            navigation("重放记录", "arrow.clockwise", model.flows.filter { $0.replayOf != nil }.count)
            Button { model.showHistory = true; Task { await model.load() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath").frame(width: 16)
                    Text("历史会话")
                    Spacer()
                }
            }
            .buttonStyle(FeatureSelectionStyle(selected: false))
            Divider().padding(.vertical, 8)
            Text("工具").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 4)
            Button { model.showRules = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "point.topleft.down.curvedto.point.bottomright.up").frame(width: 16)
                    Text("规则与断点")
                    Spacer()
                    if !model.rules.isEmpty {
                        Text("\(model.rules.count)")
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                }
            }
            .buttonStyle(FeatureSelectionStyle(selected: false))
            Button { showLocalMock = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "server.rack").frame(width: 16)
                    Text(PluginHostBridge.localize("本地 Mock 服务"))
                    Spacer()
                    if localMockServer.isRunning {
                        HStack(spacing: 4) {
                            Circle().fill(PluginPalette.teal).frame(width: 6, height: 6)
                            Text(":\(localMockServer.port)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(PluginPalette.teal)
                        }
                    } else if !localMockServer.routes.isEmpty {
                        Text("\(localMockServer.routes.count)")
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(FeatureSelectionStyle(selected: false))
            Button { model.showSetup = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield").frame(width: 16)
                    Text("设备与证书")
                    Spacer()
                    Circle()
                        .fill(model.isCertificateTrusted ? PluginPalette.teal : PluginPalette.warning)
                        .frame(width: 6, height: 6)
                }
            }
            .buttonStyle(FeatureSelectionStyle(selected: false))
            .disabled(model.active)
            .help(model.certificateStatus)
            navigation("连接与消息", "point.3.connected.trianglepath.dotted", model.flows.filter { ["TCP", "UDP", "DNS"].contains($0.method) }.count)
            Spacer()
            Button { Task { await model.newSession() } } label: {
                Label("新建会话", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .disabled(model.active)
        }.padding(10)
    }
    func navigation(_ title: String, _ icon: String, _ count: Int) -> some View {
        Button { model.changeScope(title) } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 16)
                Text(title)
                Spacer()
                Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
            }
        }.buttonStyle(FeatureSelectionStyle(selected: model.scope == title))
    }
}

@MainActor
public final class CaptureWindowManager: NSObject, NSWindowDelegate {
    public static let shared = CaptureWindowManager()
    private var window: NSWindow?
    public private(set) var model: CaptureViewModel?
    private var deferredReleaseTask: Task<Void, Never>?

    public func show() {
        deferredReleaseTask?.cancel()
        deferredReleaseTask = nil
        if window == nil {
            let model = CaptureViewModel(); self.model = model
            let w = PluginManagedWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 830), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.delegate = self
            w.title = PluginHostBridge.localize("网络抓包"); w.isReleasedWhenClosed = false; w.minSize = NSSize(width: 920, height: 680)
            w.isMovableByWindowBackground = false
            let host = NSHostingView(rootView: CaptureWorkbenchView(model: model)); host.sizingOptions = []
            w.contentView = host; w.center(); window = w
            PluginAuxiliaryWindowFocus.registerWindow(w, role: .persistent, windowID: "NetworkCaptureWindow")
        }
        if let window {
            PluginAuxiliaryWindowFocus.beginPresentation(window: window, role: .persistent, activateApp: true)
        }
    }

    public func toggleFromShortcut() {
        if let window, window.isVisible, NSApp.isActive, window.isKeyWindow {
            window.orderOut(nil)
            PluginAuxiliaryWindowFocus.endPresentation(window: window, restoreFocus: true)
            return
        }
        show()
    }

    public func bringToFront() {
        guard let window else { return }
        PluginAuxiliaryWindowFocus.beginPresentation(window: window, role: .persistent, activateApp: true)
    }

    public func windowWillClose(_ notification: Notification) {
        model?.cancelAnalysis()
        scheduleDeferredReleaseIfIdle()
        if let closed = notification.object as? NSWindow {
            PluginAuxiliaryWindowFocus.endPresentation(window: closed, restoreFocus: true)
        }
    }

    private func scheduleDeferredReleaseIfIdle() {
        deferredReleaseTask?.cancel()
        deferredReleaseTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.window?.isVisible != true, self.model?.runtime.isRunning != true else { return }
            if let existing = self.window {
                PluginAuxiliaryWindowFocus.unregisterWindow(existing)
            }
            self.window?.delegate = nil
            self.window?.contentView = nil
            self.window = nil
            self.model = nil
            self.deferredReleaseTask = nil
        }
    }

    public func shutdown() async {
        deferredReleaseTask?.cancel()
        deferredReleaseTask = nil
        await model?.shutdown()
    }
}

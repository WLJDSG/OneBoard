import AppKit
import AVFoundation
import AVKit
import SwiftUI

@MainActor
final class RecordingPreviewWindowManager {
    static let shared = RecordingPreviewWindowManager()
    var panel: NSPanel?
    var player: AVPlayer?
    private var previousExternalApplication: NSRunningApplication?

    init() {}

    func show(record: ScreenshotHistoryRecord) {
        close(restoreFocus: false)
        guard let url = ScreenshotHistoryStore.shared.videoURL(for: record) else {
            let alert = NSAlert()
            alert.messageText = L10n.tr("录屏文件不存在")
            alert.informativeText = L10n.tr("桌面上的原始 MP4 文件已被移动或删除。")
            alert.runModal()
            return
        }
        let player = AVPlayer(url: url)
        self.player = player

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 596),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // 同上：管理器持有 panel 强引用，必须自行管理生命周期。
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.center()
        panel.contentView = NSHostingView(
            rootView: RecordingPreviewPopupView(
                player: player,
                record: record,
                videoURL: url,
                onClose: { [weak self] in self?.close() }
            )
        )
        previousExternalApplication = PluginAuxiliaryWindowFocus.capturePreviousExternalApplication()
        self.panel = panel
        PluginAuxiliaryWindowFocus.registerWindow(panel, role: .referenceFloating, windowID: "RecordingPreviewPanel")
        PluginAuxiliaryWindowFocus.beginPresentation(window: panel, role: .referenceFloating, activateApp: true)
        player.play()
    }

    func close(restoreFocus: Bool = true) {
        let old = panel
        let previous = previousExternalApplication
        previousExternalApplication = nil
        player?.pause()
        player = nil
        old?.close()
        panel = nil
        if let old {
            PluginAuxiliaryWindowFocus.endPresentation(window: old, restoreFocus: restoreFocus, previous: previous)
            PluginAuxiliaryWindowFocus.unregisterWindow(old)
        }
    }
}

struct RecordingPreviewPopupView: View {
    let player: AVPlayer
    let record: ScreenshotHistoryRecord
    let videoURL: URL
    let onClose: () -> Void
    @State var savedToDesktop = false
    @State var copiedFile = false
    @State var videoDuration: Double = 1.0
    @State var trimStart: Double = 0.0
    @State var trimEnd: Double = 1.0
    @State var isExportingTrim = false
    @State var showGIFBar = false
    @State var gifFPS: Int = 15
    @State var gifMaxWidth: Int = 960
    @State var wasPlayingBeforeScrub = false
    @StateObject var playback = TrimPlaybackController()
    @State var isExportingGIF = false
    @State var gifProgress: Double = 0
    @State var gifTask: Task<Void, Never>?
    @State var statusMessage: String?
    @State var statusIsError = false

    var desktopDirectory: URL {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    private var hasCustomTrim: Bool {
        videoDuration > 0.25 && (trimStart > 0.05 || (videoDuration - trimEnd) > 0.05)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(Color.red).frame(width: 7, height: 7)
                    Text("\(L10n.tr("录屏预览")) · \(record.formattedDuration)")
                        .font(.system(size: 13, weight: .semibold))
                }
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { showGIFBar.toggle() }
                } label: {
                    Label(L10n.tr("导出 GIF"), systemImage: "sparkles.rectangle.stack")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(showGIFBar ? FeaturePalette.accent : nil)

                if hasCustomTrim {
                    Button(L10n.tr("重置选区")) {
                        trimStart = 0
                        trimEnd = videoDuration
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if isExportingTrim { ProgressView().controlSize(.small) }
                Button(hasCustomTrim
                       ? L10n.tr("保存裁剪片段")
                       : (savedToDesktop ? L10n.tr("已保存到桌面") : L10n.tr("保存到桌面"))) {
                    if hasCustomTrim {
                        runLosslessTrim()
                    } else if let exported = ScreenshotHistoryStore.shared.exportRecordingToDesktop(for: record) {
                        savedToDesktop = true
                        NSWorkspace.shared.activateFileViewerSelecting([exported])
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isExportingTrim)

                Button(copiedFile ? L10n.tr("已复制") : L10n.tr("复制")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([videoURL as NSURL])
                    copiedFile = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copiedFile = false }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(role: .destructive) {
                    ScreenshotHistoryStore.shared.delete(id: record.id)
                    onClose()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(L10n.tr("删除"))

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }

            AVPlayerRepresentable(player: player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.92))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                )

            trimSection
            if showGIFBar {
                gifControlBar
            }
            if let statusMessage {
                HStack(spacing: 6) {
                    Image(systemName: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(statusIsError ? Color.orange : Color.green)
                    Text(statusMessage)
                        .font(.system(size: 11.5))
                        .foregroundStyle(statusIsError ? Color.orange : .secondary)
                        .lineLimit(1)
                    Spacer()
                }
            }
        }
        .padding(14)
        .frame(width: 720, height: 596)
        .background(
            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(Color(nsColor: .windowBackgroundColor).opacity(0.45))
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.30), lineWidth: 0.9)
        )
        .task {
            let asset = AVURLAsset(url: videoURL)
            if let dur = try? await asset.load(.duration).seconds, dur.isFinite, dur > 0.2 {
                videoDuration = dur
                trimStart = 0
                trimEnd = dur
            }
        }
        .onDisappear {
            playback.detach()
            gifTask?.cancel()
            gifTask = nil
        }
        .onAppear {
            playback.attach(player)
            playback.rangeStart = trimStart
            playback.rangeEnd = trimEnd
        }
        .onChange(of: trimStart) { _, value in playback.rangeStart = value }
        .onChange(of: trimEnd) { _, value in playback.rangeEnd = value }
    }

    var trimSection: some View {
        VStack(spacing: 8) {
            VideoTrimTrackView(
                url: videoURL,
                duration: videoDuration,
                start: $trimStart,
                end: $trimEnd,
                playhead: playback.currentTime,
                onPreview: previewFrame,
                onCommit: {
                    if wasPlayingBeforeScrub {
                        wasPlayingBeforeScrub = false
                        playback.playSelection()
                    }
                }
            )

            HStack(spacing: 8) {
                Button {
                    playback.togglePlay()
                } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help(playback.isPlaying ? L10n.tr("暂停") : L10n.tr("从起点播放选区"))

                Text("\(formatClock(playback.currentTime)) / \(formatClock(videoDuration))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                Text(String(format: "%.1fs", max(0, trimEnd - trimStart)))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(hasCustomTrim ? FeaturePalette.accent : .secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background((hasCustomTrim ? FeaturePalette.accent : Color.secondary).opacity(0.12), in: Capsule())

                Spacer(minLength: 6)

                Toggle(L10n.tr("循环选区"), isOn: $playback.loopSelection)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// 拖动手柄时把播放头移到对应画面，停手前一直暂停，避免边播边裁看不清边界。
    func previewFrame(_ seconds: Double) {
        if player.timeControlStatus == .playing {
            wasPlayingBeforeScrub = true
            player.pause()
        }
        playback.notePreview(seconds: seconds)
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: CMTime(value: 1, timescale: 30), toleranceAfter: CMTime(value: 1, timescale: 30))
    }

    func formatClock(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = clamped - Double(mins * 60)
        return String(format: "%d:%04.1f", mins, secs)
    }

    var gifControlBar: some View {
        HStack(spacing: 10) {
            Picker(L10n.tr("帧率"), selection: $gifFPS) {
                Text("10 fps").tag(10)
                Text("15 fps").tag(15)
                Text("24 fps").tag(24)
            }
            .pickerStyle(.segmented)
            .frame(width: 195)

            Picker(L10n.tr("宽度"), selection: $gifMaxWidth) {
                Text("720p").tag(720)
                Text("960p").tag(960)
                Text("1280p").tag(1280)
            }
            .pickerStyle(.segmented)
            .frame(width: 185)

            Text(L10n.tr("按上方区间导出"))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)

            Spacer()

            if isExportingGIF {
                ProgressView(value: gifProgress)
                    .frame(width: 80)
                Button(L10n.tr("取消")) {
                    gifTask?.cancel()
                    gifTask = nil
                    isExportingGIF = false
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button(L10n.tr("开始导出")) {
                    runGIFExport()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    func runLosslessTrim() {
        isExportingTrim = true
        statusMessage = nil
        statusIsError = false
        let range = RecordingTrimRange(startSeconds: trimStart, endSeconds: trimEnd)
        let baseName = videoURL.deletingPathExtension().lastPathComponent
        let stamp = Int(Date().timeIntervalSince1970) % 100_000
        let destURL = desktopDirectory.appendingPathComponent("\(baseName)_trimmed_\(stamp).mp4")

        Task {
            do {
                let output = try await RecordingTrimService.trimVideo(
                    sourceURL: videoURL,
                    range: range,
                    outputURL: destURL
                )
                isExportingTrim = false
                statusIsError = false
                statusMessage = L10n.format("已保存无损裁剪视频到桌面：%@", output.lastPathComponent)
                NSWorkspace.shared.activateFileViewerSelecting([output])
            } catch {
                isExportingTrim = false
                statusIsError = true
                statusMessage = error.localizedDescription
            }
        }
    }

    func runGIFExport() {
        gifTask?.cancel()
        isExportingGIF = true
        gifProgress = 0
        statusMessage = nil
        statusIsError = false

        let trimRange: RecordingTrimRange? = (trimStart > 0.05 || trimEnd < videoDuration - 0.05)
            ? RecordingTrimRange(startSeconds: trimStart, endSeconds: trimEnd)
            : nil
        let options = RecordingGIFExportOptions(
            fps: gifFPS,
            maxWidth: gifMaxWidth,
            loopCount: 0,
            trimRange: trimRange
        )
        let baseName = videoURL.deletingPathExtension().lastPathComponent
        let stamp = Int(Date().timeIntervalSince1970) % 100_000
        let destURL = desktopDirectory.appendingPathComponent("\(baseName)_\(stamp).gif")

        gifTask = Task {
            do {
                let output = try await RecordingGIFExporter.exportGIF(
                    from: videoURL,
                    options: options,
                    outputURL: destURL
                ) { progress in
                    Task { @MainActor in
                        gifProgress = progress
                    }
                }
                isExportingGIF = false
                statusIsError = false
                statusMessage = L10n.format("已导出 GIF 到桌面：%@", output.lastPathComponent)
                NSWorkspace.shared.activateFileViewerSelecting([output])
            } catch {
                isExportingGIF = false
                if (error as? RecordingGIFExportError) != .cancelled {
                    statusIsError = true
                    statusMessage = error.localizedDescription
                }
            }
        }
    }
}

/// 录屏预览的区间播放控制器：播放头、播放/暂停、循环都限定在裁剪区间内。
/// 之前直接 `player.play()`，裁剪后仍从头播、过了终点也不停。
final class TrimPlaybackController: ObservableObject {    @Published private(set) var currentTime: Double = 0
    @Published private(set) var isPlaying = false
    @Published var loopSelection = false

    var rangeStart: Double = 0
    var rangeEnd: Double = 1

    private weak var player: AVPlayer?
    var observer: Any?

    func attach(_ player: AVPlayer) {
        guard observer == nil else { return }
        self.player = player
        observer = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 30),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                self?.handleTick(time.seconds)
            }
        }
    }

    func detach() {
        if let observer, let player {
            player.removeTimeObserver(observer)
        }
        observer = nil
        player = nil
    }

    func notePreview(seconds: Double) {
        currentTime = max(0, seconds)
        isPlaying = false
    }

    func togglePlay() {
        guard let player else { return }
        if player.timeControlStatus == .playing {
            player.pause()
            isPlaying = false
            return
        }
        let now = player.currentTime().seconds
        if !now.isFinite || now < rangeStart - 0.02 || now >= rangeEnd - 0.02 {
            playSelection()
        } else {
            player.play()
            isPlaying = true
        }
    }

    func playSelection() {
        guard let player, rangeEnd - rangeStart > 0.02 else { return }
        player.seek(
            to: CMTime(seconds: rangeStart, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
        player.play()
        isPlaying = true
        currentTime = rangeStart
    }

    func handleTick(_ seconds: Double) {
        guard seconds.isFinite else { return }
        currentTime = seconds
        guard let player else { return }
        let playing = player.timeControlStatus == .playing
        if isPlaying != playing { isPlaying = playing }
        guard playing, rangeEnd - rangeStart > 0.05, seconds >= rangeEnd - 0.02 else { return }

        if loopSelection {
            player.seek(
                to: CMTime(seconds: rangeStart, preferredTimescale: 600),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            )
        } else {
            player.pause()
            isPlaying = false
            player.seek(
                to: CMTime(seconds: rangeEnd, preferredTimescale: 600),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            )
        }
    }
}

struct AVPlayerRepresentable: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .inline
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        nsView.player = player
    }
}

import SwiftUI

struct NotchShelfView: View {
    @ObservedObject var viewModel: FileStagingViewModel
    @ObservedObject private var island = DynamicIslandStateStore.shared
    var animatesPresentation = false
    @AppStorage("lanDrop.enabled") private var lanEnabled = true
    @State private var sharingTarget = false
    @State private var stagingTarget = false

    var body: some View {
        GeometryReader { geometry in
            shelfContent
                .scaleEffect(x: geometry.size.width / NotchShelfAnimationLayout.expandedSize.width,
                             y: geometry.size.height / NotchShelfAnimationLayout.expandedSize.height,
                             anchor: .topLeading)
        }
        .scaleEffect(
            x: animatesPresentation && !viewModel.isShelfExpanded ? NotchShelfAnimationLayout.collapsedScale.width : 1,
            y: animatesPresentation && !viewModel.isShelfExpanded ? NotchShelfAnimationLayout.collapsedScale.height : 1,
            anchor: .top)
    }

    private var shelfContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Color.clear.frame(height: viewModel.notchTopInset)

            HStack(alignment: .top, spacing: 14) {
                contextAdaptiveLeftColumn
                    .frame(width: 280, height: 158)

                fileStagingRightColumn
                    .frame(maxWidth: .infinity, maxHeight: 158)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
        .frame(width: NotchShelfAnimationLayout.expandedSize.width, height: NotchShelfAnimationLayout.expandedSize.height)
        .foregroundStyle(.white)
        .background(Color(white: 0.045))
        .environment(\.colorScheme, .dark)
        .clipShape(NotchShelfShape())
        .ignoresSafeArea()
        .alert(L10n.tr("文件暂存"), isPresented: Binding(
            get: { viewModel.stagingError != nil },
            set: { if !$0 { viewModel.stagingError = nil } }
        )) {
            Button(L10n.tr("好")) { viewModel.stagingError = nil }
        } message: { Text(viewModel.stagingError ?? "") }
        .alert(L10n.tr("隔空投送"), isPresented: Binding(get: { viewModel.sharingError != nil }, set: { if !$0 { viewModel.sharingError = nil } })) {
            Button(L10n.tr("好")) { viewModel.sharingError = nil }
        } message: { Text(viewModel.sharingError ?? "") }
    }

    // MARK: - 左半区：上下文自适应（操作指南 > 录屏 > 媒体播放器 > 极简时钟 + 番茄专注钟）

    @ViewBuilder
    private var contextAdaptiveLeftColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch island.contextMode {
            case .stepGuide(let count):
                guideCard(count)
            case .recording:
                recordingCard
            case .media:
                mediaPlayerCard
            case .idle:
                idleClockPomodoroCard
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.8)
        )
    }

    private func guideCard(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text(L10n.tr("正在录制操作指南")).font(.system(size: 12.5, weight: .semibold))
            }
            Spacer(minLength: 0)
            Text(L10n.format("%@ 步", String(count)))
                .font(.system(size: 28, weight: .semibold)).monospacedDigit()
            Spacer(minLength: 0)
            HStack {
                Text(L10n.tr("点击时自动截图")).font(.system(size: 11)).foregroundStyle(.white.opacity(0.72))
                Spacer()
                Button(action: island.stopGuide) {
                    HStack(spacing: 5) {
                        Image(systemName: "stop.fill").font(.system(size: 10)).foregroundStyle(.red)
                        Text(L10n.tr("停止并编辑")).font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(.white.opacity(0.12), in: Capsule())
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var recordingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle().fill(Color.red).frame(width: 8, height: 8)
                Text(L10n.tr("正在录屏"))
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Text(L10n.tr("实时活动"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.55))
            }

            Text(island.recordingElapsed)
                .font(.system(size: 32, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)

            Spacer(minLength: 0)

            HStack {
                Text(L10n.tr("保存至桌面与时间线"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                Button(action: island.stopRecording) {
                    Label(L10n.tr("停止录屏"), systemImage: "stop.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.red, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var mediaPlayerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                if let artwork = island.media.artworkImage {
                    Image(nsImage: artwork)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [FeaturePalette.accent, Color.purple.opacity(0.85)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 48, height: 48)
                        .overlay(
                            Image(systemName: "music.note")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.white)
                        )
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(island.media.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    Text(island.media.artist.isEmpty ? island.media.appName : island.media.artist)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14))
                    Capsule()
                        .fill(FeaturePalette.accent)
                        .frame(width: max(6, geo.size.width * island.media.progress))
                }
            }
            .frame(height: 4)

            Spacer(minLength: 0)

            HStack(spacing: 18) {
                Spacer()
                mediaButton(systemName: "backward.fill", action: island.previousTrack)
                mediaButton(systemName: island.media.isPlaying ? "pause.fill" : "play.fill", isPrimary: true, action: island.togglePlayPause)
                mediaButton(systemName: "forward.fill", action: island.nextTrack)
                Spacer()
            }
        }
    }

    private func mediaButton(systemName: String, isPrimary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: isPrimary ? 15 : 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: isPrimary ? 36 : 30, height: isPrimary ? 36 : 30)
                .background(isPrimary ? FeaturePalette.accent : .white.opacity(0.10), in: Circle())
        }
        .buttonStyle(.plain)
    }

    private var idleClockPomodoroCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(island.currentTimeText)
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Spacer()
                Text("🍅 \(island.formattedPomodoro)")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(island.isPomodoroRunning ? FeaturePalette.accent : .white.opacity(0.85))
            }

            HStack(spacing: 6) {
                ForEach([5, 15, 25], id: \.self) { mins in
                    let selected = island.presetMinutes == mins
                    Button {
                        island.selectPreset(mins)
                    } label: {
                        Text("\(mins)m")
                            .font(.system(size: 11, weight: selected ? .semibold : .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(selected ? FeaturePalette.accent : .white.opacity(0.09), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 0)

            HStack {
                Button(action: island.resetPomodoro) {
                    Text(L10n.tr("重置"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)

                Spacer()

                Button(action: island.togglePomodoro) {
                    Text(island.isPomodoroRunning ? L10n.tr("暂停专注") : L10n.tr("开始专注"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(FeaturePalette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 右半区：文件暂存 + 隔空投送 + 横向暂存文件

    private var fileStagingRightColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                zone(L10n.tr("拖入暂存"), subtitle: L10n.tr("随时拖走"), icon: "tray.and.arrow.down", targeted: stagingTarget, accent: true)
                    .overlay(FileDropTarget(targeted: $stagingTarget) { urls in urls.forEach { viewModel.addFile(url: $0) } })
                zone(L10n.tr("隔空投送"), subtitle: "AirDrop", icon: "airplayaudio", targeted: sharingTarget, accent: false)
                    .overlay(FileDropTarget(targeted: $sharingTarget) { viewModel.airDrop($0) })
            }

            if viewModel.stagedFiles.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.on.doc").font(.system(size: 16)).foregroundStyle(.white.opacity(0.32))
                    Button {
                        LanDropWindowManager.shared.show()
                    } label: {
                        Label(L10n.tr("扫码互传"), systemImage: "iphone.and.arrow.forward")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(.white.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!lanEnabled).opacity(lanEnabled ? 1 : 0.4)
                    .help(L10n.tr("开启局域网扫码互传，从手机传文件或文本到 Mac"))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(viewModel.stagedFiles) { file in
                                HStack(spacing: 6) {
                                    let dragURL: URL = file.fileURL.hasPrefix("file://")
                                        ? (URL(string: file.fileURL) ?? URL(fileURLWithPath: file.fileURL))
                                        : URL(fileURLWithPath: file.fileURL)
                                    HStack(spacing: 6) {
                                        FileStagingImage(file: file, usesThumbnail: false).frame(width: 24, height: 24)
                                        Text(file.fileName).font(.system(size: 11, weight: .medium)).lineLimit(1)
                                            .frame(maxWidth: 88, alignment: .leading)
                                    }.padding(.vertical, 6).overlay(
                                        FileDragSource(
                                            url: dragURL,
                                            onDragStateChange: { dragging in
                                                viewModel.isDraggingOut = dragging
                                            },
                                            onMissingFile: {
                                                Task { await viewModel.removeFile(file) }
                                            }
                                        )
                                    )
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.white.opacity(0.65))
                                        .frame(width: 18, height: 24)
                                        .contentShape(Rectangle())
                                        .overlay(
                                            FirstMouseClickTarget {
                                                Task { await viewModel.removeFile(file) }
                                            }
                                        )
                                        .help(L10n.tr("移出暂存，不删除原文件"))
                                }
                                .padding(.leading, 8).padding(.trailing, 4)
                                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                        .background(Color.black.opacity(0.001))
                        .contentShape(Rectangle())
                    }
                    .scrollIndicators(.hidden)
                    .hideAppKitScrollIndicators()

                    HStack(spacing: 6) {
                        if PluginHostBridge.isPluginEnabled("com.oneboard.plugin.file-processing") {
                            Button {
                                viewModel.openProcessing()
                            } label: {
                                Label(L10n.tr("文件处理"), systemImage: "wand.and.stars")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(FeaturePalette.accent.opacity(0.9), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(L10n.tr("压缩、抽音频、打包与清除 EXIF"))
                        }

                        Button {
                            let urls: [URL] = viewModel.stagedFiles.map { item in
                                item.fileURL.hasPrefix("file://")
                                    ? (URL(string: item.fileURL) ?? URL(fileURLWithPath: item.fileURL))
                                    : URL(fileURLWithPath: item.fileURL)
                            }
                            LanDropWindowManager.shared.show(files: urls)
                        } label: {
                            Label(L10n.tr("传给手机"), systemImage: "iphone.and.arrow.forward")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.teal.opacity(0.85), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(!lanEnabled).opacity(lanEnabled ? 1 : 0.4)
                        .help(L10n.tr("生成局域网二维码传给手机或接收手机文件"))

                        Spacer(minLength: 4)

                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    private func zone(_ title: String, subtitle: String, icon: String, targeted: Bool, accent: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 17, weight: .regular))
                .foregroundStyle(accent ? FeaturePalette.accent : .white.opacity(0.7))
            VStack(spacing: 2) {
                Text(title).font(.system(size: 11.5, weight: .semibold))
                Text(subtitle).font(.system(size: 10)).foregroundStyle(.white.opacity(0.62))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 76)
        .background(targeted ? FeaturePalette.accent.opacity(0.24) : .white.opacity(accent ? 0.08 : 0.045), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(targeted ? FeaturePalette.accent.opacity(0.85) : .white.opacity(0.10)))
    }
}

/// 刘海顶部内凹肩线与屏幕边缘相切，避免面板像直角矩形贴在刘海下方。
private struct NotchShelfShape: Shape {
    func path(in rect: CGRect) -> Path {
        let shoulder: CGFloat = 12
        let corner: CGFloat = 24
        let left = rect.minX + shoulder
        let right = rect.maxX - shoulder
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addCurve(to: CGPoint(x: right, y: rect.minY + shoulder),
            control1: CGPoint(x: right, y: rect.minY), control2: CGPoint(x: right, y: rect.minY + 4))
        path.addLine(to: CGPoint(x: right, y: rect.maxY - corner))
        path.addQuadCurve(to: CGPoint(x: right - corner, y: rect.maxY), control: CGPoint(x: right, y: rect.maxY))
        path.addLine(to: CGPoint(x: left + corner, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: left, y: rect.maxY - corner), control: CGPoint(x: left, y: rect.maxY))
        path.addLine(to: CGPoint(x: left, y: rect.minY + shoulder))
        path.addCurve(to: CGPoint(x: rect.minX, y: rect.minY),
            control1: CGPoint(x: left, y: rect.minY + 4), control2: CGPoint(x: left, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

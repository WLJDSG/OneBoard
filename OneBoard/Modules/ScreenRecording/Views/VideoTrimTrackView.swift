import AVFoundation
import AppKit
import SwiftUI

/// 录屏裁剪时间轴的纯几何计算，便于单测验证句柄命中与坐标边界。
enum VideoTrimTrackGeometry {
    enum DragMode: Equatable {
        case start
        case end
        case scrub
    }

    static func x(forSeconds seconds: Double, duration: Double, width: CGFloat) -> CGFloat {
        let safeDuration = max(0.1, duration)
        let ratio = min(1, max(0, seconds / safeDuration))
        return CGFloat(ratio) * max(1, width)
    }

    static func seconds(atX x: CGFloat, duration: Double, width: CGFloat) -> Double {
        let safeDuration = max(0.1, duration)
        let safeWidth = max(1, width)
        let clamped = min(safeWidth, max(0, x))
        return Double(clamped / safeWidth) * safeDuration
    }

    static func hitTest(
        x: CGFloat,
        start: Double,
        end: Double,
        duration: Double,
        width: CGFloat,
        handleWidth: CGFloat = 14,
        hitSlop: CGFloat = 22
    ) -> DragMode {
        let startX = Self.x(forSeconds: start, duration: duration, width: width)
        let endX = Self.x(forSeconds: end, duration: duration, width: width)
        let leftCenter = startX + handleWidth / 2
        let rightCenter = max(leftCenter + handleWidth, endX) - handleWidth / 2

        let distLeft = abs(x - leftCenter)
        let distRight = abs(x - rightCenter)
        let hitLeft = distLeft <= hitSlop
        let hitRight = distRight <= hitSlop

        if hitLeft && hitRight {
            return distLeft <= distRight ? .start : .end
        }
        if hitLeft { return .start }
        if hitRight { return .end }
        return .scrub
    }

    static func updatedRange(
        mode: DragMode,
        x: CGFloat,
        start: Double,
        end: Double,
        duration: Double,
        width: CGFloat
    ) -> (start: Double, end: Double, preview: Double) {
        let safeDuration = max(0.1, duration)
        let minGap = min(0.2, safeDuration / 2)
        let target = seconds(atX: x, duration: safeDuration, width: width)

        switch mode {
        case .start:
            let nextStart = min(max(0, target), end - minGap)
            return (nextStart, end, nextStart)
        case .end:
            let nextEnd = max(min(safeDuration, target), start + minGap)
            return (start, nextEnd, nextEnd)
        case .scrub:
            return (start, end, target)
        }
    }

    /// 刻度间隔：保证任意时长下刻度标签都不至于挤在一起。
    static func tickStep(duration: Double) -> Double {
        switch duration {
        case ..<12: return 1
        case ..<32: return 2
        case ..<75: return 5
        case ..<180: return 10
        case ..<600: return 30
        default: return 60
        }
    }
}

/// 视频裁剪时间轴：一条连续胶片带 + 两端细手柄 + 时间刻度，播放头跟随播放位置。
/// 视觉对齐 QuickTime 的裁剪条，交互上保留整条轨道单一手势，避免手柄与空白处争抢事件。
struct VideoTrimTrackView: View {
    let url: URL
    let duration: Double
    @Binding var start: Double
    @Binding var end: Double
    /// 播放器当前时间，用于绘制播放头。
    var playhead: Double = 0
    /// 拖动或点按时间轴时回调目标秒数，宿主负责 seek 播放器。
    let onPreview: (Double) -> Void
    /// 拖拽结束后回调，宿主可恢复播放状态。
    var onCommit: (() -> Void)? = nil

    @State private var frames: [NSImage] = []
    @State private var strip: NSImage?
    @State private var trackWidth: CGFloat = 0
    @State private var dragMode: VideoTrimTrackGeometry.DragMode?
    @State private var hovering: VideoTrimTrackGeometry.DragMode?

    private let handleWidth: CGFloat = 11
    private let trackHeight: CGFloat = 54
    private let rulerHeight: CGFloat = 17

    private var safeDuration: Double { max(0.1, duration) }

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                VStack(spacing: 3) {
                    ruler(width: width)
                        .frame(height: rulerHeight)
                    track(width: width)
                        .frame(height: trackHeight)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in
                            let mode: VideoTrimTrackGeometry.DragMode
                            if let active = dragMode {
                                mode = active
                            } else {
                                mode = VideoTrimTrackGeometry.hitTest(
                                    x: value.startLocation.x,
                                    start: start,
                                    end: end,
                                    duration: safeDuration,
                                    width: width,
                                    handleWidth: handleWidth
                                )
                                dragMode = mode
                            }
                            let result = VideoTrimTrackGeometry.updatedRange(
                                mode: mode,
                                x: value.location.x,
                                start: start,
                                end: end,
                                duration: safeDuration,
                                width: width
                            )
                            start = result.start
                            end = result.end
                            onPreview(result.preview)
                        }
                        .onEnded { _ in
                            dragMode = nil
                            onCommit?()
                        }
                )
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        let hit = VideoTrimTrackGeometry.hitTest(
                            x: location.x,
                            start: start,
                            end: end,
                            duration: safeDuration,
                            width: width,
                            handleWidth: handleWidth
                        )
                        let next: VideoTrimTrackGeometry.DragMode? = (hit == .start || hit == .end) ? hit : nil
                        if next != hovering {
                            hovering = next
                            if next != nil {
                                NSCursor.resizeLeftRight.set()
                            } else {
                                NSCursor.arrow.set()
                            }
                        }
                    case .ended:
                        if hovering != nil {
                            hovering = nil
                            NSCursor.arrow.set()
                        }
                    }
                }
            }
            .frame(height: rulerHeight + trackHeight + 3)
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { updateTrackWidth(proxy.size.width) }
                        .onChange(of: proxy.size.width) { _, width in updateTrackWidth(width) }
                }
            )

            HStack(spacing: 0) {
                timeLabel(L10n.tr("起点"), value: start, alignment: .leading)
                Spacer(minLength: 8)
                Text(L10n.format("选中 %@", formatTime(end - start)))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer(minLength: 8)
                timeLabel(L10n.tr("终点"), value: end, alignment: .trailing)
            }
        }
        .task(id: url) { await loadFrames() }
        .onDisappear {
            if hovering != nil {
                hovering = nil
                NSCursor.arrow.set()
            }
        }
    }

    // MARK: - 刻度

    private func ruler(width: CGFloat) -> some View {
        let step = VideoTrimTrackGeometry.tickStep(duration: safeDuration)
        let ticks = Array(stride(from: 0.0, through: safeDuration, by: step))
        let density = ticks.count > 1 ? width / CGFloat(ticks.count - 1) : width
        let labelEvery = density < 46 ? 2 : 1

        return ZStack(alignment: .topLeading) {
            ForEach(Array(ticks.enumerated()), id: \.offset) { index, seconds in
                let x = min(width, VideoTrimTrackGeometry.x(forSeconds: seconds, duration: safeDuration, width: width))
                Rectangle()
                    .fill(Color.primary.opacity(index % labelEvery == 0 ? 0.22 : 0.12))
                    .frame(width: 0.5, height: index % labelEvery == 0 ? 5 : 3)
                    .offset(x: x, y: 0)
                if index % labelEvery == 0 {
                    Text(formatRuler(seconds))
                        .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .offset(x: min(max(0, x - 12), max(0, width - 26)), y: 4)
                }
            }
        }
        .frame(width: width, height: rulerHeight, alignment: .topLeading)
        .clipped()
    }

    // MARK: - 轨道

    private func track(width: CGFloat) -> some View {
        let startX = VideoTrimTrackGeometry.x(forSeconds: start, duration: safeDuration, width: width)
        let endX = VideoTrimTrackGeometry.x(forSeconds: end, duration: safeDuration, width: width)
        let selectionWidth = max(0, endX - startX)

        return ZStack(alignment: .topLeading) {
            filmstrip(width: width)

            Rectangle()
                .fill(Color.black.opacity(0.52))
                .frame(width: max(0, startX), height: trackHeight)
                .allowsHitTesting(false)
            Rectangle()
                .fill(Color.black.opacity(0.52))
                .frame(width: max(0, width - endX), height: trackHeight)
                .offset(x: endX)
                .allowsHitTesting(false)

            Rectangle()
                .fill(FeaturePalette.accent.opacity(0.9))
                .frame(width: selectionWidth, height: 1.5)
                .offset(x: startX)
                .allowsHitTesting(false)
            Rectangle()
                .fill(FeaturePalette.accent.opacity(0.9))
                .frame(width: selectionWidth, height: 1.5)
                .offset(x: startX, y: trackHeight - 1.5)
                .allowsHitTesting(false)

            playheadLine(seconds: playhead, width: width)

            handleView(isStart: true, isActive: dragMode == .start, isHovered: hovering == .start)
                .offset(x: startX - handleWidth / 2)
                .allowsHitTesting(false)
            handleView(isStart: false, isActive: dragMode == .end, isHovered: hovering == .end)
                .offset(x: endX - handleWidth / 2)
                .allowsHitTesting(false)
        }
        .frame(width: width, height: trackHeight)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func filmstrip(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(Color.black.opacity(0.55))
            if let strip {
                Image(nsImage: strip)
                    .resizable()
                    .interpolation(.medium)
                    .frame(width: width, height: trackHeight)
                    .clipped()
            } else {
                HStack(spacing: 0) {
                    ForEach(0..<24, id: \.self) { index in
                        Rectangle()
                            .fill(Color.white.opacity(index.isMultiple(of: 2) ? 0.07 : 0.04))
                    }
                }
            }
        }
        .frame(width: width, height: trackHeight)
        .allowsHitTesting(false)
    }

    private func playheadLine(seconds: Double, width: CGFloat) -> some View {
        let posX = min(max(1, VideoTrimTrackGeometry.x(forSeconds: seconds, duration: safeDuration, width: width)), width - 1)
        return ZStack(alignment: .top) {
            Rectangle()
                .fill(Color.white)
                .frame(width: 3.5, height: trackHeight)
                .shadow(color: .black.opacity(0.45), radius: 1.5)
            Rectangle()
                .fill(FeaturePalette.accent)
                .frame(width: 1.5, height: trackHeight)
            Circle()
                .fill(FeaturePalette.accent)
                .overlay(Circle().strokeBorder(Color.white, lineWidth: 1))
                .frame(width: 7, height: 7)
                .offset(y: 1)
        }
        .offset(x: posX - 1.75)
        .allowsHitTesting(false)
    }

    private func handleView(isStart: Bool, isActive: Bool, isHovered: Bool) -> some View {
        let expanded = isActive || isHovered
        let width = expanded ? handleWidth + 2 : handleWidth
        return ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.white)
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(FeaturePalette.accent.opacity(isActive ? 1 : 0.75), lineWidth: 1)
                )
                .frame(width: width, height: trackHeight)
            Capsule()
                .fill(FeaturePalette.accent.opacity(isActive ? 1 : 0.85))
                .frame(width: 1.5, height: 14)
        }
        .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
        .offset(x: isStart ? -1 : 1)
    }

    private func timeLabel(_ title: String, value: Double, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
            Text(formatTime(value))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = clamped - Double(mins * 60)
        return String(format: "%d:%04.1f", mins, secs)
    }

    private func formatRuler(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = Int(clamped.rounded()) % 60
        return String(format: "%d:%02d", mins, secs)
    }

    // MARK: - 缩略图

    /// 轨道宽度变化时重建胶片带，避免每帧独立裁切留下竖向接缝。
    private func updateTrackWidth(_ width: CGFloat) {
        guard width > 1, abs(width - trackWidth) > 0.5 else { return }
        trackWidth = width
        rebuildStrip()
    }

    private func rebuildStrip() {
        guard trackWidth > 1, !frames.isEmpty else {
            strip = nil
            return
        }
        let scale: CGFloat = 2
        let pixelWidth = Int(trackWidth * scale)
        let pixelHeight = Int(trackHeight * scale)
        guard pixelWidth > 0, pixelHeight > 0,
              let context = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            strip = nil
            return
        }
        context.interpolationQuality = .medium
        let cellWidth = CGFloat(pixelWidth) / CGFloat(frames.count)
        for (index, image) in frames.enumerated() {
            guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let target = CGRect(x: CGFloat(index) * cellWidth, y: 0, width: cellWidth + 1, height: CGFloat(pixelHeight))
            let ratio = max(target.width / CGFloat(cgImage.width), target.height / CGFloat(cgImage.height))
            let drawSize = CGSize(width: CGFloat(cgImage.width) * ratio, height: CGFloat(cgImage.height) * ratio)
            context.saveGState()
            context.clip(to: target)
            context.draw(
                cgImage,
                in: CGRect(
                    x: target.midX - drawSize.width / 2,
                    y: target.midY - drawSize.height / 2,
                    width: drawSize.width,
                    height: drawSize.height
                )
            )
            context.restoreGState()
        }
        guard let composed = context.makeImage() else {
            strip = nil
            return
        }
        strip = NSImage(cgImage: composed, size: NSSize(width: trackWidth, height: trackHeight))
    }

    private func loadFrames() async {
        frames = []
        strip = nil
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 260, height: 160)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.25, preferredTimescale: 600)

        let count = 16
        var loaded: [NSImage] = []
        for index in 0..<count {
            if Task.isCancelled { return }
            let seconds = safeDuration * (Double(index) + 0.5) / Double(count)
            guard let (cgImage, _) = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)) else { continue }
            loaded.append(NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)))
        }
        frames = loaded
        rebuildStrip()
    }
}

import AVFoundation
import AppKit
import SwiftUI

/// 视频裁剪时间轴：胶片缩略图 + 可拖拽的起止手柄，拖动时把播放头挪到对应画面做实时预览。
struct VideoTrimTrackView: View {
    let url: URL
    let duration: Double
    @Binding var start: Double
    @Binding var end: Double
    /// 拖动或点按时间轴时回调目标秒数，宿主负责 seek 播放器。
    let onPreview: (Double) -> Void
    /// 拖拽结束后回调，宿主可恢复播放状态。
    var onCommit: (() -> Void)? = nil

    @State private var frames: [NSImage] = []
    @State private var activeHandle: Handle?
    @State private var trackWidth: CGFloat = 0

    private enum Handle { case start, end }

    private let handleWidth: CGFloat = 12
    private let trackHeight: CGFloat = 62

    private var safeDuration: Double { max(0.1, duration) }
    private var minGap: Double { min(0.2, safeDuration / 2) }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                ZStack(alignment: .leading) {
                    filmstrip(width: width)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    dimOverlay(width: width)
                    selectionFrame(width: width)
                }
                .frame(height: trackHeight)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard activeHandle == nil else { return }
                            let seconds = seconds(atX: value.location.x, width: width)
                            onPreview(seconds)
                        }
                )
                .onAppear { trackWidth = width }
                .onChange(of: geo.size.width) { _, newValue in trackWidth = max(1, newValue) }
            }
            .frame(height: trackHeight)

            HStack(spacing: 8) {
                Text(L10n.tr("起点"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text(formatTime(start))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                Spacer()
                Text(L10n.format("选中 %@", formatTime(end - start)))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Text(L10n.tr("终点"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text(formatTime(end))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
            }
            .padding(.horizontal, 2)
        }
        .task(id: url) { await loadFrames() }
    }

    // MARK: - 视觉层

    private func filmstrip(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(Color.black.opacity(0.36))
            if frames.isEmpty {
                HStack(spacing: 3) {
                    ForEach(0..<8, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.white.opacity(0.06))
                    }
                }
                .padding(3)
            } else {
                HStack(spacing: 0) {
                    ForEach(Array(frames.enumerated()), id: \.offset) { _, image in
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: max(1, width / CGFloat(max(1, frames.count))), height: trackHeight)
                            .clipped()
                    }
                }
            }
        }
    }

    private func dimOverlay(width: CGFloat) -> some View {
        let startX = x(forSeconds: start, width: width)
        let endX = x(forSeconds: end, width: width)
        return ZStack(alignment: .leading) {
            Rectangle()
                .fill(Color.black.opacity(0.55))
                .frame(width: startX)
            Rectangle()
                .fill(Color.black.opacity(0.55))
                .frame(width: max(0, width - endX))
                .offset(x: endX)
        }
    }

    private func selectionFrame(width: CGFloat) -> some View {
        let startX = x(forSeconds: start, width: width)
        let endX = x(forSeconds: end, width: width)
        let selectionWidth = max(handleWidth * 2, endX - startX)
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(FeaturePalette.accent, lineWidth: 2)
                .frame(width: selectionWidth, height: trackHeight)
                .offset(x: startX)

            handle(.start, x: startX, width: width)
            handle(.end, x: startX + selectionWidth - handleWidth, width: width)
        }
    }

    private func handle(_ kind: Handle, x position: CGFloat, width: CGFloat) -> some View {
        let isActive = activeHandle == kind
        return VStack(spacing: 1.5) {
            ForEach(0..<3, id: \.self) { _ in
                Capsule()
                    .fill(FeaturePalette.accent.opacity(0.9))
                    .frame(width: 1.5, height: 12)
            }
        }
        .frame(width: handleWidth, height: trackHeight)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.white)
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(isActive ? FeaturePalette.accent : Color.black.opacity(0.12), lineWidth: 1)
        )
        .offset(x: position)
        .contentShape(Rectangle().inset(by: -6))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    activeHandle = kind
                    let seconds = seconds(atX: position + handleWidth / 2 + value.translation.width, width: width)
                    switch kind {
                    case .start:
                        let next = min(max(0, seconds), end - minGap)
                        start = next
                        onPreview(next)
                    case .end:
                        let next = max(min(safeDuration, seconds), start + minGap)
                        end = next
                        onPreview(next)
                    }
                }
                .onEnded { _ in
                    activeHandle = nil
                    onCommit?()
                }
        )
        .help(kind == .start ? L10n.tr("拖动设置起点") : L10n.tr("拖动设置终点"))
    }

    // MARK: - 坐标换算

    private func x(forSeconds seconds: Double, width: CGFloat) -> CGFloat {
        let ratio = min(1, max(0, seconds / safeDuration))
        return ratio * (width - handleWidth)
    }

    private func seconds(atX x: CGFloat, width: CGFloat) -> Double {
        let usable = max(1, width - handleWidth)
        let clamped = min(usable, max(0, x))
        return clamped / usable * safeDuration
    }

    private func formatTime(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = clamped - Double(mins * 60)
        return String(format: "%d:%04.1f", mins, secs)
    }

    // MARK: - 缩略图

    private func loadFrames() async {
        frames = []
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 140)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.3, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.3, preferredTimescale: 600)

        let count = 12
        var loaded: [NSImage] = []
        for index in 0..<count {
            if Task.isCancelled { return }
            let seconds = safeDuration * (Double(index) + 0.5) / Double(count)
            guard let (cgImage, _) = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)) else { continue }
            loaded.append(NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)))
            frames = loaded
        }
    }
}

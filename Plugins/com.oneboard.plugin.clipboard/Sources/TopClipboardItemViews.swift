import AppKit
import ImageIO
import SwiftUI
import VisionKit
import UniformTypeIdentifiers

struct RopeCurveShape: Shape {
    let nodeCount: Int
    let nodeWidth: CGFloat
    let spacing: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let span = nodeWidth + spacing
        let totalWidth = max(rect.width, CGFloat(max(1, nodeCount)) * span + 28)
        path.move(to: CGPoint(x: 0, y: 6))
        var x: CGFloat = 0
        var index = 0
        while x < totalWidth {
            let nextX = min(totalWidth, x + span)
            let midX = (x + nextX) / 2
            let sag: CGFloat = (index % 2 == 0) ? 16 : 11
            path.addQuadCurve(to: CGPoint(x: nextX, y: 6), control: CGPoint(x: midX, y: sag))
            x = nextX
            index += 1
        }
        return path
    }
}

final class TopClipboardImageCache {
    static let shared = TopClipboardImageCache()
    let cache: NSCache<NSNumber, NSImage> = {
        let cache = NSCache<NSNumber, NSImage>()
        cache.countLimit = 80
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()
    init() {}

    func image(for id: Int64?) -> NSImage? {
        guard let id else { return nil }
        return cache.object(forKey: NSNumber(value: id))
    }

    func store(_ image: NSImage, for id: Int64?) {
        guard let id else { return }
        let cost = max(1, Int(image.size.width * image.size.height * 4))
        cache.setObject(image, forKey: NSNumber(value: id), cost: cost)
    }

    nonisolated static func decodeThumbnail(from data: Data, maxPixelSize: Int = 420) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(
            data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ) else {
            return nil
        }
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}

struct RopeClipboardNode: View {
    let item: TopClipboardDisplayItem
    let isSelected: Bool
    let isWheelScrolling: Bool
    let onSelect: () -> Void
    let onSelectAndPaste: () -> Void
    let onTogglePin: () -> Void
    let onQuickLook: () -> Void
    let onDelete: () -> Void

    @State var hovered = false
    @State private var sourceIcon: NSImage?
    @State var decodedThumbnail: NSImage?
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var entry: ClipboardEntry { item.entry }

    var body: some View {
        VStack(spacing: 0) {
            Circle()
                .fill(isSelected || hovered ? FeaturePalette.accent : Color.white.opacity(0.85))
                .frame(width: 9, height: 9)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.25), lineWidth: 1))
                .padding(.top, 12)

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.65), Color.white.opacity(0.25)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 1.5, height: item.metrics.cordLength)

            Text(item.relativeTimeText)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background((isSelected || hovered ? FeaturePalette.accent.opacity(0.88) : Color.black.opacity(0.55)), in: Capsule())
                .padding(.bottom, 4)

            cardView
                .rotationEffect(.degrees((hovered || isSelected) ? 0 : item.metrics.tiltDegrees), anchor: .top)
                .offset(y: hovered ? 2 : 0)
        }
        .frame(width: 216, alignment: .top)
        .contentShape(Rectangle())
        .onHover { hovering in
            if !isWheelScrolling || !hovering {
                hovered = hovering
            }
        }
        .onChange(of: isWheelScrolling) { _, scrolling in
            if scrolling && hovered {
                hovered = false
            }
        }
        .animation(reduceMotion || isWheelScrolling ? nil : .easeOut(duration: 0.16), value: hovered)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isSelected)
        .task(id: entry.sourceAppBundleId) {
            let icon = await TopClipboardMetadataCache.icon(for: entry.sourceAppBundleId)
            if !Task.isCancelled { sourceIcon = icon }
        }
        .task(id: item.stableID) {
            if entry.contentTypeEnum == .fileURL {
                decodedThumbnail = nil
                let thumbnail = await ClipboardThumbnailCache.fileThumbnail(for: entry, size: CGSize(width: 196, height: 140))
                if !Task.isCancelled { decodedThumbnail = thumbnail }
                return
            }
            guard entry.isImage else {
                decodedThumbnail = nil
                return
            }
            if let cached = TopClipboardImageCache.shared.image(for: entry.id) {
                decodedThumbnail = cached
                return
            }
            let rawData = await ClipboardRepository().resolveData(for: entry)
            guard !rawData.isEmpty, !Task.isCancelled else { return }
            let entryID = entry.id
            let img = await Task.detached(priority: .userInitiated) {
                TopClipboardImageCache.decodeThumbnail(from: rawData)
            }.value
            guard !Task.isCancelled else { return }
            if let img {
                TopClipboardImageCache.shared.store(img, for: entryID)
                decodedThumbnail = img
            }
        }
    }

    var cardView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if let sourceIcon {
                    Image(nsImage: sourceIcon)
                        .resizable().scaledToFit()
                        .frame(width: 16, height: 16)
                        .accessibilityHidden(true)
                }
                Text(item.appDisplayName)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if hovered || entry.isPinned {
                    Button(action: onTogglePin) {
                        Image(systemName: entry.isPinned ? "star.fill" : "star")
                            .font(.system(size: 10.5))
                            .foregroundStyle(entry.isPinned ? Color.yellow : .secondary)
                    }
                    .buttonStyle(.plain)
                }
                if hovered {
                    Button(action: onQuickLook) {
                        Image(systemName: "eye")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.tr("速览"))

                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.red.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .help(L10n.tr("删除"))
                }
            }

            Group {
                if let url = entry.copiedFileURL {
                    if let thumbnail = decodedThumbnail {
                        Image(nsImage: thumbnail)
                            .resizable().scaledToFit()
                            .frame(width: 196, height: 70)
                            .background(Color.primary.opacity(0.045))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: entry.fileSymbol).foregroundStyle(.secondary)
                            Text(url.lastPathComponent).font(.system(size: 12)).lineLimit(3).truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    }
                } else if entry.isImage {
                    if let img = decodedThumbnail ?? TopClipboardImageCache.shared.image(for: entry.id) {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 196, height: 70)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                            .frame(width: 196, height: 70)
                    }
                } else {
                    Text(item.cardPreviewText)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.92))
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }

                HStack(spacing: 6) {
                    if let url = entry.copiedFileURL {
                        if decodedThumbnail != nil {
                            Image(systemName: entry.fileSymbol)
                                .font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                        Text(decodedThumbnail == nil ? (url.pathExtension.isEmpty ? L10n.tr("文件") : url.pathExtension.uppercased()) : url.lastPathComponent)
                            .lineLimit(1).truncationMode(.middle)
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    } else {
                        Text(entry.contentTypeEnum?.displayName ?? "文本")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    if entry.isImage, !(entry.ocrText ?? "").isEmpty {
                        Text("OCR")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(FeaturePalette.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(FeaturePalette.accent.opacity(0.14), in: Capsule())
                    }
                    Spacer()
                    if entry.isImage {
                        Button {
                            ClipboardImageQuickActions.copyOCRText(for: entry)
                        } label: {
                            Image(systemName: "text.viewfinder")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(L10n.tr("复制图中文字"))

                        Button {
                            ClipboardImageQuickActions.explainErrorWithAI(for: entry)
                        } label: {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(L10n.tr("AI 解释报错"))
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: onSelectAndPaste)
            .simultaneousGesture(TapGesture(count: 1).onEnded { onSelect() })
        }
        .padding(10)
        .frame(width: 216, height: 142)
        .clipped()
        .background(
            Color(nsColor: .windowBackgroundColor).opacity(0.62)
                .background(.ultraThinMaterial)
        )
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    isSelected ? FeaturePalette.accent : (hovered ? Color.white.opacity(0.5) : Color.white.opacity(0.3)),
                    lineWidth: isSelected ? 1.6 : 0.85
                )
        )
        .compositingGroup()
        .shadow(color: .black.opacity(isSelected || hovered ? 0.20 : 0.12), radius: isSelected || hovered ? 9 : 5, y: 3)
    }
}

private struct LiveTextImageView: NSViewRepresentable {
    let image: NSImage

    final class Coordinator {
        let imageView = NSImageView()
        let overlayView = ImageAnalysisOverlayView()
        private let analyzer = ImageAnalyzer()
        private var analysisTask: Task<Void, Never>?
        private var lastAnalyzedImageID: ObjectIdentifier?

        @MainActor
        func update(image: NSImage) {
            let currentID = ObjectIdentifier(image)
            guard lastAnalyzedImageID != currentID else { return }
            lastAnalyzedImageID = currentID

            imageView.image = image
            overlayView.analysis = nil
            analysisTask?.cancel()
            analysisTask = nil

            guard ImageAnalyzer.isSupported else { return }
            analysisTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let config = ImageAnalyzer.Configuration([.text])
                guard let analysis = try? await self.analyzer.analyze(image, orientation: .up, configuration: config),
                      !Task.isCancelled else {
                    return
                }
                self.overlayView.analysis = analysis
            }
        }

        @MainActor
        func cleanup() {
            analysisTask?.cancel()
            analysisTask = nil
            overlayView.analysis = nil
            lastAnalyzedImageID = nil
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: .zero)
        let imageView = context.coordinator.imageView
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.animates = false
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)

        let overlayView = context.coordinator.overlayView
        overlayView.translatesAutoresizingMaskIntoConstraints = false
        overlayView.trackingImageView = imageView
        overlayView.preferredInteractionTypes = [.textSelection]

        container.addSubview(imageView)
        container.addSubview(overlayView)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: container.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            overlayView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            overlayView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            overlayView.topAnchor.constraint(equalTo: container.topAnchor),
            overlayView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        context.coordinator.update(image: image)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.update(image: image)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.cleanup()
    }
}

struct TopClipboardQuickLookView: View {
    let entry: ClipboardEntry
    let pixelSize: CGSize?
    let onPaste: () -> Void
    let onClose: () -> Void

    @State var decodedImage: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(L10n.tr("剪贴板速览"))
                    .font(.system(size: 14, weight: .semibold))
                if entry.isImage, let pixelSize, pixelSize.width > 0, pixelSize.height > 0 {
                    Text("\(Int(pixelSize.width)) × \(Int(pixelSize.height))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
                Spacer()
                if entry.isImage {
                    Button {
                        ClipboardImageQuickActions.explainErrorWithAI(for: entry)
                        onClose()
                    } label: {
                        Text(L10n.tr("AI 解释报错"))
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    shareClipboardEntryToPhone()
                } label: {
                    Label(L10n.tr("传给手机"), systemImage: "qrcode")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.teal.opacity(0.14), in: Capsule())
                        .foregroundStyle(.teal)
                }
                .buttonStyle(.plain)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }

            if entry.isImage {
                if let img = decodedImage ?? TopClipboardImageCache.shared.image(for: entry.id) {
                    LiveTextImageView(image: img)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if let url = entry.copiedFileURL {
                ClipboardFilePreview(url: url).id(url)
            } else {
                ScrollView {
                    Text(entry.plainText ?? entry.previewText)
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            HStack {
                Spacer()
                Button(L10n.tr("Enter 粘贴到当前应用"), action: onPaste)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(Color(nsColor: .windowBackgroundColor).opacity(0.45))
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.9)
        )
        .task(id: entry.id) {
            guard entry.isImage else {
                decodedImage = nil
                return
            }
            let rawData = await ClipboardRepository().resolveData(for: entry)
            guard !rawData.isEmpty, !Task.isCancelled else { return }
            let img = await Task.detached(priority: .userInitiated) {
                NSImage(data: rawData)
            }.value
            guard !Task.isCancelled else { return }
            decodedImage = img
        }
    }

    private func shareClipboardEntryToPhone() {
        if entry.contentTypeEnum == .fileURL {
            let raw = String(data: entry.data, encoding: .utf8) ?? entry.plainText ?? ""
            let urls: [URL] = raw
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .compactMap { value in
                    value.hasPrefix("file://") ? URL(string: value) : URL(fileURLWithPath: value)
                }
            if !urls.isEmpty {
                onClose()
                LanDropWindowManager.shared.show(files: urls)
                return
            }
        }

        if entry.isImage {
            Task {
                let rawData = await ClipboardRepository().resolveData(for: entry)
                guard !rawData.isEmpty else { return }
                let type = PasteboardTypeMapper.imageType(for: rawData)
                let ext = UTType(type.rawValue)?.preferredFilenameExtension ?? "png"
                let fileName = "clipboard-share-\(entry.id ?? Int64(Date().timeIntervalSince1970)).\(ext)"
                let tempURL = AppStoragePaths.stagedOutputsDir.appendingPathComponent(fileName)
                let written = await Task.detached(priority: .userInitiated) { () -> Bool in
                    do {
                        try FileManager.default.createDirectory(at: AppStoragePaths.stagedOutputsDir, withIntermediateDirectories: true)
                        try rawData.write(to: tempURL, options: .atomic)
                        return true
                    } catch {
                        return false
                    }
                }.value
                guard written else { return }
                onClose()
                LanDropWindowManager.shared.show(files: [tempURL])
            }
        } else {
            let text = entry.plainText ?? entry.previewText
            onClose()
            LanDropWindowManager.shared.show(text: text)
        }
    }
}

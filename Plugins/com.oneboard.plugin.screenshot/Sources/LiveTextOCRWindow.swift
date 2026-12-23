import AppKit
import SwiftUI
import VisionKit

private final class LiveTextPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
private final class LiveTextOCRState: ObservableObject {
    @Published var fallbackText: String

    init(fallbackText: String) {
        self.fallbackText = fallbackText
    }
}

/// 原图实景选字（Live Text）浮窗管理器：直接在截图原图上启用可拖拽选字。
@MainActor
final class LiveTextOCRWindowManager {
    static let shared = LiveTextOCRWindowManager()
    static var supportsLiveText: Bool { ImageAnalyzer.isSupported }

    private var panel: NSPanel?
    private var state: LiveTextOCRState?
    private var sessionID: UUID?
    private weak var overlayView: ImageAnalysisOverlayView?
    private var localKeyMonitor: Any?
    private var globalClickMonitor: Any?
    private var previousExternalApplication: NSRunningApplication?

    private init() {}

    @discardableResult
    func show(image: NSImage, relativeTo sourceFrame: NSRect?, fallbackText: String? = nil) -> UUID? {
        close(restoreFocus: false)

        guard ImageAnalyzer.isSupported else {
            OCRBubbleWindowManager.shared.show(text: fallbackText ?? "", relativeTo: sourceFrame)
            return nil
        }

        let currentSessionID = UUID()
        let ocrState = LiveTextOCRState(fallbackText: fallbackText ?? "")
        self.sessionID = currentSessionID
        self.state = ocrState

        let screen = sourceFrame.flatMap { rect in
            NSScreen.screens.first(where: { $0.frame.intersects(rect) })
        } ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let baseSize = sourceFrame?.size ?? image.size
        let maxW = visible.width * 0.86
        let maxH = max(240, visible.height * 0.78 - 54)
        let scale = min(maxW / max(1, baseSize.width), maxH / max(1, baseSize.height), 1)
        let imgW = max(280, (baseSize.width * scale).rounded())
        let imgH = max(140, (baseSize.height * scale).rounded())
        let totalHeight = imgH + 54

        let hostingView = NSHostingView(
            rootView: LiveTextOCRView(
                image: image,
                imageSize: CGSize(width: imgW, height: imgH),
                state: ocrState,
                onOverlayReady: { [weak self] overlay in
                    self?.overlayView = overlay
                },
                onClose: { [weak self] in self?.close() }
            )
        )
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        let panel = LiveTextPanel(
            contentRect: NSRect(x: 0, y: 0, width: imgW, height: totalHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(Int(CGWindowLevelForKey(.floatingWindow)) + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.contentView = hostingView

        if let sourceFrame {
            let x = min(max(visible.minX + 12, sourceFrame.midX - imgW / 2), visible.maxX - imgW - 12)
            let y = min(max(visible.minY + 12, sourceFrame.minY - 54), visible.maxY - totalHeight - 12)
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            FloatingWindowManager.centerWindow(panel)
        }

        previousExternalApplication = PluginAuxiliaryWindowFocus.capturePreviousExternalApplication()
        self.panel = panel
        PluginAuxiliaryWindowFocus.registerWindow(panel, role: .referenceFloating, windowID: "LiveTextOCRPanel")
        PluginAuxiliaryWindowFocus.beginPresentation(window: panel, role: .referenceFloating, activateApp: true)
        return currentSessionID
    }

    func updateFallbackText(_ text: String, sessionID: UUID) {
        guard self.sessionID == sessionID else { return }
        state?.fallbackText = text
    }

    func close(restoreFocus: Bool = true) {
        let previous = previousExternalApplication
        previousExternalApplication = nil
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        overlayView = nil
        sessionID = nil
        state = nil
        let old = panel
        old?.close()
        panel = nil
        if let old {
            PluginAuxiliaryWindowFocus.endPresentation(window: old, restoreFocus: restoreFocus, previous: previous)
            PluginAuxiliaryWindowFocus.unregisterWindow(old)
        }
    }
}

private struct LiveTextOCRView: View {
    let image: NSImage
    let imageSize: CGSize
    @ObservedObject var state: LiveTextOCRState
    let onOverlayReady: (ImageAnalysisOverlayView) -> Void
    let onClose: () -> Void

    @State private var transcript: String = ""
    @State private var isAnalyzing = true
    @State private var copied = false

    private var resolvedText: String {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return state.fallbackText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 10) {
            ZStack(alignment: .topTrailing) {
                LiveTextImageContainerView(
                    image: image,
                    onOverlayReady: onOverlayReady,
                    onTranscriptReady: { recognized in
                        transcript = recognized
                        isAnalyzing = false
                    }
                )
                .frame(width: imageSize.width, height: imageSize.height)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(FeaturePalette.accent.opacity(0.85), lineWidth: 1.5)
                )
                .shadow(color: .black.opacity(0.24), radius: 18, y: 6)

                HStack(spacing: 5) {
                    if isAnalyzing {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(isAnalyzing ? L10n.tr("正在识别图片文字…") : L10n.tr("可直接在图片上拖拽选字"))
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.68), in: Capsule())
                .padding(8)
                .allowsHitTesting(false)
            }

            HStack(spacing: 8) {
                Button {
                    let text = resolvedText
                    guard !text.isEmpty else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                } label: {
                    HStack(spacing: 5) {
                        AnnotationVectorIcon(kind: copied ? .check : .copy, size: 13)
                        Text(copied ? L10n.tr("已复制全部") : L10n.tr("复制全部"))
                    }
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(resolvedText.isEmpty)

                Button {
                    let text = resolvedText
                    LiveTextOCRWindowManager.shared.close(restoreFocus: false)
                    if !text.isEmpty {
                        TranslationPanelWindowManager.shared.show(sourceText: OCRTextReflow.normalizeForTranslation(text))
                    }
                } label: {
                    HStack(spacing: 5) {
                        AnnotationVectorIcon(kind: .translate, size: 13)
                        Text(L10n.tr("翻译"))
                    }
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(resolvedText.isEmpty)

                Button(action: onClose) {
                    HStack(spacing: 4) {
                        AnnotationVectorIcon(kind: .check, size: 13)
                        Text(L10n.tr("完成"))
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SettingsPalette.onAccent)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(FeaturePalette.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(SettingsPalette.canvas, in: Capsule())
            .overlay(Capsule().strokeBorder(FeaturePalette.border))
            .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
        }
        .frame(width: imageSize.width, height: imageSize.height + 54)
        .background(Color.clear)
    }
}

private struct LiveTextImageContainerView: NSViewRepresentable {
    let image: NSImage
    let onOverlayReady: (ImageAnalysisOverlayView) -> Void
    let onTranscriptReady: (String) -> Void

    func makeNSView(context: Context) -> LiveTextHostNSView {
        let view = LiveTextHostNSView(image: image, onOverlayReady: onOverlayReady, onTranscriptReady: onTranscriptReady)
        return view
    }

    func updateNSView(_ nsView: LiveTextHostNSView, context: Context) {}
}

@MainActor
final class LiveTextHostNSView: NSView {
    private let imageView = NSImageView()
    let overlayView = ImageAnalysisOverlayView()
    private let onTranscriptReady: (String) -> Void
    private var analysisTask: Task<Void, Never>?

    init(image: NSImage, showsImage: Bool = true, onOverlayReady: (ImageAnalysisOverlayView) -> Void = { _ in },
         onTranscriptReady: @escaping (String) -> Void) {
        self.onTranscriptReady = onTranscriptReady
        super.init(frame: .zero)

        imageView.image = image
        // 在截图选区中沿用原有像素，透明的同尺寸视图只为 VisionKit 提供坐标。
        imageView.imageScaling = showsImage ? .scaleProportionallyUpOrDown : .scaleAxesIndependently
        imageView.alphaValue = showsImage ? 1 : 0
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)

        overlayView.preferredInteractionTypes = .textSelection
        overlayView.isSupplementaryInterfaceHidden = true
        overlayView.trackingImageView = imageView
        overlayView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(overlayView)
        onOverlayReady(overlayView)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            overlayView.leadingAnchor.constraint(equalTo: imageView.leadingAnchor),
            overlayView.trailingAnchor.constraint(equalTo: imageView.trailingAnchor),
            overlayView.topAnchor.constraint(equalTo: imageView.topAnchor),
            overlayView.bottomAnchor.constraint(equalTo: imageView.bottomAnchor),
        ])

        analyze(image: image)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        analysisTask?.cancel()
    }

    func stopAnalysis() {
        analysisTask?.cancel()
        analysisTask = nil
        overlayView.analysis = nil
        imageView.image = nil
    }

    private func analyze(image: NSImage) {
        let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            ?? image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.cgImage }
        guard let cgImage else {
            onTranscriptReady("")
            return
        }
        analysisTask = Task { @MainActor [weak self] in
            let analyzer = ImageAnalyzer()
            let config = ImageAnalyzer.Configuration([.text])
            do {
                let analysis = try await analyzer.analyze(cgImage, orientation: .up, configuration: config)
                guard !Task.isCancelled, let self else { return }
                self.overlayView.analysis = analysis
                self.window?.makeFirstResponder(self.overlayView)
                self.onTranscriptReady(analysis.transcript)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.onTranscriptReady("")
            }
        }
    }
}

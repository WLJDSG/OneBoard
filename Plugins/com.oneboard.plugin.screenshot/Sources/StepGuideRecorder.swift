import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import ScreenCaptureKit

/// 捕获的单个操作步骤（保留无标注原图与点击坐标，支持编辑与重新渲染）。
struct CapturedGuideStep: Identifiable, Sendable {
    let id: UUID
    var index: Int
    var title: String
    var detail: String
    let appName: String
    let controlHint: String
    let capturedAt: Date
    /// 相对于截图逻辑尺寸的归一化点击坐标 (0...1, 0...1)，原点在左上角。
    let normalizedPoint: CGPoint
    let originalPNGData: Data
    var isDoubleClick: Bool = false
}

/// 带标注的操作步骤录制器：仅在显式录制期间按需启用辅助功能点击监听，
/// 遇到安全输入（密码框）自动跳过，点击瞬间抓取窗口静帧并读取 AX 控件语义。
@MainActor
final class StepGuideRecorder: ObservableObject {
    static let shared = StepGuideRecorder()

    @Published private(set) var isRecording = false
    @Published private(set) var steps: [CapturedGuideStep] = []
    @Published private(set) var skippedSecureInputCount = 0

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var lastClickAt: Date = .distantPast
    private var lastClickPoint: CGPoint = .zero
    private var captureGeneration = UUID()
    private var statusPanel: StepGuideStatusPanel?
    private var pendingCaptures = 0
    private var awaitingEditor = false

    private init() {}

    func startRecording() {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        guard !isRecording, !awaitingEditor, ScreenRecordingEngine.shared.state == .idle else { return }
        guard PermissionManager.shared.hasScreenRecordingPermission else {
            PermissionManager.shared.promptScreenRecordingPermission()
            return
        }
        guard PermissionManager.shared.hasAccessibilityPermission else {
            PermissionManager.shared.promptAccessibilityPermission()
            return
        }

        steps = []
        skippedSecureInputCount = 0
        lastClickAt = .distantPast
        captureGeneration = UUID()
        isRecording = true

        let mask = CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let recorder = Unmanaged<StepGuideRecorder>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    let trusted = AXIsProcessTrusted()
                    if type == .tapDisabledByUserInput || !trusted {
                        if let tap = recorder.eventTap {
                            CGEvent.tapEnable(tap: tap, enable: false)
                        }
                        Task { @MainActor in
                            recorder.stopRecording()
                        }
                    } else if let tap = recorder.eventTap {
                        CGEvent.tapEnable(tap: tap, enable: true)
                    }
                    return Unmanaged.passUnretained(event)
                }
                guard type == .leftMouseDown else { return Unmanaged.passUnretained(event) }
                let location = event.location
                Task { @MainActor in
                    recorder.handleLeftClick(at: location)
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else {
            AppLogger.shared.warning("[StepGuideRecorder] 无法创建辅助功能点击监听")
            isRecording = false
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.eventTap = tap
        self.runLoopSource = source
        statusPanel = StepGuideStatusPanel()
        statusPanel?.updateShelf(windowNumber: nil)
        publishStatus()
        AppLogger.shared.info("[StepGuideRecorder] 开始步骤指南录制")
        #endif
    }

    func updateShelf(windowNumber: Int?) {
        statusPanel?.updateShelf(windowNumber: windowNumber)
    }

    private func publishStatus() {
        PluginHostBridge.performPluginAction(
            pluginID: "com.oneboard.plugin.file-staging", action: "updateStepGuideStatus",
            payloadJSON: isRecording ? "{\"count\":\(steps.count)}" : "{}"
        )
    }

    func stopRecordingAndOpenEditor() {
        guard isRecording else { return }
        endListening()
        awaitingEditor = true
        guard pendingCaptures > 0 else { return openEditor() }
        // 已提交的静帧允许返回，卡住的系统截图不能一直阻止打开编辑器。
        let generation = captureGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.captureGeneration == generation, self.awaitingEditor else { return }
            self.openEditor()
        }
    }

    private func openEditor() {
        awaitingEditor = false
        captureGeneration = UUID()
        pendingCaptures = 0
        steps.sort { $0.capturedAt < $1.capturedAt }
        for i in steps.indices { steps[i].index = i + 1 }
        StepGuideEditorWindowManager.shared.show(
            steps: steps,
            skippedSecureInputCount: skippedSecureInputCount
        )
        steps.removeAll()
    }

    func stopRecording() {
        endListening()
        captureGeneration = UUID()
        pendingCaptures = 0
        awaitingEditor = false
        steps.removeAll()
    }

    private func endListening() {
        guard isRecording else { return }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        isRecording = false
        statusPanel?.close()
        statusPanel = nil
        publishStatus()
    }

    private func handleLeftClick(at cgLocation: CGPoint) {
        guard isRecording, statusPanel?.containsControl(at: cgLocation) != true else { return }

        // 密码安全输入保护：绝不截取密码框画面
        if SecureInputMonitor.inspectSystemState().isLocked {
            skippedSecureInputCount += 1
            return
        }

        let now = Date()
        let distance = hypot(cgLocation.x - lastClickPoint.x, cgLocation.y - lastClickPoint.y)
        if now.timeIntervalSince(lastClickAt) < 0.6 && distance < 16, pendingCaptures == 0, !steps.isEmpty {
            // 600ms 内同位置连点合并为双击，避免重复废帧
            let idx = steps.count - 1
            steps[idx].isDoubleClick = true
            if !steps[idx].title.hasPrefix("双击") {
                steps[idx].title = steps[idx].title.replacingOccurrences(of: "点击", with: "双击")
            }
            lastClickAt = now
            return
        }
        guard pendingCaptures < 4 else { return }
        lastClickAt = now
        lastClickPoint = cgLocation

        let frontApp = NSWorkspace.shared.frontmostApplication
        let appName = frontApp?.localizedName ?? "macOS"
        let hint = Self.resolveControlHint(at: cgLocation)
        let currentGen = captureGeneration

        pendingCaptures += 1
        Task {
            defer {
                if self.captureGeneration == currentGen {
                    self.pendingCaptures -= 1
                    if self.pendingCaptures == 0 && self.awaitingEditor { self.openEditor() }
                }
            }
            guard self.captureGeneration == currentGen, self.isRecording,
                  let capture = await self.captureActiveDisplayFrame(clickPoint: cgLocation, generation: currentGen),
                  self.captureGeneration == currentGen else { return }
            let nextIndex = self.steps.count + 1
            let title: String
            if let hint, !hint.isEmpty {
                title = L10n.format("在 %@ 中点击「%@」", appName, hint)
            } else {
                title = L10n.format("在 %@ 中执行点击操作", appName)
            }
            let detail = hint.map { L10n.format("点击目标控件「%@」。", $0) }
                ?? L10n.format("在 %@ 界面标注位置执行点击。", appName)
            let step = CapturedGuideStep(
                id: UUID(),
                index: nextIndex,
                title: title,
                detail: detail,
                appName: appName,
                controlHint: hint ?? L10n.tr("点击此处"),
                capturedAt: now,
                normalizedPoint: capture.normalizedPoint,
                originalPNGData: capture.pngData
            )
            self.steps.append(step)
            if self.isRecording { self.publishStatus() }
        }
    }

    /// 通过辅助功能读取点击位置控件的标题或描述（零输入监控权限）。
    private static func resolveControlHint(at point: CGPoint) -> String? {
        #if ONEBOARD_MAC_APP_STORE
        return nil
        #else
        let systemWide = AXUIElementCreateSystemWide()
        var element: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &element)
        guard status == .success, let el = element else { return nil }

        for attr in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, attr as CFString, &value) == .success,
               let text = value as? String {
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty && cleaned.count <= 48 {
                    return cleaned
                }
            }
        }
        return nil
        #endif
    }

    private func captureActiveDisplayFrame(clickPoint: CGPoint, generation: UUID) async -> (pngData: Data, normalizedPoint: CGPoint)? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard isRecording, generation == captureGeneration, !SecureInputMonitor.inspectSystemState().isLocked,
                  let display = content.displays.first(where: { $0.frame.contains(clickPoint) }) else { return nil }
            let ids = Set(statusPanel?.controlWindows.map { $0.windowNumber } ?? [])
            let controls = content.windows.filter { ids.contains(Int($0.windowID)) }
            let filter = SCContentFilter(display: display, excludingWindows: controls)
            let config = SCStreamConfiguration()
            config.width = min(display.width, 1920)
            config.height = min(display.height, 1200)
            config.showsCursor = false

            let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let rep = NSBitmapImageRep(cgImage: cgImage)
            guard let pngData = rep.representation(using: .png, properties: [:]) else { return nil }

            let normX = min(1, max(0, (clickPoint.x - display.frame.minX) / max(1, display.frame.width)))
            let normY = min(1, max(0, (clickPoint.y - display.frame.minY) / max(1, display.frame.height)))
            return (pngData, CGPoint(x: normX, y: normY))
        } catch {
            AppLogger.shared.error("[StepGuideRecorder] 捕获步骤静帧失败: \(error.localizedDescription)")
            return nil
        }
    }

    /// 在原图上绘制序号圆点与高亮聚焦框，返回可直接展示或导出的标注图片。
    nonisolated static func renderAnnotatedImage(for step: CapturedGuideStep) -> NSImage? {
        guard let base = NSImage(data: step.originalPNGData) else { return nil }
        let size = base.size
        guard size.width > 0, size.height > 0 else { return base }

        let rendered = NSImage(size: size)
        rendered.lockFocus()
        defer { rendered.unlockFocus() }

        base.draw(in: NSRect(origin: .zero, size: size))

        // AppKit 坐标原点在左下角，需翻转 Y
        let px = step.normalizedPoint.x * size.width
        let py = (1.0 - step.normalizedPoint.y) * size.height

        let ringRadius: CGFloat = max(18, min(size.width, size.height) * 0.022)
        let ringRect = NSRect(x: px - ringRadius, y: py - ringRadius, width: ringRadius * 2, height: ringRadius * 2)

        NSColor.systemRed.withAlphaComponent(0.18).setFill()
        NSBezierPath(ovalIn: ringRect).fill()

        let strokePath = NSBezierPath(ovalIn: ringRect)
        strokePath.lineWidth = 3
        NSColor.systemRed.setStroke()
        strokePath.stroke()

        // 序号徽章
        let badgeSize: CGFloat = 28
        let badgeOrigin = NSPoint(
            x: min(size.width - badgeSize - 6, px + ringRadius * 0.55),
            y: min(size.height - badgeSize - 6, py + ringRadius * 0.55)
        )
        let badgeRect = NSRect(origin: badgeOrigin, size: NSSize(width: badgeSize, height: badgeSize))
        NSColor.systemRed.setFill()
        NSBezierPath(ovalIn: badgeRect).fill()

        let label = NSAttributedString(
            string: "\(step.index)",
            attributes: [
                .font: NSFont.boldSystemFont(ofSize: 14),
                .foregroundColor: NSColor.white,
            ]
        )
        let labelSize = label.size()
        label.draw(at: NSPoint(
            x: badgeRect.midX - labelSize.width / 2,
            y: badgeRect.midY - labelSize.height / 2
        ))

        return rendered
    }
}

import AppKit
import SwiftUI

/// 操作步骤编辑器窗口管理器：录制结束后展示步骤列表、自动落标画面与一键导出。
@MainActor
final class StepGuideEditorWindowManager: NSObject, NSWindowDelegate {
    static let shared = StepGuideEditorWindowManager()
    private var window: NSWindow?
    private var previousExternalApplication: NSRunningApplication?

    private override init() {
        super.init()
    }

    func show(steps: [CapturedGuideStep], skippedSecureInputCount: Int = 0) {
        close(restoreFocus: false)
        let rootView = StepGuideEditorView(
            initialSteps: steps,
            skippedSecureInputCount: skippedSecureInputCount,
            onClose: { [weak self] in self?.close() }
        )
        let window = PluginManagedWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1020, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.title = L10n.tr("操作步骤指南")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 820, height: 560)
        window.contentView = NSHostingView(rootView: rootView)
        window.center()
        previousExternalApplication = PluginAuxiliaryWindowFocus.capturePreviousExternalApplication()
        self.window = window
        PluginAuxiliaryWindowFocus.registerWindow(window, role: .persistent, windowID: "StepGuideEditorWindow")
        PluginAuxiliaryWindowFocus.beginPresentation(window: window, role: .persistent, activateApp: true)
    }

    func close(restoreFocus: Bool = true) {
        guard let current = window else { return }
        let previous = previousExternalApplication
        previousExternalApplication = nil
        current.delegate = nil
        window = nil
        current.close()
        PluginAuxiliaryWindowFocus.endPresentation(window: current, restoreFocus: restoreFocus, previous: previous)
        PluginAuxiliaryWindowFocus.unregisterWindow(current)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closedWindow = notification.object as? NSWindow, closedWindow === window else { return }
        let previous = previousExternalApplication
        previousExternalApplication = nil
        closedWindow.delegate = nil
        window = nil
        PluginAuxiliaryWindowFocus.endPresentation(window: closedWindow, restoreFocus: true, previous: previous)
        PluginAuxiliaryWindowFocus.unregisterWindow(closedWindow)
    }
}

private struct StepGuideEditorView: View {
    @State private var documentTitle = L10n.tr("操作步骤指南")
    @State private var steps: [CapturedGuideStep]
    @State private var selectedID: UUID?
    @State private var exportAsPDF = false
    @State private var statusMessage: String?
    @State private var isPolishing = false
    let skippedSecureInputCount: Int
    let onClose: () -> Void

    init(initialSteps: [CapturedGuideStep], skippedSecureInputCount: Int, onClose: @escaping () -> Void) {
        _steps = State(initialValue: initialSteps)
        _selectedID = State(initialValue: initialSteps.first?.id)
        self.skippedSecureInputCount = skippedSecureInputCount
        self.onClose = onClose
    }

    private var selectedIndex: Int? {
        guard let selectedID else { return nil }
        return steps.firstIndex(where: { $0.id == selectedID })
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                TextField(L10n.tr("指南标题"), text: $documentTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18, weight: .bold))
                Spacer()
                SettingsSegmentedPicker(
                    selection: $exportAsPDF,
                    options: [
                        SettingsPickerOption(false, L10n.tr("Markdown + 图片")),
                        SettingsPickerOption(true, L10n.tr("图文 PDF")),
                    ],
                    compact: true
                )
                Button(isPolishing ? L10n.tr("润色中…") : L10n.tr("AI 润色文案")) {
                    polishWithAI()
                }
                .buttonStyle(SettingsActionStyle())
                .disabled(isPolishing || steps.isEmpty)

                Button(exportAsPDF ? L10n.tr("导出 PDF") : L10n.tr("导出 Markdown")) {
                    exportGuide()
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .disabled(steps.isEmpty)
            }

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L10n.format("已捕获 %@ 个步骤", String(steps.count)))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if skippedSecureInputCount > 0 {
                            Text(L10n.format("已跳过 %@ 次密码输入", String(skippedSecureInputCount)))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.orange)
                        }
                    }

                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(Array(steps.enumerated()), id: \.element.id) { idx, step in
                                let isSelected = step.id == selectedID
                                HStack(alignment: .top, spacing: 10) {
                                    Text("\(idx + 1)")
                                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.white)
                                        .frame(width: 22, height: 22)
                                        .background(isSelected ? SettingsPalette.accent : Color.secondary.opacity(0.5), in: Circle())

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(step.title)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .lineLimit(2)
                                        Text(step.controlHint)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(SettingsPalette.accent)
                                        Text(step.detail)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(10)
                                .background(
                                    isSelected ? SettingsPalette.accent.opacity(0.1) : SettingsPalette.surface,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(isSelected ? SettingsPalette.accent.opacity(0.45) : SettingsPalette.border)
                                )
                                .contentShape(Rectangle())
                                .onTapGesture { selectedID = step.id }
                            }
                        }
                    }
                }
                .frame(width: 320)

                if let idx = selectedIndex {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(L10n.format("步骤 %@ · %@", String(idx + 1), steps[idx].appName))
                                .font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Button(L10n.tr("删除此步")) {
                                steps.remove(at: idx)
                                reindexSteps()
                                selectedID = steps.indices.contains(idx) ? steps[idx].id : steps.last?.id
                            }
                            .buttonStyle(SettingsActionStyle())
                        }

                        if let image = StepGuideRecorder.renderAnnotatedImage(for: steps[idx]) {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            TextField(L10n.tr("步骤标题"), text: $steps[idx].title)
                                .textFieldStyle(.roundedBorder)
                            TextField(L10n.tr("步骤说明"), text: $steps[idx].detail)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                    .padding(14)
                    .featureCardStyle()
                } else {
                    FeatureEmptyState(title: "暂无步骤", subtitle: "录制时的点击操作会自动生成步骤列表", icon: "list.number")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .featureCardStyle()
                }
            }

            if let statusMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(statusMessage).font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        .padding(20)
        .padding(.top, 12)
        .background(SettingsBackdrop())
    }

    private func reindexSteps() {
        for idx in steps.indices {
            steps[idx].index = idx + 1
        }
    }

    private func exportGuide() {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        let stamp = Int(Date().timeIntervalSince1970) % 100_000
        do {
            if exportAsPDF {
                let dest = desktop.appendingPathComponent("OneBoard_步骤指南_\(stamp).pdf")
                let url = try StepGuideExporter.exportPDF(title: documentTitle, steps: steps, outputURL: dest)
                statusMessage = L10n.format("已导出图文 PDF 到桌面：%@", url.lastPathComponent)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                let folder = desktop.appendingPathComponent("OneBoard_步骤指南_\(stamp)", isDirectory: true)
                let url = try StepGuideExporter.exportMarkdownBundle(title: documentTitle, steps: steps, destinationDirectory: folder)
                statusMessage = L10n.format("已导出 Markdown 指南包到桌面：%@", folder.lastPathComponent)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func polishWithAI() {
        guard !steps.isEmpty else { return }
        isPolishing = true
        let rawLines = steps.enumerated().map { idx, s in
            "\(idx + 1). [\(s.appName)] \(s.title) | \(s.detail)"
        }.joined(separator: "\n")
        let prompt = """
        请将以下操作步骤润色为简洁、清晰、专业的中文操作说明，每行保持“序号. 标题 | 说明”格式，不要增删步骤数量：
        \(rawLines)
        """
        Task {
            do {
                let polished = try await PluginHostBridge.completeAI(selection: "", prompt: prompt)
                let lines = polished.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                for (idx, line) in lines.prefix(steps.count).enumerated() {
                    let stripped = line.replacingOccurrences(of: #"^\d+\.\s*"#, with: "", options: .regularExpression)
                    let parts = stripped.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    if let first = parts.first, !first.isEmpty {
                        steps[idx].title = first
                    }
                    if parts.count >= 2, !parts[1].isEmpty {
                        steps[idx].detail = parts[1]
                    }
                }
                statusMessage = L10n.tr("已使用智能引擎完成步骤文案润色")
            } catch {
                statusMessage = error.localizedDescription
            }
            isPolishing = false
        }
    }
}

import AppKit
import SwiftUI

struct ScreenRecordingControlBarView: View {
    @ObservedObject var engine = ScreenRecordingEngine.shared
    @ObservedObject var annStore = RecordingAnnotationStore.shared
    @ObservedObject var keystrokeMonitor = KeystrokeOverlayMonitor.shared
    let onStart: () -> Void
    let onStop: () -> Void
    let onCancel: () -> Void
    let onToggleDrawing: (Bool) -> Void

    var body: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)

            if engine.state.isRecording && annStore.isDrawingEnabled {
                annotationStrip
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            primaryHUD
        }
        .frame(width: 420, height: 104, alignment: .bottom)
        .environment(\.colorScheme, .dark)
        .animation(.easeOut(duration: 0.16), value: annStore.isDrawingEnabled)
    }

    var primaryHUD: some View {
        HStack(spacing: 4) {
            if engine.state.isRecording {
                HStack(spacing: 7) {
                    Circle()
                        .fill(engine.isPaused ? Color.orange : Color.red)
                        .frame(width: 7, height: 7)
                    Text(engine.formattedElapsed)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 6)

                hudDivider

                iconButton(
                    systemName: engine.isPaused ? "play.fill" : "pause.fill",
                    isOn: engine.isPaused,
                    help: engine.isPaused ? L10n.tr("继续录制") : L10n.tr("暂停录制")
                ) {
                    engine.togglePause()
                }

                iconButton(
                    systemName: "pencil.tip",
                    isOn: annStore.isDrawingEnabled,
                    help: L10n.tr("标注画笔")
                ) {
                    onToggleDrawing(!annStore.isDrawingEnabled)
                }

                iconButton(
                    systemName: "keyboard",
                    isOn: engine.config.showKeystrokes,
                    help: L10n.tr("按键回显")
                ) {
                    engine.config.showKeystrokes.toggle()
                    if engine.config.showKeystrokes {
                        KeystrokeOverlayMonitor.shared.startIfAuthorized()
                    } else {
                        KeystrokeOverlayMonitor.shared.stop()
                    }
                }

                hudDivider

                shutterButton(isRecording: true, action: onStop)
            } else {
                iconButton(systemName: "speaker.wave.2.fill", isOn: engine.config.captureSystemAudio, help: L10n.tr("系统音频")) {
                    engine.config.captureSystemAudio.toggle()
                }
                iconButton(systemName: "mic.fill", isOn: engine.config.captureMicrophone, help: L10n.tr("麦克风")) {
                    engine.config.captureMicrophone.toggle()
                }
                iconButton(systemName: "keyboard", isOn: engine.config.showKeystrokes, help: L10n.tr("按键回显")) {
                    engine.config.showKeystrokes.toggle()
                }

                hudDivider

                HStack(spacing: 2) {
                    fpsSegment(30)
                    fpsSegment(60)
                }
                .padding(2)
                .background(.white.opacity(0.07), in: Capsule())

                hudDivider

                shutterButton(isRecording: false, action: onStart)

                iconButton(systemName: "xmark", isOn: false, help: L10n.tr("取消")) {
                    onCancel()
                }
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 44)
        .background(
            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(Color(white: 0.09).opacity(0.62))
        )
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7))
        .shadow(color: .black.opacity(0.36), radius: 16, y: 6)
    }

    var annotationStrip: some View {
        HStack(spacing: 3) {
            drawToolButton(.pen, systemName: "pencil.tip", help: "画笔")
            drawToolButton(.arrow, systemName: "arrow.up.right", help: "箭头")
            drawToolButton(.rectangle, systemName: "rectangle", help: "矩形")
            drawToolButton(.text, systemName: "textformat", help: "文字")

            hudDivider

            ForEach(RecordingAnnotationStore.colorSwatches, id: \.self) { hex in
                let selected = annStore.activeColorHex == hex
                Button {
                    annStore.activeColorHex = hex
                } label: {
                    Circle()
                        .fill(RecordingAnnotationItem(tool: .pen, colorHex: hex).swiftUIColor)
                        .frame(width: 14, height: 14)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white, lineWidth: selected ? 2 : 0)
                                .padding(-2)
                        )
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
            }

            hudDivider

            iconButton(systemName: "arrow.uturn.backward", isOn: false, help: L10n.tr("撤销")) {
                annStore.undo()
            }
            iconButton(
                systemName: annStore.annotationsVisible ? "eye" : "eye.slash",
                isOn: !annStore.annotationsVisible,
                help: annStore.annotationsVisible ? L10n.tr("隐藏全部标注") : L10n.tr("显示全部标注")
            ) {
                annStore.toggleVisibility()
            }
            iconButton(systemName: "trash", isOn: false, help: L10n.tr("清空标注")) {
                annStore.clear()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(
            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(Color(white: 0.09).opacity(0.65))
        )
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7))
        .shadow(color: .black.opacity(0.32), radius: 12, y: 4)
    }

    var hudDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: 1, height: 18)
            .padding(.horizontal, 3)
    }

    func drawToolButton(_ tool: RecordingStrokeTool, systemName: String, help: String) -> some View {
        iconButton(systemName: systemName, isOn: annStore.activeTool == tool, help: L10n.tr(help)) {
            annStore.activeTool = tool
            if tool != .text {
                annStore.cancelPendingText()
            }
        }
    }

    func iconButton(systemName: String, isOn: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isOn ? Color(red: 0.58, green: 0.77, blue: 1.0) : .white.opacity(0.76))
                .frame(width: 30, height: 30)
                .background(isOn ? FeaturePalette.accent.opacity(0.24) : Color.clear, in: Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    func shutterButton(isRecording: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(.white.opacity(0.12))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.86), lineWidth: 1.5))
                    .frame(width: 30, height: 30)
                RoundedRectangle(cornerRadius: isRecording ? 3 : 9, style: .continuous)
                    .fill(Color(red: 1.0, green: 0.23, blue: 0.19))
                    .frame(width: isRecording ? 11 : 18, height: isRecording ? 11 : 18)
            }
        }
        .buttonStyle(.plain)
        .help(isRecording ? L10n.tr("停止录制") : L10n.tr("开始录制"))
    }

    func fpsSegment(_ value: Int) -> some View {
        let selected = engine.config.fps == value
        return Button {
            engine.config.fps = value
        } label: {
            Text(value == 60 ? "60 fps" : "30")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(selected ? .white : .white.opacity(0.58))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(selected ? .white.opacity(0.18) : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

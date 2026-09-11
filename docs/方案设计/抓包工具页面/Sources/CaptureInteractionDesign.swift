import SwiftUI

/// 仅用于抓包工作台；交互频繁的列表、筛选和键盘操作保持即时。
enum CaptureMotion {
    static let feedback = InterfaceMotion.feedback
    static let enterDuration = InterfaceMotion.revealDuration
    static let exitDuration = InterfaceMotion.dismissDuration
    static let enter = Animation.timingCurve(0.05, 0.7, 0.1, 1, duration: enterDuration)
    static let exit = Animation.timingCurve(0.3, 0, 0.8, 0.15, duration: exitDuration)
    static let result = Animation.timingCurve(0.05, 0.7, 0.1, 1, duration: 0.2)
    static let loadingDelay: Duration = .milliseconds(200)
    static let copyFeedbackDuration: Duration = .seconds(2)
    static let revealOffset: CGFloat = 8
}

/// 只在异步结果的新版本到达时揭示；标签切换和逐字更新不重复播放。
struct CaptureResultReveal: ViewModifier {
    let revision: Int
    let reduced: Bool
    @State private var visible = true
    @State private var observedRevision: Int

    init(revision: Int, reduced: Bool) {
        self.revision = revision
        self.reduced = reduced
        _observedRevision = State(initialValue: revision)
    }

    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible || reduced ? 0 : CaptureMotion.revealOffset)
            .task(id: revision) {
                guard revision != observedRevision else { visible = true; return }
                observedRevision = revision
                guard !reduced else { visible = true; return }
                var instant = Transaction(); instant.disablesAnimations = true
                withTransaction(instant) { visible = false }
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                withAnimation(CaptureMotion.result) { visible = true }
            }
            .onChange(of: reduced) { _, value in
                if value {
                    var instant = Transaction(); instant.disablesAnimations = true
                    withTransaction(instant) { visible = true }
                }
            }
    }
}

/// 无无限闪烁动画；延迟出现的稳定骨架让加载态保持可读和可取消。
struct CaptureAnalysisLoading: View {
    let visible: Bool
    let cancel: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                ProgressView().controlSize(.small).opacity(visible ? 1 : 0)
                Text(visible ? "正在分析选中请求…" : "正在准备材料…")
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 8)
                Button("取消", action: cancel)
            }
            if visible {
                VStack(alignment: .leading, spacing: 10) {
                    RoundedRectangle(cornerRadius: 4).fill(SettingsPalette.hover).frame(height: 12)
                    RoundedRectangle(cornerRadius: 4).fill(SettingsPalette.hover).frame(height: 12).padding(.trailing, 35)
                    RoundedRectangle(cornerRadius: 4).fill(SettingsPalette.hover).frame(height: 12).padding(.trailing, 70)
                }.accessibilityHidden(true)
                Label("演示状态 · 未调用真实模型", systemImage: "info.circle")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }.padding(14).featureCardStyle()
    }
}

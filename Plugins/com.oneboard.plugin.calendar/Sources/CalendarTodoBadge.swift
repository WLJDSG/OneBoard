import SwiftUI

/// 只截断可见文案，辅助功能和提示仍保留完整数量。
struct CalendarTodoBadge: View {
    let count: Int

    static func label(for count: Int) -> String? {
        guard count > 0 else { return nil }
        return count > 99 ? "99+" : String(count)
    }

    var body: some View {
        if let label = Self.label(for: count) {
            HStack(spacing: 3) {
                Image(systemName: "checklist").font(.system(size: 9, weight: .semibold))
                Text(label).font(.system(size: 10, weight: .semibold)).monospacedDigit()
            }
                .foregroundStyle(FeaturePalette.accent)
                .padding(.horizontal, 5).frame(minHeight: 16)
                .background(FeaturePalette.accent.opacity(0.12), in: Capsule())
                .fixedSize()
                .accessibilityLabel("\(count) 项未完成待办")
                .help("\(count) 项未完成待办")
                .allowsHitTesting(false)
        }
    }
}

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
                Image(systemName: "checklist").font(.system(size: 8, weight: .medium))
                Text(label).font(.system(size: 9, weight: .medium)).monospacedDigit()
            }
                .foregroundStyle(FeaturePalette.secondary)
                .padding(.horizontal, 3).frame(minHeight: 14)
                .fixedSize()
                .accessibilityLabel("\(count) 项未完成待办")
                .help("\(count) 项未完成待办")
                .allowsHitTesting(false)
        }
    }
}

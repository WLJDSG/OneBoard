import OneBoardCore
import OneBoardDesignSystem
import SwiftUI

/// 工具参数用明确标题和统一间距分组，避免把算法、密钥和可选项混成一张表单。
struct ToolParameterSection<Content: View>: View {
    let title: String
    var detail: String = ""
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(.system(size: 12, weight: .semibold))
                if !detail.isEmpty { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary) }
                Spacer(minLength: 0)
            }
            content
        }.font(.system(size: 12)).controlSize(.small)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FeaturePalette.border))
    }
}

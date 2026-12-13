import OneBoardCore
import SwiftUI

/// 日历与待办设置页：由已安装插件动态提供日历与待办设置区块。
struct ScheduleSettingsView: View {
    @ObservedObject private var pluginRegistry = FeaturePluginRegistry.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if pluginRegistry.isActive(OneBoardPluginID.calendar) {
                    PluginSlotHostView(pluginID: OneBoardPluginID.calendar, slot: "settings.schedule.calendar")
                }
                if pluginRegistry.isActive(OneBoardPluginID.todo) {
                    PluginSlotHostView(pluginID: OneBoardPluginID.todo, slot: "settings.schedule.todo")
                }
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .hideAppKitScrollIndicators()
    }
}

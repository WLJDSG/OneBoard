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
                    ReminderSettingsCard {
                        InstalledPluginStore.shared.makeSettingsViewController(
                            forPluginID: OneBoardPluginID.todo, slot: "settings.schedule.todo"
                        )
                    }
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

// 让分组网格直接拿到滚动区的可用宽度，列表加载和换行后由 SwiftUI 更新卡片高度。
@MainActor
struct ReminderSettingsCard: View {
    let makeController: () -> NSViewController?
    @State private var content: AnyView?

    var body: some View {
        VStack(spacing: 0) {
            if let content {
                content.fixedSize(horizontal: false, vertical: true)
            } else {
                Color.clear.frame(height: 1)
                    .onAppear {
                        if let hosted = makeController() as? ReminderSettingsHosting {
                            content = hosted.reminderSettingsContent
                        } else {
                            content = AnyView(PluginSlotHostView(
                                pluginID: OneBoardPluginID.todo, slot: "settings.schedule.todo"
                            ))
                        }
                    }
            }
        }
        .accessibilityIdentifier("schedule.reminderSettingsCard")
    }
}

@MainActor
private protocol ReminderSettingsHosting {
    var reminderSettingsContent: AnyView { get }
}

extension NSHostingController: ReminderSettingsHosting {
    fileprivate var reminderSettingsContent: AnyView { AnyView(rootView) }
}

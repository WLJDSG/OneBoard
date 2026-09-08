import SwiftUI

struct AIConfiguredModelPicker: View {
    @Binding var selection: String
    @ObservedObject private var providers = AIModelSwitcherViewModel.shared
    private var profiles: [AIProviderProfile] { providers.configuredToolProfiles }

    var body: some View {
        AIConfiguredModelPickerContent(selection: $selection, profiles: profiles) {
            SettingsWindowManager.shared.show(selectedTab: .aiModels)
        }
        .onAppear { normalize() }
        .onChange(of: profiles.map(\.id)) { _, _ in normalize() }
    }

    private func normalize() {
        let normalized = AIConfiguredModelSelection.normalized(selection, available: profiles)
        if normalized != selection { selection = normalized }
    }
}

/// 独立内容视图便于验证无配置与已有配置的真实视觉状态。
struct AIConfiguredModelPickerContent: View {
    @Binding var selection: String
    let profiles: [AIProviderProfile]
    let configure: () -> Void
    @State private var showingChoices = false
    private var selected: AIProviderProfile? { profiles.first { $0.id.uuidString == selection } }

    var body: some View {
        HStack(spacing: 10) {
            Button { showingChoices.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").foregroundStyle(selected == nil ? SettingsPalette.muted : SettingsPalette.accent)
                    if let selected {
                        Text(selected.title).fontWeight(.medium).lineLimit(1)
                        Text(selected.model).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    } else {
                        Text(profiles.isEmpty ? "请先配置 AI 模型" : "请选择 AI 模型").foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                }.font(.system(size: 12)).padding(.horizontal, 12).frame(height: 36)
                    .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SettingsPalette.border))
            }.buttonStyle(.plain)
                .disabled(profiles.isEmpty).accessibilityLabel("AI 模型")
                .popover(isPresented: $showingChoices, arrowEdge: .bottom) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(profiles) { profile in
                                Button {
                                    selection = profile.id.uuidString
                                    showingChoices = false
                                } label: {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(profile.title).font(.system(size: 12, weight: .medium))
                                            Text(profile.model).font(.system(size: 11)).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if profile.id.uuidString == selection { Image(systemName: "checkmark").foregroundStyle(SettingsPalette.accent) }
                                    }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                        .background(profile.id.uuidString == selection ? SettingsPalette.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }.padding(8)
                    }.frame(width: 360, height: min(CGFloat(profiles.count) * 58 + 16, 320))
                }
            Button(profiles.isEmpty ? "去配置" : "管理") { configure() }
                .buttonStyle(.borderless).font(.system(size: 11)).fixedSize()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

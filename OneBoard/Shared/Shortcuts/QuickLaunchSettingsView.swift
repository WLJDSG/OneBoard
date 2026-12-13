import SwiftUI
import AppKit
import Carbon.HIToolbox
import KeyboardShortcuts


struct QuickLaunchToolIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.86), color],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
                .strokeBorder(.white.opacity(0.24), lineWidth: 0.75)
            Image(systemName: symbol)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .shadow(color: color.opacity(0.22), radius: 3, x: 0, y: 1.5)
        .accessibilityHidden(true)
    }
}

struct QuickLaunchSettingsView: View {
    var isHoldOverlay = false
    @State private var bindings = QuickLaunchBindings.load()
    @State private var editingKey: String?
    @AppStorage(QuickLaunchModifierPreset.storageKey) private var modifierPresetRaw = QuickLaunchModifierPreset.option.rawValue
    @ObservedObject private var secureInput = SecureInputMonitor.shared
    @ObservedObject private var pluginRegistry = FeaturePluginRegistry.shared

    private func visibleBinding(for key: String) -> QuickLaunchBinding? {
        guard let binding = bindings[key] else { return nil }
        if binding.kind == "tool", !QuickLaunchBindings.isToolEnabled(binding.target) {
            return nil
        }
        return binding
    }

    private var modifierPreset: QuickLaunchModifierPreset {
        QuickLaunchModifierPreset(rawValue: modifierPresetRaw) ?? .option
    }

    private var modifierPresetBinding: Binding<QuickLaunchModifierPreset> {
        Binding(
            get: { modifierPreset },
            set: { next in
                guard next != modifierPreset else { return }
                modifierPresetRaw = next.rawValue
                QuickLaunchBindings.register(forceScreenshotSync: true)
            }
        )
    }

    var body: some View {
        VStack(spacing: 12) {
            if !isHoldOverlay, secureInput.state.isLocked {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(secureInput.state.bannerTitle)
                            .font(.system(size: 13, weight: .semibold))
                        Text(L10n.tr("离开密码输入框或重启对应应用后自动恢复。"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if let appName = secureInput.state.ownerAppName, !appName.isEmpty {
                        Button(L10n.format("切换到 %@", appName)) {
                            secureInput.activateOwnerApplication()
                        }
                        .buttonStyle(SettingsActionStyle())
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
                )
            }

            if isHoldOverlay {
                VStack(spacing: 4) {
                    Text(L10n.format("按住 %@，点击键位即可绑定", modifierPreset.displayName))
                        .font(.headline)
                    Text(L10n.tr("按下已绑定的键位执行，面板自动关闭。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                HStack(alignment: .center, spacing: 12) {
                    Text(L10n.tr("点击键位配置快捷键"))
                        .font(.system(size: 13.5, weight: .semibold))
                    Spacer(minLength: 12)
                    HStack(spacing: 8) {
                        Text(L10n.tr("触发修饰键"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        SettingsSegmentedPicker(
                            selection: modifierPresetBinding,
                            options: QuickLaunchModifierPreset.allCases.map { SettingsPickerOption($0, $0.symbol) },
                            compact: true
                        )
                    }
                }
                .padding(.horizontal, 4)

                Divider().opacity(0.45)
            }

            VStack(spacing: 6) {
                ForEach(0..<QuickLaunchBindings.rows.count, id: \.self) { row in
                    let isFunctionRow = row == 0
                    let isSpaceRow = QuickLaunchBindings.rows[row] == ["Space"]
                    HStack(spacing: 5) {
                        ForEach(QuickLaunchBindings.rows[row], id: \.self) { key in
                            keycapButton(for: key, compact: isFunctionRow)
                        }
                    }
                    .padding(.horizontal, isFunctionRow ? 0 : (isSpaceRow ? 140 : CGFloat(row - 1) * 16))
                }
            }
        }
        .padding(.vertical, 10)
        .onAppear {
            QuickLaunchBindings.migrate()
            QuickLaunchBindings.migrateLauncherDefaults()
            bindings = QuickLaunchBindings.load()
            if !isHoldOverlay {
                secureInput.beginObserving(token: "QuickLaunchSettingsView")
            }
        }
        .onDisappear {
            if !isHoldOverlay {
                secureInput.endObserving(token: "QuickLaunchSettingsView")
            }
        }
        .onChange(of: editingKey) { _, next in
            if isHoldOverlay {
                OptionHoldBindingsPanel.shared.isEditingBinding = (next != nil)
            }
        }
        .sheet(isPresented: Binding(get: { editingKey != nil }, set: { if !$0 { editingKey = nil } })) {
            if let key = editingKey {
                QuickLaunchBindingSheet(
                    keyLabel: key,
                    existing: visibleBinding(for: key),
                    isHoldOverlay: isHoldOverlay,
                    onBind: { newBinding in
                        bindings = QuickLaunchBindings.assign(newBinding, to: key, in: QuickLaunchBindings.load())
                        save()
                        editingKey = nil
                    },
                    onUnbind: {
                        bindings.removeValue(forKey: key)
                        save()
                        editingKey = nil
                    },
                    onCancel: { editingKey = nil }
                )
            }
        }
    }

    private func keycapButton(for key: String, compact: Bool) -> some View {
        let _ = pluginRegistry.registeredPluginIDs
        let _ = pluginRegistry.disabledPluginIDs
        let _ = pluginRegistry.uninstalledPluginIDs
        return QuickLaunchKeycapButton(
            key: key,
            binding: visibleBinding(for: key),
            compact: compact,
            action: { editingKey = key }
        )
    }

    private func save() {
        if let data = try? JSONEncoder().encode(bindings) {
            UserDefaults.standard.set(data, forKey: QuickLaunchBindings.storageKey)
        }
        QuickLaunchBindings.register()
    }
}


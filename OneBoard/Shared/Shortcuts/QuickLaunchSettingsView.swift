import SwiftUI
import AppKit
import Carbon.HIToolbox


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
    @AppStorage(QuickLaunchBindings.storageKey) private var storedBindings: Data?
    @State private var bindings = QuickLaunchBindings.load()
    @State private var editingKey: String?
    @AppStorage(BindingsHoldKey.storageKey) private var holdKey = "⌥"
    @AppStorage(QuickLaunchModifierPreset.storageKey) private var modifierPresetRaw = QuickLaunchModifierPreset.option.rawValue
    @ObservedObject private var registration = QuickLaunchBindings.registration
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

            if !registration.inactive.isEmpty {
                HStack {
                    Label(L10n.format("以下快捷键未生效：%@", registration.inactive.map {
                        modifierPreset.symbol + $0
                    }.joined(separator: L10n.tr("、"))), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    Spacer()
                    Button(L10n.tr("重试")) { QuickLaunchBindings.register(forceScreenshotSync: true) }
                        .buttonStyle(SettingsActionStyle())
                }
                .font(.callout)
            }

            if isHoldOverlay {
                Text(L10n.tr("左键执行，右键修改或解除绑定，点击未绑定键位添加绑定"))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .center, spacing: 12) {
                    Label(L10n.tr("绑定窗口"), systemImage: "keyboard")
                        .font(.system(size: 13, weight: .medium))
                    HoldKeyRecorder(key: $holdKey)
                        .onChange(of: holdKey) { _, key in OptionHoldBindingsPanel.shared.setTrigger(key) }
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
        .onChange(of: storedBindings) { bindings = QuickLaunchBindings.load() }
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
                        unbind(key)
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
        let binding = visibleBinding(for: key)
        return QuickLaunchKeycapButton(key: key, binding: binding, compact: compact) {
            if isHoldOverlay, let binding {
                QuickLaunchBindings.run(binding)
            } else {
                editingKey = key
            }
        }
        .contextMenu {
            if isHoldOverlay && binding != nil {
                Button(L10n.tr("修改绑定")) { editingKey = key }
                Button(L10n.tr("解除绑定"), role: .destructive) { unbind(key) }
            }
        }
    }

    private func unbind(_ key: String) {
        bindings = QuickLaunchBindings.load()
        bindings.removeValue(forKey: key)
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(bindings) {
            storedBindings = data
        }
        QuickLaunchBindings.register()
    }
}


private struct HoldKeyRecorder: View {
    @Binding var key: String
    @State private var monitor: Any?

    @ObservedObject private var panel = OptionHoldBindingsPanel.shared

    var body: some View {
        let trigger = BindingsHoldKey(key)
        let mouse = trigger.mouseButton != nil
        let matched = monitor == nil && mouse && panel.mousePressed
        let recording = monitor != nil
        HStack(spacing: 8) {
            Button(action: start) {
                HStack(spacing: 6) {
                    Image(systemName: recording ? "keyboard" : (matched ? "checkmark.circle.fill" : "pencil"))
                    Text(recording ? L10n.tr("请按键盘按键或鼠标中键、侧键") :
                            (mouse ? trigger.displayName : L10n.format("长按「%@」1 秒", trigger.displayName)))
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(matched ? Color.white : SettingsPalette.accent)
                .padding(.horizontal, 10).frame(height: 30)
                .background(SettingsPalette.accent.opacity(matched ? 1 : 0.09), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SettingsPalette.accent.opacity(recording ? 0.6 : 0)))
                .animation(matched ? nil : .easeOut(duration: 0.35), value: matched)
            }.buttonStyle(.plain)
            if recording {
                Text(L10n.tr("Esc 取消")).font(.caption).foregroundStyle(.secondary)
            } else if mouse {
                Text(L10n.tr("轻按确认，长按 1 秒打开")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onDisappear { stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        panel.setRecording(false)
        self.monitor = nil
    }

    private func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .otherMouseDown, .leftMouseDown, .rightMouseDown]) { event in
            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                stop()
                return event
            }
            if event.type == .keyDown && event.keyCode == kVK_Escape {
                stop()
                return nil
            }
            guard let value = BindingsHoldKey.recordedID(event) else {
                return event.type == .flagsChanged ? event : nil
            }
            key = value
            OptionHoldBindingsPanel.shared.setTrigger(value)
            OptionHoldBindingsPanel.shared.shortcutTriggered()
            stop()
            return event.type == .flagsChanged ? event : nil
        }
        panel.setRecording(monitor != nil)
    }
}

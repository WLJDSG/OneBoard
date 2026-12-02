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

    var body: some View {
        VStack(spacing: 10) {
            Text(isHoldOverlay ? L10n.tr("按住 Option，点击键位即可绑定") : L10n.tr("点击键位配置快捷键"))
                .font(.headline)
            Text(isHoldOverlay ? L10n.tr("按下已绑定的键位执行，面板自动关闭。") : L10n.tr("按 Option ＋ 键位执行，按住 Option 1 秒查看。"))
                .font(.caption)
                .foregroundStyle(.secondary)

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
                    existing: bindings[key],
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
        QuickLaunchKeycapButton(
            key: key,
            binding: bindings[key],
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


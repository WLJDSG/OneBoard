import AppKit
import SwiftUI

@objc(RemoteDesktopPlugin)
public final class RemoteDesktopPlugin: NSObject, OneBoardNativePluginEntryPoint {
    @MainActor private lazy var launcher = RemoteDesktopLauncher()

    public required override init() { super.init() }

    @MainActor public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    @MainActor public func activate() { launcher.enable() }

    @MainActor public func deactivate() { launcher.disable() }

    @MainActor public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        guard slot == "settings.remoteDesktop" else { return nil }
        return NSHostingController(rootView: RemoteDesktopSettings(launcher: launcher))
    }
}

@MainActor
private struct RemoteDesktopSettings: View {
    @ObservedObject var launcher: RemoteDesktopLauncher
    @ObservedObject private var theme = PluginThemeObserver.shared

    var body: some View {
        let _ = theme.revision
        PluginSettingsForm {
            Section {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        introduction.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        open
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        introduction
                        open
                    }
                }
                if let message = launcher.error {
                    Label(PluginHostBridge.localize(message), systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section {
                item("display", "共享本机", "点「添加设备」，确认连接请求后按提示选屏。")
                item("keyboard", "控制桌面", "允许连接后可控制整个桌面。旧设备需在 Mac 上确认升级。")
            } header: {
                Text(PluginHostBridge.localize("共享权限"))
            }
        }
    }

    private var introduction: some View {
        HStack(spacing: 12) {
            Image(systemName: "display.2")
                .font(.title2.weight(.medium))
                .foregroundStyle(PluginPalette.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(PluginHostBridge.localize("远程桌面")).font(.headline)
                Text(PluginHostBridge.localize("连接另一台 Mac 或共享本机画面"))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var open: some View {
        Button(PluginHostBridge.localize(launcher.launching ? "正在打开…" : "打开远程桌面")) {
            launcher.open()
        }
        .buttonStyle(PluginActionStyle(prominent: true))
        .disabled(launcher.launching || !launcher.enabled)
        .fixedSize()
    }

    private func item(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).frame(width: 22).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(PluginHostBridge.localize(title)).font(.body.weight(.medium))
                Text(PluginHostBridge.localize(detail)).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

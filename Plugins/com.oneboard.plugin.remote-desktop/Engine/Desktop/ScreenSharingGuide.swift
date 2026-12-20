import AppKit
import SwiftUI

/// Manual fallback for a Mac on the same LAN. OneBoard never queries the
/// sharing service, handles its authentication, or infers an unlock result.
@MainActor
struct ScreenSharingGuide: View {
    @State private var hostname = ""
    @State private var opening = false
    @State private var settingsUnavailable = false
    @State private var message: String?

    /// Validate the literal address before URL parsing. A .local suffix
    /// restricts the requested name, but does not establish reachability.
    nonisolated static func validatedLocalHostname(_ raw: String) -> String? {
        let bytes = raw.utf8
        guard (7...69).contains(bytes.count), bytes.allSatisfy({ $0 < 128 }) else { return nil }
        let name = raw.lowercased()
        guard name.hasSuffix(".local") else { return nil }
        let label = name.utf8.dropLast(6)
        guard label.first != 45, label.last != 45,
              label.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 })
        else { return nil }
        return name
    }

    var body: some View {
        RemoteCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("在被控 Mac 开启系统共享").font(.system(size: 13.5, weight: .semibold))
                note("前往「系统设置 → 通用 → 共享」打开「屏幕共享」，记下底部的本地主机名。")
                Button("打开共享设置") {
                    guard let url = URL(string: "x-apple.systempreferences:com.apple.Sharing-Settings.extension") else {
                        settingsUnavailable = true
                        return
                    }
                    settingsUnavailable = !NSWorkspace.shared.open(url)
                }
                .buttonStyle(RemoteSecondaryButton())
                if settingsUnavailable {
                    note("无法打开共享设置，请按上述路径手动前往。")
                }
                Divider()
                Text("从同一网络的另一台 Mac 连接").font(.system(size: 13.5, weight: .semibold))
                note("登录和解锁需在系统「屏幕共享」窗口完成，仅支持 Mac 之间使用。")
                HStack(spacing: 10) {
                    TextField("本地主机名，如 Office-Mac.local", text: $hostname)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .accessibilityLabel("被控 Mac 的本地主机名")
                        .onChange(of: hostname) { _, _ in message = nil }
                    Button(opening ? "正在打开…" : "打开屏幕共享") { openClient() }
                        .buttonStyle(RemoteSecondaryButton())
                        .fixedSize()
                        .disabled(Self.validatedLocalHostname(hostname) == nil)
                }
                .disabled(opening)
                if !hostname.isEmpty, Self.validatedLocalHostname(hostname) == nil {
                    note("请输入以 .local 结尾的本地主机名，仅含英文字母、数字和连字符。")
                } else if let message {
                    note(message)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onDisappear { hostname = ""; message = nil }
    }

    private func note(_ value: String) -> some View {
        Text(verbatim: value)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func openClient() {
        guard !opening, let host = Self.validatedLocalHostname(hostname) else { return }
        var destination = URLComponents()
        destination.scheme = "vnc"
        destination.host = host
        guard let target = destination.url, target.host == host else { return }
        // Never pass a connection to an arbitrary default VNC handler.
        let app = URL(fileURLWithPath: "/System/Applications/Utilities/Screen Sharing.app", isDirectory: true)
        opening = true
        message = nil
        NSWorkspace.shared.open([target], withApplicationAt: app, configuration: .init()) { application, error in
            let handedOff = error == nil && application?.bundleIdentifier == "com.apple.ScreenSharing"
            DispatchQueue.main.async {
                opening = false
                guard Self.validatedLocalHostname(hostname) == host else { return }
                message = handedOff
                    ? "已请求打开「屏幕共享」，请在系统窗口完成连接和解锁。"
                    : "未能打开「屏幕共享」，请在「实用工具」中手动打开。"
            }
        }
    }
}

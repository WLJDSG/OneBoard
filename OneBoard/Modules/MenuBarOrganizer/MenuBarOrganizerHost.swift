import AppKit
import SwiftUI

/// 宿主只持有上游运行时；图标、缓存、布局、移动与点击全部由上游引擎处理。
@MainActor
public final class MenuBarOrganizerHost: ObservableObject {
    public static let shared = MenuBarOrganizerHost()
    @Published private(set) var enabled: Bool
    @Published private(set) var ready = false
    @Published private(set) var error = ""
    private let defaults: UserDefaults
    private var runtime: NSObject?
    private var controls: NSDictionary?
    private var startupTimer: Timer?
    static let preferenceKey = "menuBarOrganizer.preferences"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = Self.savedEnabled(in: defaults)
    }

    static func savedEnabled(in defaults: UserDefaults) -> Bool {
        guard let data = defaults.data(forKey: preferenceKey),
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return value["enabled"] as? Bool ?? false
    }

    public func configure(main: NSStatusItem, factory: NSObject) {
        controls = ["main": main, "factory": factory]
        if enabled { start() }
    }

    /// 在创建任何状态项之前调用，保证 AppKit 与上游读取同一组初始位置。
    public static func prepareForLaunch() {
        prepareControlItemPositions(in: .standard)
    }

    static func prepareControlItemPositions(in defaults: UserDefaults) {
        let adoptedKey = "menuBarOrganizer.thawNativePositionsAdopted"
        guard !defaults.bool(forKey: adoptedKey) else { return }
        let mainKey = "NSStatusItem Preferred Position OneBoard.Main"
        let dividerKey = "NSStatusItem Preferred Position OneBoard.MenuOrganizer.Divider"
        let main = defaults.object(forKey: mainKey) as? NSNumber
        let divider = defaults.object(forKey: dividerKey) as? NSNumber
        // 旧实现没有上游引擎的有效分隔项时，采用上游主入口 0、分隔项 1 的初始化规则。
        // 仅迁移这两个控制项，保留第三方图标相对顺序，并留存原始位置。
        if divider == nil || divider!.doubleValue <= (main?.doubleValue ?? 0) {
            var backup: [String: NSNumber] = [:]
            backup[mainKey] = main
            backup[dividerKey] = divider
            defaults.set(backup, forKey: "menuBarOrganizer.preThawControlPositions")
            defaults.set(0.0, forKey: mainKey)
            defaults.set(1.0, forKey: dividerKey)
        }
        defaults.set(true, forKey: adoptedKey)
        defaults.synchronize()
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        var saved: [String: Any] = [:]
        if let data = defaults.data(forKey: Self.preferenceKey),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { saved = object }
        saved["enabled"] = value
        if let data = try? JSONSerialization.data(withJSONObject: saved) { defaults.set(data, forKey: Self.preferenceKey) }
        if value { start() } else { stop() }
    }

    func start() {
        guard runtime == nil, let controls else { return }
        error = ""
        guard #available(macOS 26, *) else { error = "菜单栏管理需要 macOS 26 或更新版本。"; return }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else {
            error = "请开启辅助功能和屏幕录制权限后重试。"
            return
        }
        guard let url = Bundle.main.builtInPlugInsURL?.appendingPathComponent("Thaw.bundle"),
              let bundle = Bundle(url: url), bundle.load(),
              let type = bundle.principalClass as? NSObject.Type else {
            error = "菜单栏模块加载失败，请重新安装完整 OneBoard 安装包。"
            return
        }
        let instance = type.init()
        runtime = instance
        instance.perform(NSSelectorFromString("start:"), with: controls)
        startupTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, let runtime = self.runtime else { timer.invalidate(); return }
                if runtime.perform(NSSelectorFromString("status"))?.takeUnretainedValue() as? String == "ready" {
                    self.ready = true
                    timer.invalidate()
                    self.startupTimer = nil
                }
            }
        }
    }

    public func stop() {
        startupTimer?.invalidate()
        startupTimer = nil
        runtime?.perform(NSSelectorFromString("shutdown"))
        runtime = nil
        ready = false
    }

    func togglePanel() { runtime?.perform(NSSelectorFromString("toggle")) }
    var isInteracting: Bool {
        runtime?.perform(NSSelectorFromString("isInteracting"))?.takeUnretainedValue() as? NSNumber == true
    }
    func makeSettingsView() -> NSView {
        runtime?.perform(NSSelectorFromString("settingsView"))?.takeUnretainedValue() as? NSView ?? NSView()
    }
}

struct MenuBarOrganizerHostSettingsView: View {
    @ObservedObject private var model = MenuBarOrganizerHost.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsCard {
                HStack(spacing: 16) {
                    Toggle("启用菜单栏管理", isOn: Binding(get: { model.enabled }, set: model.setEnabled))
                        .toggleStyle(SettingsToggleStyle())
                    if model.ready {
                        Button("展开图标") { model.togglePanel() }
                            .buttonStyle(SettingsActionStyle())
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)
            if !model.error.isEmpty {
                HStack {
                    Text(model.error).font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    Button("重试") { model.start() }.buttonStyle(SettingsActionStyle())
                }.padding(.horizontal, InterfaceMetrics.pageInset)
            } else if model.enabled && !model.ready {
                ProgressView("正在启动菜单栏管理…")
                    .padding(.horizontal, InterfaceMetrics.pageInset)
            }
            if model.ready { MenuBarEngineSettingsContent(model: model) }
            else { Spacer() }
        }
        .padding(.top, 8)
        .tint(SettingsPalette.accent)
    }
}

private struct MenuBarEngineSettingsContent: NSViewRepresentable {
    let model: MenuBarOrganizerHost
    func makeNSView(context: Context) -> NSView { model.makeSettingsView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

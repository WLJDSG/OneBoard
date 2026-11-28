import AppKit
import OneBoardKit
import KeyboardShortcuts

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
for name in ["GRDB_GRDB", "KeyboardShortcuts_KeyboardShortcuts", "LaunchAtLogin_LaunchAtLogin"] {
    guard let url = Bundle.main.url(forResource: name, withExtension: "bundle"),
          let bundle = Bundle(url: url),
          bundle.bundleURL.resolvingSymlinksInPath().path.hasPrefix(Bundle.main.bundleURL.resolvingSymlinksInPath().path + "/")
    else { fputs("FAIL: missing or external resource \(name)\n", stderr); exit(4) }
    if name == "KeyboardShortcuts_KeyboardShortcuts" {
        guard bundle.localizedString(forKey: "record_shortcut", value: nil, table: nil) != "record_shortcut" else { exit(5) }
    }
    print("PASS: packaged resource \(bundle.bundleURL.path)")
}
DispatchQueue.main.async {
    // 实际初始化依赖本地化资源的原生控件，捕获打包后才暴露的 Bundle.module 崩溃。
    let recorder = KeyboardShortcuts.RecorderCocoa(for: .init("OneBoardSettingsSmoke"))
    guard let placeholder = recorder.placeholderString, !placeholder.isEmpty else { exit(3) }
    SettingsWindowManager.shared.show(selectedTab: .hotkeys)
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
        guard let window = app.windows.first(where: { $0.title == "OneBoard 设置" }), window.isVisible else { exit(1) }
        window.contentView?.layoutSubtreeIfNeeded()
        SettingsWindowManager.shared.show()
        guard window.isVisible else { exit(2) }
        print("PASS: cold settings open, layout and reopen")
        exit(0)
    }
}
app.run()

import Foundation
import Testing
@testable import OneBoardCore

@Suite("插件声明式设置页与 JS 配置协议")
@MainActor
struct PluginSettingsSchemaTests {
    @Test("manifest.json 解码 settingsPages 与 kind=theme")
    func manifestSettingsPagesDecoding() throws {
        let json = """
        {
          "id": "com.test.formatter",
          "name": "格式化器",
          "version": "1.0.0",
          "pluginApiVersion": 2,
          "kind": "js",
          "entry": "main.js",
          "permissions": ["clipboard.read"],
          "settingsPages": [
            {
              "id": "main",
              "title": "格式化器",
              "subtitle": "自动整理文本",
              "icon": "wand.and.stars",
              "iconColor": "teal",
              "group": "extensions",
              "fields": [
                { "id": "sec1", "kind": "section", "title": "基础" },
                { "id": "autoTrim", "kind": "toggle", "title": "自动去空格", "defaultValue": "true" },
                { "id": "prefix", "kind": "text", "title": "前缀", "placeholder": "OB-" },
                { "id": "maxLines", "kind": "number", "title": "最大行数", "defaultValue": "200", "minValue": 10, "maxValue": 1000, "step": 10 },
                { "id": "run", "kind": "button", "title": "测试", "placeholder": "运行" }
              ]
            }
          ]
        }
        """
        let manifest = try JSONDecoder().decode(OneBoardPluginManifest.self, from: Data(json.utf8))
        #expect(manifest.settingsPages?.count == 1)
        let page = try #require(manifest.settingsPages?.first)
        #expect(page.title == "格式化器")
        #expect(page.group == "extensions")
        #expect(page.fields?.count == 5)
        #expect(page.fields?[1].kind == .toggle)
        #expect(page.fields?[3].minValue == 10)

        let themeManifestJSON = """
        {
          "id": "com.test.theme-pack",
          "name": "主题包",
          "version": "1.0.0",
          "kind": "theme",
          "entry": "theme.json",
          "themeEntry": "theme.json"
        }
        """
        let themeManifest = try JSONDecoder().decode(OneBoardPluginManifest.self, from: Data(themeManifestJSON.utf8))
        #expect(themeManifest.kind == .theme)
        #expect(themeManifest.themeEntry == "theme.json")
    }

    @Test("JS 插件读取 oneboard.config、响应 onConfigChanged 与 onAction")
    func jsRuntimeConfigAndAction() async throws {
        let suiteName = "com.oneboard.tests.jsschema.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let manifest = OneBoardPluginManifest(
            id: "com.test.js.schema",
            name: "JS Schema Test",
            version: "1.0.0",
            kind: .js,
            entry: "main.js"
        )
        let runtime = JSPluginRuntime(manifest: manifest, userDefaults: defaults)
        let script = """
        var lastChanged = "";
        function onConfigChanged(key, value) {
            lastChanged = key + "=" + value;
            oneboard.kv.set("changed", lastChanged);
        }
        function onAction(actionID) {
            var prefix = oneboard.config.get("prefix") || "";
            return actionID + ":" + prefix + ":" + (oneboard.kv.get("changed") || "");
        }
        """
        try runtime.loadScript(script)

        let prefixKey = JSPluginRuntime.configPrefix(for: manifest.id) + "prefix"
        defaults.set("OB-", forKey: prefixKey)
        runtime.notifyConfigChanged(key: "prefix", value: "OB-")

        try await Task.sleep(for: .milliseconds(50))
        let result = try await runtime.invokeAction("testAction")
        #expect(result == "testAction:OB-:prefix=OB-")
    }
}

import Foundation
import Testing
@testable import OneBoardCore

@Suite("设置页侧边栏布局存储")
@MainActor
struct SettingsLayoutStoreTests {
    private func makeStore() -> (SettingsLayoutStore, UserDefaults, String) {
        let suiteName = "com.oneboard.tests.layout.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let store = SettingsLayoutStore(userDefaults: defaults, storageKey: "test.layout")
        return (store, defaults, suiteName)
    }

    private func sampleDescriptors() -> [SettingsPageDescriptor] {
        [
            SettingsPageDescriptor(id: "history", title: "历史记录", systemImage: "clock", defaultGroup: .dailyTools, isCoreLocked: false, source: .builtin("history")),
            SettingsPageDescriptor(id: "translation", title: "翻译与识图", systemImage: "character.bubble", defaultGroup: .dailyTools, isCoreLocked: false, source: .builtin("translation")),
            SettingsPageDescriptor(id: "appSettings", title: "通用", systemImage: "slider.horizontal.3", defaultGroup: .app, isCoreLocked: true, source: .builtin("appSettings")),
            SettingsPageDescriptor(id: "appearance", title: "外观与主题", systemImage: "paintbrush", defaultGroup: .app, isCoreLocked: true, source: .builtin("appearance")),
            SettingsPageDescriptor(id: "plugins", title: "插件", systemImage: "puzzlepiece", defaultGroup: .app, isCoreLocked: true, source: .builtin("plugins")),
        ]
    }

    @Test("默认分组与新插件自动追加至对应分组末尾")
    func defaultGroupingAndNewPluginAppending() {
        let (store, defaults, suiteName) = makeStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var descriptors = sampleDescriptors()
        let initial = store.resolvedGroups(from: descriptors, includeHidden: false)
        #expect(initial.map(\.id) == [.dailyTools, .app])
        #expect(initial[0].pages.map(\.id) == ["history", "translation"])
        #expect(initial[1].pages.map(\.id) == ["appSettings", "appearance", "plugins"])

        // 模拟新安装插件进入 extensions 分组
        descriptors.append(
            SettingsPageDescriptor(
                id: "plugin:com.test.ext:main",
                title: "测试扩展",
                systemImage: "wand.and.stars",
                defaultGroup: .extensions,
                isCoreLocked: false,
                source: .builtin("ext")
            )
        )
        let updated = store.resolvedGroups(from: descriptors, includeHidden: false)
        #expect(updated.map(\.id) == [.dailyTools, .extensions, .app])
        #expect(updated[1].pages.map(\.id) == ["plugin:com.test.ext:main"])
    }

    @Test("组内排序、跨组移动与持久化")
    func reorderAndCrossGroupMove() {
        let (store, defaults, suiteName) = makeStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let descriptors = sampleDescriptors()
        // 同组内：把 translation 移到 history 前面
        store.movePage("translation", toGroup: .dailyTools, before: "history", allDescriptors: descriptors)
        // 跨组：把 history 移到 app 分组 plugins 前面
        store.movePage("history", toGroup: .app, before: "plugins", allDescriptors: descriptors)

        let reloaded = SettingsLayoutStore(userDefaults: defaults, storageKey: "test.layout")
        let groups = reloaded.resolvedGroups(from: descriptors, includeHidden: false)
        #expect(groups[0].pages.map(\.id) == ["translation"])
        #expect(groups[1].pages.map(\.id) == ["appSettings", "appearance", "history", "plugins"])
    }

    @Test("核心页面不可隐藏且恢复默认可清零")
    func coreLockAndReset() {
        let (store, defaults, suiteName) = makeStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let descriptors = sampleDescriptors()
        store.setHidden(true, for: "appSettings", isCoreLocked: true)
        store.setHidden(true, for: "history", isCoreLocked: false)

        #expect(store.isHidden("appSettings") == false)
        #expect(store.isHidden("history") == true)
        #expect(store.hiddenCount(in: descriptors) == 1)

        let filtered = store.resolvedGroups(from: descriptors, includeHidden: false)
        #expect(filtered[0].pages.map(\.id) == ["translation"])

        store.resetToDefault()
        #expect(store.hiddenCount(in: descriptors) == 0)
        #expect(store.resolvedGroups(from: descriptors, includeHidden: false)[0].pages.map(\.id) == ["history", "translation"])
    }
}

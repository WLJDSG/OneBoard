import AppKit
import XCTest
@testable import OneBoardKit

final class WorkspaceNavigationTests: XCTestCase {
    @MainActor
    func testDailyToolsAreReachableAndMaintenanceIsSeparate() {
        let menu = MenuBarManager.shared.makeMainMenu()
        for title in ["剪贴板历史…", "日程…", "网关切换…", "设置…"] {
            let item = menu.items.first { $0.title == title }
            XCTAssertNotNil(item, title)
            XCTAssertNotNil(item?.action, title)
            XCTAssertTrue(item?.target === MenuBarManager.shared, title)
        }
        XCTAssertNil(menu.items.first { $0.title == "文件暂存区…" })
        XCTAssertNil(menu.items.first { $0.title == "彻底卸载并清理残留…" })
        let maintenance = menu.items.first { $0.title == "维护" }?.submenu
        XCTAssertEqual(maintenance?.items.count, 2)
        XCTAssertNotNil(maintenance?.items.last?.action)
    }

    @MainActor
    func testDesktopCreationIsAvailableWithoutFinderExtensionMenu() throws {
        let menu = MenuBarManager.shared.makeMainMenu()
        let desktop = try XCTUnwrap(menu.items.first { $0.title == "在桌面新建文件" }?.submenu)
        let enabled = UserDefaults(suiteName: Constants.appGroupIdentifier)?.stringArray(forKey: Constants.UserDefaultsKeys.enabledFileTypes) ?? ["txt", "docx", "xlsx"]
        XCTAssertEqual(desktop.items.compactMap { $0.representedObject as? String },
                       FinderFileKind.allCases.map(\.rawValue).filter { enabled.contains($0) })
        for item in desktop.items {
            XCTAssertNotNil(item.action)
            XCTAssertTrue(item.target === MenuBarManager.shared)
        }
    }

    @MainActor
    func testMenuOmitsRedundantPanelsAndGroupsDeveloperTools() throws {
        let defaults = UserDefaults.standard
        let key = Constants.UserDefaultsKeys.calendarShowInMenuBar
        let previous = defaults.object(forKey: key)
        defer { defaults.set(previous, forKey: key) }
        defaults.set(false, forKey: key)
        let menu = MenuBarManager.shared.makeMainMenu()
        for title in ["日历…", "截图…", "翻译…", "Mac 状态…"] {
            XCTAssertNil(menu.items.first { $0.title == title }, title)
        }
        XCTAssertNil(menu.items.first { $0.title == "AI 模型" })
        XCTAssertNil(menu.items.first { $0.title == "账号" })
        XCTAssertNil(menu.items.first { $0.title == "本机 IP 地址…" })
        let tools = try XCTUnwrap(menu.items.first { $0.title == "工具箱" })
        XCTAssertNil(tools.submenu)
        XCTAssertNotNil(tools.action)
        XCTAssertTrue(tools.target === MenuBarManager.shared)
        for title in ["在桌面新建文件", "维护"] {
            XCTAssertNotNil(menu.items.first { $0.title == title }?.image)
        }
    }

    func testPersistedSettingsDestinationsRemainValid() {
        XCTAssertEqual(SettingsTab(rawValue: "general"), .general)
        XCTAssertEqual(SettingsTab(rawValue: "recognition"), .recognition)
        XCTAssertEqual(SettingsTab(rawValue: "todo"), .todo)
        XCTAssertEqual(SettingsTab(rawValue: "schedule"), .schedule)
        XCTAssertNotEqual(SettingsTab.translation, .recognition)
        XCTAssertNotEqual(SettingsTab.files, .schedule)

        XCTAssertEqual(SettingsTab.resolve("general"), .history)
        XCTAssertEqual(SettingsTab.resolve("todo"), .schedule)
        XCTAssertEqual(SettingsTab.resolve("calendar"), .schedule)
        XCTAssertEqual(SettingsTab.resolve("screenshotHistory"), .history)
        XCTAssertEqual(SettingsTab.resolve("history"), .history)
        XCTAssertEqual(SettingsTab.resolve("folderPreview"), .authorization)
        XCTAssertEqual(SettingsTab.resolve("unknown"), .history)
        XCTAssertEqual(SettingsTab.history.title, "历史记录")
        XCTAssertEqual(SettingsTab.schedule.title, "日程")
    }

    func testMenuBarOrganizerTabRemoved() {
        XCTAssertNil(SettingsTab(rawValue: "menuBarOrganizer"))
    }
}

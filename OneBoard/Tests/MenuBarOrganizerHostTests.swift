import XCTest
@testable import OneBoardKit

final class MenuBarOrganizerHostTests: XCTestCase {
    @MainActor
    func testAdoptionPreservesLegacyLayoutAndOtherPreferences() throws {
        let domain = "OneBoard.OrganizerAdoptionTest." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let original: [String: Any] = ["enabled": true, "hiddenItemIDs": ["sogou", "wechat"],
                                       "itemOrder": ["wechat", "sogou"], "futureSetting": ["keep": 42]]
        defaults.set(try JSONSerialization.data(withJSONObject: original), forKey: MenuBarOrganizerHost.preferenceKey)
        defaults.set("unchanged", forKey: "unrelated")
        let organizer = MenuBarOrganizerHost(defaults: defaults)
        XCTAssertTrue(organizer.enabled)
        organizer.setEnabled(false)
        var expected = original
        expected["enabled"] = false
        let saved = try JSONSerialization.jsonObject(with: XCTUnwrap(defaults.data(forKey: MenuBarOrganizerHost.preferenceKey)))
        XCTAssertEqual(saved as? NSDictionary, expected as NSDictionary)
        XCTAssertEqual(defaults.string(forKey: "unrelated"), "unchanged")
        XCTAssertFalse(MenuBarOrganizerHost(defaults: defaults).enabled)
        organizer.setEnabled(true)
        XCTAssertTrue(MenuBarOrganizerHost(defaults: defaults).enabled)
    }
    @MainActor
    func testFirstAdoptionUsesNativeControlPositionsAndPreservesValidLayout() throws {
        let domain = "OneBoard.OrganizerPositionTest." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let mainKey = "NSStatusItem Preferred Position OneBoard.Main"
        let dividerKey = "NSStatusItem Preferred Position OneBoard.MenuOrganizer.Divider"
        defaults.set(253, forKey: mainKey)
        defaults.set(1, forKey: dividerKey)
        MenuBarOrganizerHost.prepareControlItemPositions(in: defaults)
        XCTAssertEqual(defaults.double(forKey: mainKey), 0)
        XCTAssertEqual(defaults.double(forKey: dividerKey), 1)
        XCTAssertEqual((defaults.dictionary(forKey: "menuBarOrganizer.preThawControlPositions")?[mainKey] as? NSNumber)?.intValue, 253)
        defaults.set(280, forKey: mainKey)
        let savedOrder = ["visible": ["com.oneboard.mac:OneBoard.Calendar", "com.oneboard.mac:OneBoard.Main", "com.apple.controlcenter:Bluetooth"]]
        defaults.set(savedOrder, forKey: "MenuBarItemManager.savedSectionOrder")
        defaults.set(600, forKey: dividerKey)
        MenuBarOrganizerHost.prepareControlItemPositions(in: defaults)
        XCTAssertEqual(defaults.double(forKey: dividerKey), 600)
        XCTAssertEqual(defaults.double(forKey: mainKey), 280)
        XCTAssertEqual(defaults.dictionary(forKey: "MenuBarItemManager.savedSectionOrder") as? [String: [String]], savedOrder)
        defaults.removeObject(forKey: "menuBarOrganizer.thawNativePositionsAdopted")
        MenuBarOrganizerHost.prepareControlItemPositions(in: defaults)
        XCTAssertEqual(defaults.double(forKey: dividerKey), 600)
    }

}

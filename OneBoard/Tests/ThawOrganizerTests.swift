import XCTest
@testable import OneBoardKit

final class ThawOrganizerTests: XCTestCase {
    @MainActor
    func testAdoptionPreservesLegacyLayoutAndOtherPreferences() throws {
        let domain = "OneBoard.ThawAdoptionTest." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let original: [String: Any] = ["enabled": true, "hiddenItemIDs": ["sogou", "wechat"],
                                       "itemOrder": ["wechat", "sogou"], "futureSetting": ["keep": 42]]
        defaults.set(try JSONSerialization.data(withJSONObject: original), forKey: ThawOrganizer.preferenceKey)
        defaults.set("unchanged", forKey: "unrelated")
        let organizer = ThawOrganizer(defaults: defaults)
        XCTAssertTrue(organizer.enabled)
        organizer.setEnabled(false)
        var expected = original
        expected["enabled"] = false
        let saved = try JSONSerialization.jsonObject(with: XCTUnwrap(defaults.data(forKey: ThawOrganizer.preferenceKey)))
        XCTAssertEqual(saved as? NSDictionary, expected as NSDictionary)
        XCTAssertEqual(defaults.string(forKey: "unrelated"), "unchanged")
        XCTAssertFalse(ThawOrganizer(defaults: defaults).enabled)
        organizer.setEnabled(true)
        XCTAssertTrue(ThawOrganizer(defaults: defaults).enabled)
    }
    @MainActor
    func testFirstAdoptionUsesNativeControlPositionsAndPreservesValidLayout() throws {
        let domain = "OneBoard.ThawPositionTest." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let mainKey = "NSStatusItem Preferred Position OneBoard.Main"
        let dividerKey = "NSStatusItem Preferred Position OneBoard.MenuOrganizer.Divider"
        defaults.set(253, forKey: mainKey)
        defaults.set(1, forKey: dividerKey)
        ThawOrganizer.prepareControlItemPositions(in: defaults)
        XCTAssertEqual(defaults.double(forKey: mainKey), 0)
        XCTAssertEqual(defaults.double(forKey: dividerKey), 1)
        XCTAssertEqual((defaults.dictionary(forKey: "menuBarOrganizer.preThawControlPositions")?[mainKey] as? NSNumber)?.intValue, 253)
        defaults.set(600, forKey: dividerKey)
        ThawOrganizer.prepareControlItemPositions(in: defaults)
        XCTAssertEqual(defaults.double(forKey: dividerKey), 600)
        defaults.removeObject(forKey: "menuBarOrganizer.thawNativePositionsAdopted")
        ThawOrganizer.prepareControlItemPositions(in: defaults)
        XCTAssertEqual(defaults.double(forKey: dividerKey), 600)
    }

}

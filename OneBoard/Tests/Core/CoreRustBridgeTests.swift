import Foundation
import OneBoardCore
import XCTest

final class CoreRustBridgeTests: XCTestCase {
    func testBridgeRoundtripsWhenDylibIsAvailable() throws {
        let bridge = CoreRustBridge()
        guard bridge.isAvailable else {
            throw XCTSkip("liboneboard_ffi.dylib not built in current environment")
        }

        XCTAssertEqual(try bridge.abiVersion(), 1)
        XCTAssertEqual(try bridge.pluginApiVersion(), 2)

        let formatted = try bridge.formatJSON(#"{"z":1.000,"a":[1,2]}"#, compact: false)
        XCTAssertTrue(formatted.contains("\"z\": 1.000"))

        let unescapedJSON = try bridge.formatJSON(#""{\"a\":1,\"b\":2}""#, compact: true)
        XCTAssertEqual(unescapedJSON, #"{"a":1,"b":2}"#)

        let formattedXML = try bridge.formatXML(#"<root><a>1</a></root>"#, compact: false)
        XCTAssertTrue(formattedXML.contains("  <a>1</a>"))

        let unescapedXML = try bridge.formatXML("&lt;root&gt;&lt;x&gt;ok&lt;/x&gt;&lt;/root&gt;", compact: true)
        XCTAssertEqual(unescapedXML, "<root><x>ok</x></root>")

        let redacted = try bridge.redactPrivacyText("手机 13812345678 邮箱 dev@oneboard.app")
        XCTAssertTrue(redacted.output.contains("138****5678"))
        XCTAssertTrue(redacted.output.contains("d***@oneboard.app"))
        XCTAssertGreaterThanOrEqual(redacted.hitCount, 2)

        let table = try bridge.toMarkdownTable("k,v\na,1")
        XCTAssertEqual(table, "| k | v |\n| --- | --- |\n| a | 1 |")

        let score = try bridge.scoreSearch(query: "screen", candidate: "screenshot")
        XCTAssertGreaterThanOrEqual(score, 800)

        let payload = Data(#"{"theme":"dark","version":1}"#.utf8)
        let encrypted = try bridge.encryptObbackup(payload, passphrase: "OneBoard#Phase1")
        XCTAssertEqual(try bridge.decryptObbackup(encrypted, passphrase: "OneBoard#Phase1"), payload)
    }
}

import AppKit
import XCTest
@testable import OneBoardKit

@MainActor
final class ScreenshotHistoryTests: XCTestCase {
    private func makeTestImage(size: CGSize = CGSize(width: 120, height: 80), color: NSColor = .systemBlue) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        color.setFill()
        NSRect(origin: .zero, size: size).fill()
        image.unlockFocus()
        return image
    }

    func testPersistedAnnotationLayerCodableRoundTrip() throws {
        let original = AnnotationLayer(
            tool: .callout,
            rect: CGRect(x: 20, y: 80, width: 140, height: 34),
            color: NSColor(deviceRed: 0.9, green: 0.2, blue: 0.1, alpha: 1.0),
            text: "确认返回字段",
            numberValue: nil,
            fontSize: 18,
            lineWidth: 3,
            startPoint: CGPoint(x: 10, y: 12),
            endPoint: CGPoint(x: 50, y: 60),
            calloutRect: CGRect(x: 10, y: 10, width: 120, height: 40)
        )

        let persisted = original.persisted()
        let data = try JSONEncoder().encode(persisted)
        let decoded = try JSONDecoder().decode(PersistedAnnotationLayer.self, from: data)
        let restored = decoded.toAnnotationLayer()

        XCTAssertEqual(restored.id, original.id)
        XCTAssertEqual(restored.tool, .callout)
        XCTAssertEqual(restored.rect, original.rect)
        XCTAssertEqual(restored.text, "确认返回字段")
        XCTAssertEqual(restored.fontSize, 18)
        XCTAssertEqual(restored.lineWidth, 3)
        XCTAssertEqual(restored.calloutRect, original.calloutRect)
        let rgb = restored.color.usingColorSpace(.deviceRGB)
        XCTAssertNotNil(rgb)
        XCTAssertEqual(rgb?.redComponent ?? 0, 0.9, accuracy: 0.01)
    }

    func testScreenshotHistoryStoreSaveReloadUpdatePruneAndDelete() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ob-history-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ScreenshotHistoryStore(rootDirectory: tempDir, maxCount: 2, observeDistributedChanges: false)
        let img = makeTestImage()
        let layer = AnnotationLayer(tool: .rectangle, rect: CGRect(x: 10, y: 10, width: 40, height: 30), color: .systemRed, lineWidth: 3)

        let now = Date()
        let r1 = store.save(
            baseImage: img,
            renderedImage: img,
            displaySize: CGSize(width: 120, height: 80),
            layers: [layer],
            isLongScreenshot: false,
            sourceAction: "复制",
            now: now.addingTimeInterval(-300)
        )
        XCTAssertNotNil(r1)
        XCTAssertEqual(store.records.count, 1)
        XCTAssertNotNil(store.baseImage(for: r1!))

        // Update existing record
        let updated = store.save(
            existingID: r1?.id,
            baseImage: img,
            renderedImage: img,
            displaySize: CGSize(width: 120, height: 80),
            layers: [layer, layer],
            isLongScreenshot: false,
            sourceAction: "保存",
            now: now.addingTimeInterval(-200)
        )
        XCTAssertEqual(updated?.id, r1?.id)
        XCTAssertEqual(store.records.first?.layers.count, 2)

        // Add two more to trigger maxCount=2 pruning
        _ = store.save(baseImage: img, renderedImage: img, displaySize: CGSize(width: 120, height: 80), layers: [], isLongScreenshot: true, sourceAction: "复制", now: now.addingTimeInterval(-100))
        _ = store.save(baseImage: img, renderedImage: img, displaySize: CGSize(width: 120, height: 80), layers: [], isLongScreenshot: false, sourceAction: "贴图", now: now.addingTimeInterval(-50))

        XCTAssertEqual(store.records.count, 2)
        XCTAssertEqual(store.records.first?.sourceAction, "贴图")

        if let firstID = store.records.first?.id {
            store.delete(id: firstID)
            XCTAssertEqual(store.records.count, 1)
        }
        store.clearAll()
        XCTAssertTrue(store.records.isEmpty)
    }

    func testAnnotationServiceClearWithUndoAndApplyStyleToAll() {
        let service = AnnotationService()
        service.selectedColor = .systemBlue
        service.lineWidth = 2
        service.addRectangle(CGRect(x: 10, y: 10, width: 50, height: 50))
        service.addArrow(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 80, y: 80))
        XCTAssertEqual(service.layers.count, 2)

        service.selectedColor = .systemGreen
        service.lineWidth = 6
        service.applyCurrentStyleToAllLayers()
        XCTAssertTrue(service.layers.allSatisfy { $0.lineWidth == 6 && $0.color == .systemGreen })

        service.clearAllWithUndo()
        XCTAssertTrue(service.layers.isEmpty)
        XCTAssertTrue(service.canUndo)

        service.undo()
        XCTAssertEqual(service.layers.count, 2)
    }

    func testGeminiAccountDualQuotaGroupingSummary() {
        let buckets = [
            AntigravityQuotaBucket(id: "g5", groupName: "Gemini Models", windowName: "5 小时", window: "5h", remainingPercent: 40, resetAt: nil, detail: nil),
            AntigravityQuotaBucket(id: "gw", groupName: "Gemini Models", windowName: "每周", window: "weekly", remainingPercent: 13, resetAt: nil, detail: nil),
            AntigravityQuotaBucket(id: "c5", groupName: "Claude and GPT models", windowName: "5 小时", window: "5h", remainingPercent: 0, resetAt: nil, detail: nil),
            AntigravityQuotaBucket(id: "cw", groupName: "Claude and GPT models", windowName: "每周", window: "weekly", remainingPercent: 0, resetAt: nil, detail: nil),
        ]
        let snapshot = GeminiAccountStatusSnapshot(buckets: [], tierID: nil, tierName: nil, projectID: nil, fetchedAt: Date(), antigravityBuckets: buckets)
        let profile = GeminiAccountProfile(title: "Gemini", email: "", status: snapshot)

        let groups = profile.quotaGroupsSummary
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].fiveHour, 40)
        XCTAssertEqual(groups[0].weekly, 13)
        XCTAssertEqual(groups[1].fiveHour, 0)
        XCTAssertEqual(groups[1].weekly, 0)
        XCTAssertTrue(profile.menuBarSummaryTitle.contains("40%"))
        XCTAssertTrue(profile.menuBarSummaryTitle.contains("0%"))
    }
}

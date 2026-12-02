import AppKit
import XCTest
@testable import OneBoardKit

@MainActor
final class Batch5FeatureTests: XCTestCase {
    func testScreenshotHistoryStoreAppendsRecordingAndDecodesLegacyJSON() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneBoardBatch5Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = ScreenshotHistoryStore(rootDirectory: tempRoot, observeDistributedChanges: false)
        let videoURL = tempRoot.appendingPathComponent("demo.mp4")
        try Data("mp4".utf8).write(to: videoURL)
        let thumb = NSImage(size: NSSize(width: 120, height: 80))
        thumb.lockFocus()
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 120, height: 80).fill()
        thumb.unlockFocus()

        let record = store.appendRecording(
            videoURL: videoURL,
            thumbnailImage: thumb,
            durationSeconds: 24.4,
            pixelWidth: 1280,
            pixelHeight: 720
        )

        XCTAssertNotNil(record)
        XCTAssertEqual(record?.isRecording, true)
        XCTAssertEqual(record?.formattedDuration, "00:24")
        let savedVideoURL = try XCTUnwrap(store.videoURL(for: record!))
        XCTAssertEqual(savedVideoURL.lastPathComponent, "recording.mp4")
        XCTAssertEqual(try Data(contentsOf: savedVideoURL), Data("mp4".utf8))

        // 验证旧版不含 mediaType 的 JSON 仍默认解码为 .screenshot
        let legacyJSON = """
        {
          "id": "\(UUID().uuidString)",
          "createdAt": "2026-11-28T10:00:00Z",
          "updatedAt": "2026-11-28T10:00:00Z",
          "pixelWidth": 800,
          "pixelHeight": 600,
          "displayWidth": 400,
          "displayHeight": 300,
          "isLongScreenshot": false,
          "sourceAction": "截图",
          "layers": []
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let legacy = try decoder.decode(ScreenshotHistoryRecord.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacy.mediaType, .screenshot)
        XCTAssertFalse(legacy.isRecording)
    }

    func testTopClipboardOrganicHangingMetricsAreBoundedAndNonUniform() {
        var lengths: Set<CGFloat> = []
        for i in 0..<8 {
            let m = TopAcrylicClipboardView.organicHangingMetrics(seed: "item-\(i)-sample")
            XCTAssertGreaterThanOrEqual(m.cordLength, 10)
            XCTAssertLessThanOrEqual(m.cordLength, 44)
            XCTAssertGreaterThanOrEqual(m.tiltDegrees, -1.4)
            XCTAssertLessThanOrEqual(m.tiltDegrees, 1.4)
            lengths.insert(m.cordLength)
        }
        XCTAssertGreaterThan(lengths.count, 3)
        XCTAssertEqual(
            TopAcrylicClipboardView.organicHangingMetrics(seed: "same-seed").cordLength,
            TopAcrylicClipboardView.organicHangingMetrics(seed: "same-seed").cordLength
        )
    }

    func testDynamicIslandContextPriorityAndPomodoroTimer() {
        XCTAssertEqual(DynamicIslandStateStore.resolveContextMode(isRecording: true, hasActiveMedia: true), .recording)
        XCTAssertEqual(DynamicIslandStateStore.resolveContextMode(isRecording: false, hasActiveMedia: true), .media)
        XCTAssertEqual(DynamicIslandStateStore.resolveContextMode(isRecording: false, hasActiveMedia: false), .idle)

        let island = DynamicIslandStateStore.shared
        island.selectPreset(15)
        XCTAssertEqual(island.presetMinutes, 15)
        XCTAssertEqual(island.remainingSeconds, 15 * 60)
        XCTAssertFalse(island.isPomodoroRunning)

        island.togglePomodoro()
        XCTAssertTrue(island.isPomodoroRunning)
        island.tickOneSecond()
        XCTAssertEqual(island.remainingSeconds, 15 * 60 - 1)

        island.resetPomodoro()
        XCTAssertFalse(island.isPomodoroRunning)
        XCTAssertEqual(island.remainingSeconds, 15 * 60)
    }

    func testMigrateScreenRecordingDefaultBindsRWhenUnoccupied() {
        let suiteName = "com.oneboard.tests.batch5.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        QuickLaunchBindings.migrateScreenRecordingDefault(defaults: defaults)
        let loaded = QuickLaunchBindings.load(defaults: defaults)
        XCTAssertEqual(loaded["R"]?.target, "screenRecording")
    }
}

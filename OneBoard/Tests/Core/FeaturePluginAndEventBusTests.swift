import XCTest
@testable import OneBoardCore
@testable import OneBoardKit

final class FeaturePluginAndEventBusTests: XCTestCase {
    func testDomainEventBusPublishSubscribeAndUnsubscribe() {
        let bus = DomainEventBus()
        var received: [String] = []
        let lock = NSLock()

        let token = bus.subscribe(ClipboardEntryCapturedEvent.self) { event in
            lock.lock()
            received.append(event.text)
            lock.unlock()
        }

        bus.publish(ClipboardEntryCapturedEvent(text: "hello", sourceAppBundleID: "com.apple.TextEdit", createdAt: Date()))
        XCTAssertEqual(received, ["hello"])

        bus.unsubscribe(token)
        bus.publish(ClipboardEntryCapturedEvent(text: "world", sourceAppBundleID: nil, createdAt: Date()))
        XCTAssertEqual(received, ["hello"])
    }

    @MainActor
    func testFeaturePluginRegistryRegistersOnceAndTracksSubscriptions() {
        let bus = DomainEventBus()
        let registry = FeaturePluginRegistry(eventBus: bus)

        final class Counter: @unchecked Sendable {
            var count = 0
        }
        let counter = Counter()

        enum SamplePlugin: OneBoardFeaturePlugin {
            static let pluginID = "com.oneboard.test.sample"
            static let displayName = "Sample"
            @MainActor static func configure(registry: FeaturePluginRegistry) {}
        }

        registry.register([SamplePlugin.self, SamplePlugin.self])
        XCTAssertEqual(registry.registeredPluginIDs, ["com.oneboard.test.sample"])

        registry.subscribe(ClipboardImageOCRCompletedEvent.self) { _ in
            counter.count += 1
        }
        bus.publish(ClipboardImageOCRCompletedEvent(ocrText: "abc", sourceAppBundleID: nil))
        XCTAssertEqual(counter.count, 1)

        registry.resetForTesting()
        XCTAssertTrue(registry.registeredPluginIDs.isEmpty)
        bus.publish(ClipboardImageOCRCompletedEvent(ocrText: "def", sourceAppBundleID: nil))
        XCTAssertEqual(counter.count, 1)
    }

    func testScreenshotSelectionStateMachineTransitions() {
        var phase: ScreenshotOverlayFlowPhase = .idle

        phase = ScreenshotSelectionStateMachine.reduce(phase, event: .beginDrag(at: CGPoint(x: 10, y: 10)))
        phase = ScreenshotSelectionStateMachine.reduce(phase, event: .updateDrag(to: CGPoint(x: 15, y: 15)))
        phase = ScreenshotSelectionStateMachine.reduce(phase, event: .endDrag(minSide: 24))
        XCTAssertEqual(phase, .idle)

        phase = ScreenshotSelectionStateMachine.reduce(phase, event: .beginDrag(at: CGPoint(x: 10, y: 10)))
        phase = ScreenshotSelectionStateMachine.reduce(phase, event: .updateDrag(to: CGPoint(x: 110, y: 90)))
        phase = ScreenshotSelectionStateMachine.reduce(phase, event: .endDrag(minSide: 24))
        XCTAssertEqual(phase, .selected(rect: CGRect(x: 10, y: 10, width: 100, height: 80)))

        phase = ScreenshotSelectionStateMachine.reduce(phase, event: .enterAnnotation)
        XCTAssertEqual(phase, .annotating(rect: CGRect(x: 10, y: 10, width: 100, height: 80)))

        phase = ScreenshotSelectionStateMachine.reduce(phase, event: .complete(action: .copy))
        XCTAssertEqual(phase, .finished(rect: CGRect(x: 10, y: 10, width: 100, height: 80), action: .copy))

        // 终态不再响应取消
        phase = ScreenshotSelectionStateMachine.reduce(phase, event: .cancel)
        XCTAssertEqual(phase, .finished(rect: CGRect(x: 10, y: 10, width: 100, height: 80), action: .copy))
    }
}

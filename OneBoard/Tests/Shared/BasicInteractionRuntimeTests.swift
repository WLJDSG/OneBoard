import AppKit
import XCTest
import OneBoardCore
@testable import OneBoardKit

final class BasicInteractionRuntimeTests: XCTestCase {
    func testScreenshotSettingsAcceptOnlyOwnedDestinations() throws {
        for (id, expected) in [("history", SettingsTab.screenshotHistory), ("screenshotHistory", .screenshotHistory),
                               ("recognition", .translation), ("translation", .translation)] {
            let line = try XCTUnwrap(InteractionRuntimeMessage(command: "settings", settingsTab: id).line())
            let decoded = try JSONDecoder().decode(InteractionRuntimeMessage.self, from: line)
            XCTAssertEqual(decoded.screenshotSettingsDestination, expected)
        }
        XCTAssertEqual(InteractionRuntimeMessage(command: "settings").screenshotSettingsDestination, .history)
        for id in ["gateway", "aiAccounts", "plugin:other:settings", "unknown", ""] {
            XCTAssertNil(InteractionRuntimeMessage(command: "settings", settingsTab: id).screenshotSettingsDestination)
        }
        XCTAssertNil(InteractionRuntimeMessage(command: "keys", settingsTab: "translation").screenshotSettingsDestination)
    }

    func testGuidePipeCarriesOnlyCountsAndReset() throws {
        let id = OneBoardPluginID.fileStaging
        let action = "updateStepGuideStatus"
        for payload in [#"{"count":3,"extra":"private"}"#, "{}"] {
            let guide = try XCTUnwrap(StepGuideStatus.parse(pluginID: id, action: action, payload: payload))
            let data = try XCTUnwrap(InteractionRuntimeMessage(command: "stepGuideStatus", guide: guide).line())
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("private"))
            let decoded = try JSONDecoder().decode(InteractionRuntimeMessage.self, from: data)
            XCTAssertEqual(try XCTUnwrap(decoded.guide).count, payload == "{}" ? nil : 3)
        }
        XCTAssertNil(StepGuideStatus.parse(pluginID: id, action: action, payload: #"{"count":-1}"#))
        XCTAssertNil(StepGuideStatus.parse(pluginID: id, action: "openShelf", payload: "{}"))
        XCTAssertNil(StepGuideStatus.parse(pluginID: OneBoardPluginID.clipboard, action: action, payload: "{}"))
    }

    func testConfigurationMessageIsAStandaloneLineAndPreservesSettings() throws {
        let line = try XCTUnwrap(InteractionRuntimeMessage(command: "keys", screenshotKeys: ["A"], screenshotModifiers: 2048, aiHubEnabled: true).line())
        XCTAssertEqual(line.last, 10)
        let message = try JSONDecoder().decode(InteractionRuntimeMessage.self, from: line.dropLast())
        XCTAssertEqual(message.screenshotKeys, ["A"])
        XCTAssertEqual(message.screenshotModifiers, 2048)
        XCTAssertEqual(message.command, "keys")
        XCTAssertEqual(message.aiHubEnabled, true)
        let legacy = try JSONDecoder().decode(InteractionRuntimeMessage.self, from: Data(#"{"command":"keys"}"#.utf8))
        XCTAssertNil(legacy.aiHubEnabled)
    }

    @MainActor func testRuntimeRespondsWhileHostMainThreadIsBlockedAndExitsOnEOF() throws {
        let executable = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/debug/OneBoard")
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = executable
        process.arguments = ["--interaction-runtime", "screenshot"]
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        let ready = DispatchSemaphore(value: 0), pong = DispatchSemaphore(value: 0), exited = DispatchSemaphore(value: 0)
        let probe = RuntimeProbe()
        process.terminationHandler = { _ in exited.signal() }
        try process.run()
        defer { try? input.fileHandleForWriting.close(); if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .userInitiated).async {
            var buffer = Data()
            while true {
                let bytes = output.fileHandleForReading.availableData
                guard !bytes.isEmpty else { break }
                buffer.append(bytes)
                while let newline = buffer.firstIndex(of: 10) {
                    let line = String(decoding: buffer[..<newline], as: UTF8.self)
                    buffer.removeSubrange(...newline)
                    guard line.hasPrefix(InteractionRuntimePipe.outputPrefix),
                          let message = try? JSONDecoder().decode(InteractionRuntimeMessage.self,
                            from: Data(line.dropFirst(InteractionRuntimePipe.outputPrefix.count).utf8)) else { continue }
                    if message.command == "ready" { ready.signal() }
                    if message.command == "pong" { probe.received(); pong.signal() }
                }
            }
        }
        XCTAssertEqual(ready.wait(timeout: .now() + 5), .success)
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.1) {
            probe.sent()
            try? input.fileHandleForWriting.write(contentsOf: InteractionRuntimeMessage(command: "ping").line()!)
        }
        // Deliberately block the host UI loop, rather than asynchronously yielding it.
        Thread.sleep(forTimeInterval: 0.7)
        XCTAssertEqual(pong.wait(timeout: .now()), .success, "主应用忙碌时基础功能进程仍须处理输入")
        XCTAssertLessThan(probe.latency, 0.2)
        try input.fileHandleForWriting.close()
        XCTAssertEqual(exited.wait(timeout: .now() + 3), .success, "宿主退出关闭管道后不能遗留基础功能进程")
    }

    @MainActor func testScreenshotRuntimeHotkeyRegistrationDoesNotMutateUserDefaults() {
        let key = "KeyboardShortcuts_basicScreenshot.A"
        let previousValue = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer {
            QuickLaunchBindings.registerScreenshotRuntime(keys: [])
            if let previousValue {
                UserDefaults.standard.set(previousValue, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        QuickLaunchBindings.registerScreenshotRuntime(keys: ["A"]) {}
        XCTAssertNil(UserDefaults.standard.object(forKey: key))

        QuickLaunchBindings.registerScreenshotRuntime(keys: [])
        XCTAssertNil(UserDefaults.standard.object(forKey: key))
    }
}

private final class RuntimeProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var start = 0.0
    private var elapsed = Double.infinity
    func sent() { lock.lock(); defer { lock.unlock() }; start = ProcessInfo.processInfo.systemUptime }
    func received() { lock.lock(); defer { lock.unlock() }; elapsed = ProcessInfo.processInfo.systemUptime - start }
    var latency: Double { lock.lock(); defer { lock.unlock() }; return elapsed }
}

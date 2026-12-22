// T11. Built only by test_mcp_recording.py. Draw an opaque source behind the real
// region selector and disable the installed plugin through its normal registry.
import AppKit
import OneBoardCore
@testable import OneBoardKit

@main
enum RecordingProbe {
    static func emit(_ event: String) {
        print("RECORD " + event)
        fflush(stdout)
    }

    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run() }
            catch { emit("FAIL fixture"); exit(2) }
            exit(0)
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath()
        let files = FileManager.default
        guard home.lastPathComponent == "home-test",
              home.deletingLastPathComponent().lastPathComponent.hasPrefix("mcp-live-"),
              home.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == ".build-work",
              files.currentDirectoryPath == home.path,
              files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path
                == home.appendingPathComponent("Library/Application Support").path,
              Bundle.main.bundleURL.path == home.appendingPathComponent("RecordCheck.app").path,
              let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session["CGSSessionScreenIsLocked"] as? Bool != true,
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              CGPreflightScreenCaptureAccess(), NSScreen.screens.count == 1,
              let screen = NSScreen.screens.first, screen.frame.origin == .zero
        else { emit("FAIL environment"); exit(3) }

        let base = NSRect(x: floor(screen.frame.midX - 450), y: floor(screen.frame.midY - 320),
                          width: 900, height: 640)
        guard screen.visibleFrame.contains(base) else { emit("FAIL display"); exit(4) }
        let store = InstalledPluginStore.shared
        let registry = FeaturePluginRegistry.shared
        let id = OneBoardPluginID.screenshot
        store.bootstrapOnly(pluginIDs: [id])
        guard registry.isActive(id), store.isInstalled(id) else { emit("FAIL plugin"); exit(5) }
        // Cover the entire display even if the selector snaps to a window.
        let source = RecordingShield(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        source.setFrame(screen.frame, display: true)
        source.title = "Recording fixture"
        source.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) - 2)
        source.isOpaque = true
        source.hasShadow = false
        source.isReleasedWhenClosed = false
        source.backgroundColor = .systemTeal
        source.contentView?.wantsLayer = true
        source.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        try await Task.sleep(for: .milliseconds(350))
        guard source.isVisible else { emit("FAIL hidden"); exit(6) }
        guard source.frame == screen.frame else { emit("FAIL frame"); exit(6) }
        guard source.occlusionState.contains(.visible) else { emit("FAIL covered"); exit(6) }
        let animation = Task { @MainActor in
            for frame in 0..<900 {
                guard !Task.isCancelled else { return }
                guard source.isVisible, source.frame == screen.frame, NSScreen.screens.count == 1,
                      source.screen == screen, source.occlusionState.contains(.visible)
                else { break }
                let color = NSColor(srgbRed: frame / 6 % 2 == 0 ? 0.08 : 0.95, green: 0.51,
                                    blue: frame / 6 % 2 == 0 ? 0.89 : 0.15, alpha: 1)
                source.contentView?.layer?.backgroundColor = color.cgColor
                try? await Task.sleep(for: .milliseconds(50))
            }
            _ = registry.disable(id)
            emit("FAIL source")
            exit(6)
        }
        defer {
            animation.cancel()
            if registry.isActive(id) { _ = registry.disable(id) }
            store.shutdownAllHelpers()
            source.close()
        }
        emit("READY \(source.windowNumber) \(Int(screen.backingScaleFactor))")
        for try await token in FileHandle.standardInput.bytes.lines {
            switch token {
            case "start":
                guard registry.isActive(id),
                      store.performAction(forPluginID: id, action: "startScreenRecording") != nil
                else { emit("FAIL start"); return }
                emit("select")
            case "disable":
                guard registry.disable(id), !registry.isActive(id),
                      store.performAction(forPluginID: id, action: "startScreenRecording") == nil
                else { emit("FAIL disable"); return }
                emit("disabled")
            case "check":
                let panels = NSApp.windows.filter {
                    $0 != source && $0.isVisible && $0.frame.width > 70 && $0.frame.height > 40
                }
                guard panels.isEmpty, !registry.isActive(id) else { emit("FAIL panels"); return }
                emit("closed")
            case "enable":
                guard registry.enable(id), registry.isActive(id) else { emit("FAIL enable"); return }
                emit("enabled")
            case "exit": emit("done"); return
            default: emit("FAIL command"); return
            }
        }
        // The controller also closes stdin on an interrupted interaction. Allow the
        // writer to finish moving its own movie into this disposable history.
        if registry.isActive(id) {
            _ = registry.disable(id)
            try? await Task.sleep(for: .seconds(3))
        }
    }
}

private final class RecordingShield: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

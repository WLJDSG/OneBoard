import AppKit
import Foundation

/// 统一协调居中命令面板、全屏启动台、触控板四指/五指捏合与系统 `⌘Space` 替代监听。
@MainActor
final class LauncherCoordinator: ObservableObject {
    static let shared = LauncherCoordinator()

    private let appIndex = InstalledAppIndex.shared
    private let store = LauncherStore.shared
    private var started = false

    private init() {}

    var isCommandPaletteEnabled: Bool {
        LauncherDefaultsKeys.isFeatureEnabled(LauncherDefaultsKeys.commandPaletteEnabled)
    }

    var isLaunchpadEnabled: Bool {
        LauncherDefaultsKeys.isFeatureEnabled(LauncherDefaultsKeys.launchpadEnabled)
    }

    func startIfNeeded() {
        guard !started else { return }
        started = true
        appIndex.prewarm()
        applyPreferences()
    }

    func applyPreferences() {
        let defaults = UserDefaults.standard
        if isLaunchpadEnabled && defaults.bool(forKey: LauncherDefaultsKeys.pinchEnabled) {
            TrackpadPinchMonitor.shared.start(
                onPinchIn: { [weak self] in self?.openLaunchpad() },
                onPinchOut: { [weak self] in self?.closeLaunchpad() },
                onPinchChanged: { ratio, velocity in
                    LaunchpadWindowController.shared.handleInteractivePinchChanged(ratio: ratio, velocity: velocity)
                },
                onPinchEnded: { ratio, velocity in
                    LaunchpadWindowController.shared.handleInteractivePinchEnded(ratio: ratio, velocity: velocity)
                }
            )
        } else {
            TrackpadPinchMonitor.shared.stop()
            if !isLaunchpadEnabled {
                LaunchpadWindowController.shared.hide()
            }
        }

        if isCommandPaletteEnabled && defaults.bool(forKey: LauncherDefaultsKeys.replaceSpotlight) {
            SpotlightOverrideMonitor.shared.start { [weak self] in
                self?.toggleCommandPalette()
            }
        } else {
            SpotlightOverrideMonitor.shared.stop()
            if !isCommandPaletteEnabled {
                CommandPaletteWindowController.shared.hide()
            }
        }
    }

    func toggleCommandPalette() {
        guard isCommandPaletteEnabled else { return }
        LaunchpadWindowController.shared.hide()
        CommandPaletteWindowController.shared.toggle()
    }

    func openCommandPalette() {
        guard isCommandPaletteEnabled else { return }
        LaunchpadWindowController.shared.hide()
        CommandPaletteWindowController.shared.show()
    }

    func toggleLaunchpad() {
        guard isLaunchpadEnabled else { return }
        appIndex.refreshIfStale()
        CommandPaletteWindowController.shared.hide()
        LaunchpadWindowController.shared.toggle()
    }

    func openLaunchpad() {
        guard isLaunchpadEnabled else { return }
        appIndex.refreshIfStale()
        CommandPaletteWindowController.shared.hide()
        LaunchpadWindowController.shared.show()
    }

    func closeLaunchpad() {
        LaunchpadWindowController.shared.hide()
    }

    func switchPaletteToLaunchpad() {
        guard isLaunchpadEnabled else { return }
        appIndex.refreshIfStale()
        CommandPaletteWindowController.shared.hide()
        LaunchpadWindowController.shared.show()
    }

    func reloadFromSync() {
        _ = try? store.restoreLayoutFromCloudIfAvailable()
        LaunchpadViewModel.shared.reloadLayout()
        applyPreferences()
    }

    func stop() {
        started = false
        TrackpadPinchMonitor.shared.stop()
        SpotlightOverrideMonitor.shared.stop()
        LaunchpadWindowController.shared.hide()
        CommandPaletteWindowController.shared.hide()
    }
}

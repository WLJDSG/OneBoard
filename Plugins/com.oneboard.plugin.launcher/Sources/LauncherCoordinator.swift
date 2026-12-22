import AppKit
import Foundation

/// 统一协调居中命令面板、全屏启动台、触控板四指/五指捏合与系统 `⌘Space` 替代监听。
@MainActor
final class LauncherCoordinator: ObservableObject {
    static let shared = LauncherCoordinator()

    private let appIndex = InstalledAppIndex.shared
    private let store = LauncherStore.shared
    private var started = false
    private var pinchWarmup: Timer?
    private var pinch = DesktopPinch()
    private let desktop = DesktopReveal()

    // 等应用索引及启动期的主线程工作结束，手势先到时复用已有窗口。
    private func schedulePinchWarmup() {
        guard pinchWarmup == nil, TrackpadPinchMonitor.shared.isMonitoring else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pinchWarmup = nil
                guard self.started, self.isLaunchpadEnabled, TrackpadPinchMonitor.shared.isMonitoring,
                      NSScreen.main != nil else { return }
                LaunchpadWindowController.shared.prepareHiddenWindow()
            }
        }
        timer.tolerance = 0.3
        pinchWarmup = timer
    }

    private func stopPinch() {
        pinchWarmup?.invalidate()
        pinchWarmup = nil
        pinch = DesktopPinch()
        desktop.reset()
        TrackpadPinchMonitor.shared.stop()
        LaunchpadWindowController.releaseIfLoaded()
    }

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
            pinch = DesktopPinch()
            TrackpadPinchMonitor.shared.start(
                onPinchIn: { [weak self] in self?.openLaunchpad() },
                onPinchOut: { [weak self] in self?.closeLaunchpad() },
                onPinchChanged: { [weak self] fingers, ratio, velocity in
                    guard let self, self.started, TrackpadPinchMonitor.shared.isMonitoring else { return }
                    let controller = LaunchpadWindowController.shared
                    let reveal = self.desktop
                    let route = self.pinch.update(fingers: fingers, ratio: ratio, launchpad: controller.isVisible,
                                                  scene: reveal.scene())
                    if route == .launchpad {
                        controller.handleInteractivePinchChanged(ratio: ratio, velocity: velocity)
                    }
                },
                onPinchEnded: { [weak self] ratio, velocity in
                    guard let self, self.started, TrackpadPinchMonitor.shared.isMonitoring else { return }
                    switch self.pinch.finish(ratio: ratio) {
                    case .launchpad:
                        LaunchpadWindowController.shared.handleInteractivePinchEnded(ratio: ratio, velocity: velocity)
                    case .reveal, .restore:
                        guard !LaunchpadWindowController.shared.isVisible else { return }
                        self.desktop.setShowing(ratio > 1)
                    case .ignore: break
                    }
                }
            )
            schedulePinchWarmup()
        } else {
            if !isLaunchpadEnabled {
                LaunchpadWindowController.hideIfLoaded()
            }
            stopPinch()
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
        CommandPaletteWindowController.shared.hide()
        LaunchpadWindowController.shared.toggle()
    }

    func openLaunchpad() {
        guard isLaunchpadEnabled else { return }
        CommandPaletteWindowController.shared.hide()
        LaunchpadWindowController.shared.show()
    }

    func closeLaunchpad() {
        LaunchpadWindowController.shared.hide()
    }

    func switchPaletteToLaunchpad() {
        guard isLaunchpadEnabled else { return }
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
        SpotlightOverrideMonitor.shared.stop()
        LaunchpadWindowController.hideIfLoaded()
        stopPinch()
        CommandPaletteWindowController.shared.hide()
    }
}

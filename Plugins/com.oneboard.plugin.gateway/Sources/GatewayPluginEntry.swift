import AppKit
import Foundation
import SwiftUI

/// 网关插件浮窗管理器（在插件内部自托管，零宿主菜单栏视图依赖）。
@MainActor
final class GatewaySwitcherPanelController {
    static let shared = GatewaySwitcherPanelController()

    private var panel: PluginFloatingPanel?
    private var deactivateObserver: NSObjectProtocol?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var previousExternalApplication: NSRunningApplication?

    func toggle() {
        if let panel, panel.isVisible {
            close(restoreFocus: true)
        } else {
            show()
        }
    }

    func show() {
        if let panel, panel.isVisible {
            PluginAuxiliaryWindowFocus.beginPresentation(window: panel, role: .transientPopover, activateApp: true)
            return
        }

        previousExternalApplication = PluginAuxiliaryWindowFocus.capturePreviousExternalApplication()

        let size = GatewaySwitcherPanelLayout.size(for: GatewayViewModel.shared.profiles.count)
        let floatingPanel = PluginFloatingPanel.makeFloating(size: size, rootView: GatewaySwitcherPanelView())
        floatingPanel.positionAtTopRight()
        panel = floatingPanel
        PluginAuxiliaryWindowFocus.registerWindow(
            floatingPanel,
            role: .transientPopover,
            windowID: "GatewaySwitcherPanel",
            dismissHandler: { [weak self] in
                guard !GatewayViewModel.shared.isSwitching else { return }
                self?.close(restoreFocus: false)
            }
        )
        PluginAuxiliaryWindowFocus.beginPresentation(window: floatingPanel, role: .transientPopover, activateApp: true)

        deactivateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard !GatewayViewModel.shared.isSwitching else { return }
                self?.close(restoreFocus: false)
            }
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, let panel = self.panel, panel.isVisible else { return }
            guard !GatewayViewModel.shared.isSwitching else { return }
            if !NSPointInRect(NSEvent.mouseLocation, panel.frame) {
                self.close(restoreFocus: false)
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible else { return event }
            guard !GatewayViewModel.shared.isSwitching else { return event }
            if event.window !== panel,
               event.window?.level != .popUpMenu,
               !NSPointInRect(NSEvent.mouseLocation, panel.frame) {
                self.close(restoreFocus: false)
            }
            return event
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, event.window === panel, event.keyCode == 53 else { return event }
            guard !GatewayViewModel.shared.isSwitching else { return event }
            if let inputClient = panel.firstResponder as? NSTextInputClient, inputClient.hasMarkedText() {
                return event
            }
            self.close(restoreFocus: true)
            return nil
        }
    }

    func close(restoreFocus: Bool = false) {
        let previous = previousExternalApplication
        previousExternalApplication = nil
        let old = panel
        panel = nil
        old?.close()
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMonitor = nil
        }
        if let monitor = localMouseMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseMonitor = nil
        }
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
        if let observer = deactivateObserver {
            NotificationCenter.default.removeObserver(observer)
            deactivateObserver = nil
        }
        if let old {
            PluginAuxiliaryWindowFocus.endPresentation(window: old, restoreFocus: restoreFocus, previous: previous)
            PluginAuxiliaryWindowFocus.unregisterWindow(old)
        }
    }
}

/// 网关原生 `.bundle` 插件入口（由宿主 `NativeBundlePluginRuntime` 动态加载）。
@MainActor
@objc(OneBoardGatewayPluginEntry)
public final class OneBoardGatewayPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    public override init() {
        super.init()
    }

    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    public func activate() {
        _ = GatewayProfileStore.shared.initializeDefaultsIfNeeded()
        GatewayViewModel.shared.loadProfiles()
        PluginHostBridge.log(level: "info", "Gateway native plugin activated")
    }

    public func deactivate() {
        GatewaySwitcherPanelController.shared.close()
        GatewayViewModel.shared.stopPolling()
        PluginHostBridge.log(level: "info", "Gateway native plugin deactivated")
    }

    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        guard slot == "settings.gateway" else { return nil }
        return makePluginSettingsHostingController(GatewaySettingsView(), fullHeight: true)
    }

    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        switch action {
        case "toggle":
            GatewaySwitcherPanelController.shared.toggle()
            return "{\"ok\":true}"
        case "show":
            GatewaySwitcherPanelController.shared.show()
            return "{\"ok\":true}"
        case "close":
            GatewaySwitcherPanelController.shared.close()
            return "{\"ok\":true}"
        case "activeProfileTitle":
            let title = GatewayViewModel.shared.activeProfile?.title ?? ""
            return encodeJSON(["title": title])
        case "listProfiles":
            let activeID = GatewayViewModel.shared.activeProfile?.id
            let items: [[String: Any]] = GatewayViewModel.shared.profiles.map { profile in
                [
                    "id": profile.id.uuidString,
                    "title": profile.title,
                    "gateway": profile.gateway,
                    "isActive": profile.id == activeID,
                ]
            }
            return encodeJSON(["profiles": items])
        case "switchProfile":
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let idString = obj["id"] as? String,
                  let uuid = UUID(uuidString: idString),
                  let profile = GatewayViewModel.shared.profiles.first(where: { $0.id == uuid }) else {
                return "{\"ok\":false}"
            }
            GatewayViewModel.shared.switchGateway(to: profile)
            return "{\"ok\":true}"
        case "helperStatus":
            let installed = GatewayService().isHelperInstalled()
            return encodeJSON(["installed": installed])
        case "installHelper":
            do {
                let vm = GatewayViewModel.shared
                let ips = vm.profiles.map(\.gateway).filter { !$0.isEmpty } + vm.profiles.flatMap(\.dnsServers)
                try GatewayService().installHelper(allowedIPs: ips)
                vm.refreshHelperStatus()
                return "{\"ok\":true}"
            } catch {
                return encodeJSON(["ok": false, "error": error.localizedDescription])
            }
        case "installHelperAsync":
            let requestID = parseRequestID(from: payloadJSON) ?? UUID().uuidString
            let vm = GatewayViewModel.shared
            let ips = vm.profiles.map(\.gateway).filter { !$0.isEmpty } + vm.profiles.flatMap(\.dnsServers)
            Task.detached(priority: .userInitiated) {
                var ok = true
                var errorMessage = ""
                do {
                    try GatewayService().installHelper(allowedIPs: ips)
                } catch {
                    ok = false
                    errorMessage = error.localizedDescription
                }
                await MainActor.run {
                    GatewayViewModel.shared.refreshHelperStatus()
                    NotificationCenter.default.post(
                        name: Notification.Name("OneBoardGatewayHelperOperationDidFinish"),
                        object: nil,
                        userInfo: [
                            "requestID": requestID,
                            "ok": ok,
                            "error": errorMessage
                        ]
                    )
                }
            }
            return encodeJSON(["ok": true, "async": true, "requestID": requestID])
        case "uninstallHelper":
            do {
                try OneBoardGatewayHelper().uninstall()
                GatewayViewModel.shared.refreshHelperStatus()
                return "{\"ok\":true}"
            } catch {
                return encodeJSON(["ok": false, "error": error.localizedDescription])
            }
        case "uninstallHelperAsync":
            let requestID = parseRequestID(from: payloadJSON) ?? UUID().uuidString
            Task.detached(priority: .userInitiated) {
                var ok = true
                var errorMessage = ""
                do {
                    try OneBoardGatewayHelper().uninstall()
                } catch {
                    ok = false
                    errorMessage = error.localizedDescription
                }
                await MainActor.run {
                    GatewayViewModel.shared.refreshHelperStatus()
                    NotificationCenter.default.post(
                        name: Notification.Name("OneBoardGatewayHelperOperationDidFinish"),
                        object: nil,
                        userInfo: [
                            "requestID": requestID,
                            "ok": ok,
                            "error": errorMessage
                        ]
                    )
                }
            }
            return encodeJSON(["ok": true, "async": true, "requestID": requestID])
        case "refreshHelperStatus":
            GatewayViewModel.shared.refreshHelperStatus()
            return "{\"ok\":true}"
        default:
            return nil
        }
    }

    private func parseRequestID(from payloadJSON: String?) -> String? {
        guard let payloadJSON,
              let data = payloadJSON.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let requestID = obj["requestID"] as? String,
              !requestID.isEmpty else {
            return nil
        }
        return requestID
    }

    private func encodeJSON(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

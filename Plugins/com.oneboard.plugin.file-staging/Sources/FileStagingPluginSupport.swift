import AppKit
import Foundation
import OSLog
import SwiftUI

enum ProcessRunner {
    static func run(
        executablePath: String,
        arguments: [String] = [],
        environment: [String: String]? = nil,
        currentDirectoryURL: URL? = nil,
        timeout: TimeInterval = 10
    ) -> PluginProcessResult {
        #if ONEBOARD_MAC_APP_STORE
        return PluginProcessResult(exitCode: 126, stdoutData: Data(), stderrData: Data())
        #else
        if environment == nil && currentDirectoryURL == nil {
            return PluginProcessRunner.run(executablePath: executablePath, arguments: arguments, timeout: timeout)
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = arguments
        if let environment { proc.environment = environment }
        if let currentDirectoryURL { proc.currentDirectoryURL = currentDirectoryURL }
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        do { try proc.run() } catch {
            return PluginProcessResult(exitCode: -1, stdoutData: Data(), stderrData: Data(error.localizedDescription.utf8))
        }
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            proc.terminate()
            _ = sem.wait(timeout: .now() + 1)
            return PluginProcessResult(exitCode: -1, stdoutData: Data(), stderrData: Data("timeout".utf8))
        }
        let out = (try? outPipe.fileHandleForReading.readToEnd()) ?? Data()
        let err = (try? errPipe.fileHandleForReading.readToEnd()) ?? Data()
        return PluginProcessResult(exitCode: proc.terminationStatus, stdoutData: out, stderrData: err)
        #endif
    }
}
typealias SettingsPalette = PluginPalette
typealias FeaturePalette = PluginPalette
typealias SettingsActionStyle = PluginActionStyle

enum AppStoragePaths {
    static var stagedOutputsDir: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport.appendingPathComponent("OneBoard/staged-outputs", isDirectory: true)
    }
}

extension PluginProcessResult {
    var timedOut: Bool { exitCode == -1 }
    var stdoutString: String { String(data: stdoutData, encoding: .utf8) ?? "" }
    var stderrString: String { String(data: stderrData, encoding: .utf8) ?? "" }
}

enum L10n {
    static func tr(_ key: String) -> String {
        PluginHostBridge.localize(key)
    }

    static func format(_ key: String, _ args: CVarArg...) -> String {
        let template = PluginHostBridge.localize(key)
        return String(format: template, arguments: args)
    }
}

enum AppLogger {
    static let shared = Logger(subsystem: "com.oneboard.plugin.file-staging", category: "shared")
    static let fileStaging = Logger(subsystem: "com.oneboard.plugin.file-staging", category: "fileStaging")
}

enum Constants {
    enum NotificationNames {
        static let shakeGestureDetected = "com.oneboard.shakeGestureDetected"
    }

    enum UserDefaultsKeys {
        static let notchShelfEnabled = "notchShelfEnabled"
        static let dragToStageEnabled = "dragToStageEnabled"
        static let fileStagingAutoCleanup = "fileStagingAutoCleanup"
        static let lanDropDefaultPort = "lanDropDefaultPort"
    }
}

struct PermissionManager {
    static let shared = PermissionManager()

    func handleFileAccessError(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && (nsError.code == NSFileReadNoPermissionError || nsError.code == 257) {
            AppLogger.fileStaging.warning("[FileStaging] 文件访问权限不足: \(error.localizedDescription)")
        }
    }
}

struct AcrylicVisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    var state: NSVisualEffectView.State = .active

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

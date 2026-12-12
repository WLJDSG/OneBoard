import AppKit
import Combine
import Foundation
import SwiftUI

/// 文件索引范围下拉选项（由宿主注入，避免视图模块直接依赖 ScreenMemory）。
public struct LocalIntelligenceScopeOption: Identifiable, Hashable, Sendable {
    public var id: String { rawValue }
    public let rawValue: String
    public let displayName: String

    public init(rawValue: String, displayName: String) {
        self.rawValue = rawValue
        self.displayName = displayName
    }
}

/// 已安装应用条目（供黑名单应用选择器展示）。
public struct LocalIntelligenceAppEntry: Identifiable, Hashable, Sendable {
    public var id: String { bundleID }
    public let bundleID: String
    public let localizedName: String
    public let englishName: String
    public let appURL: URL

    public init(bundleID: String, localizedName: String, englishName: String, appURL: URL) {
        self.bundleID = bundleID
        self.localizedName = localizedName
        self.englishName = englishName
        self.appURL = appURL
    }
}

/// 本地知识库设置视图与宿主（ScreenMemory / IdleScheduler / InstalledAppIndex / WebArchive）的解耦桥接层。
/// 由 `OneBoardKit` 在应用启动阶段注入真实实现，`OneBoardLocalIntelligence` 本身不反向依赖 `OneBoardKit`。
@MainActor
public final class LocalIntelligenceHostBridge: ObservableObject {
    public static let shared = LocalIntelligenceHostBridge()

    private init() {}

    // MARK: - 宿主状态与窗口动作

    public var isMemoryCaptureEnabled: @MainActor () -> Bool = { false }
    public var setMemoryCaptureEnabled: @MainActor (Bool) -> Void = { _ in }
    public var isIdleOrganizeEnabled: @MainActor () -> Bool = { false }
    public var setIdleOrganizeEnabled: @MainActor (Bool) -> Void = { _ in }

    public var makeIndexStatusView: @MainActor () -> AnyView = { AnyView(EmptyView()) }
    public var openKnowledgeBase: @MainActor () -> Void = {}
    public var openRecallWindow: @MainActor () -> Void = {}

    // MARK: - 持久化键名与范围选项

    public var fileIndexEnabledDefaultsKey: String = "screenMemoryFileIndexEnabled"
    public var fileIndexScopeModeDefaultsKey: String = "screenMemoryFileIndexScopeMode"
    public var defaultFileIndexScopeRawValue: String = "full_home"
    public var customFileIndexScopeRawValue: String = "custom"
    public var fileIndexScopeOptions: [LocalIntelligenceScopeOption] = []
    public var clipboardMemoryEnabledDefaultsKey: String = "screenMemoryClipboardMemoryEnabled"
    public var blacklistDefaultsKey: String = "screenMemory.blacklistBundleIDs"

    // MARK: - 文件与网络目录管理

    public var getCustomDirectories: @MainActor () -> [URL] = { [] }
    public var setCustomDirectories: @MainActor ([URL]) -> Void = { _ in }
    public var getNetworkDirectories: @MainActor () -> [URL] = { [] }
    public var setNetworkDirectories: @MainActor ([URL]) -> Void = { _ in }
    public var mountedNetworkVolumes: @MainActor () -> [URL] = { [] }
    public var isNetworkDirectoryOnline: @Sendable (URL) -> Bool = { _ in false }
    public var triggerIncrementalScan: @MainActor ([URL], Int) -> Void = { _, _ in }
    public var setWebArchiveDirectory: @MainActor (URL) -> Void = { _ in }

    // MARK: - 已安装应用索引

    public var installedApps: @MainActor () -> [LocalIntelligenceAppEntry] = { [] }
    public var refreshInstalledAppsIfStale: @MainActor () -> Void = {}
    public var appIcon: @MainActor (URL) -> NSImage = { NSWorkspace.shared.icon(forFile: $0.path) }

    /// 供宿主在被观测对象变更时通知设置视图刷新。
    public func notifyStateChanged() {
        objectWillChange.send()
    }
}

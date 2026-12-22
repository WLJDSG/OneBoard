import Foundation
import OneBoardMCPTransport
@testable import OneBoardCore
@testable import OneBoardKit

private final class Permissions: SystemPermissionProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var screen = true
    private var opened = [OneBoardPermissionKind]()
    var guides = [OneBoardPermissionKind]()
    var hasAccessibilityPermission: Bool { false }
    var hasScreenRecordingPermission: Bool { lock.withLock { screen } }
    var hasCalendarPermission: Bool { false }
    var hasRemindersPermission: Bool { false }
    var settings: [OneBoardPermissionKind] { lock.withLock { opened } }
    func hasNotificationPermission() async -> Bool { false }
    func showPermissionGuide(for kind: OneBoardPermissionKind) { guides.append(kind) }
    func openPrivacySetting(for kind: OneBoardPermissionKind) { lock.withLock { opened.append(kind) } }
    func resetAuthorization(for kind: OneBoardPermissionKind) throws {
        if kind == .screenRecording { lock.withLock { screen = false } }
    }
}
private final class Login: LaunchAtLoginProviding {
    var denied = true
    private var value = false
    var isEnabled: Bool {
        get { value }
        set { if !denied { value = newValue } }
    }
}
private struct Denied: SensitiveOperationAuthorizing {
    func authorize(reason: String) async throws { throw Failure("DENIED") }
}
private final class Helper: GatewayHelperStatusProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var value = true
    func isHelperInstalled() -> Bool { lock.withLock { value } }
    func installHelper() throws { lock.withLock { value = true } }
    func uninstallHelper() throws { lock.withLock { value = false } }
}
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func hit() { lock.withLock { value += 1 } }
    var count: Int { lock.withLock { value } }
}

@MainActor private func eventually(_ test: @MainActor () -> Bool) async throws {
    for _ in 0..<200 {
        if test() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    throw Failure("TIMEOUT")
}

@MainActor func exerciseServices(_ c: Checks) async throws {
    let path = c.home.appendingPathComponent("instance.lock")
    let singleton = await Task.detached {
        guard let first = SingleInstanceLock.acquire(lockURL: path) else { return false }
        let denied = SingleInstanceLock.acquire(lockURL: path) == nil
        first.release()
        let next = SingleInstanceLock.acquire(lockURL: path)
        next?.release()
        return denied && next != nil
    }.value
    try c.require(singleton, "single_instance")
    let bus = DomainEventBus()
    let counter = Counter()
    let id = "dev.fixture.consumer"
    let registry = FeaturePluginRegistry(eventBus: bus, userDefaults: UserDefaults(suiteName: UUID().uuidString)!)
    registry.registerDescriptor(.init(id: id, displayName: "Consumer"), onEnable: {
        registry.subscribe(for: id, ClipboardImageOCRCompletedEvent.self) { _ in counter.hit() }
    })
    for n in 1...3 {
        registry.enable(id)
        registry.startEnabledPlugins()
        registry.startEnabledPlugins()
        let sample = ClipboardImageOCRCompletedEvent(ocrText: "fixture", sourceAppBundleID: nil)
        bus.publish(sample)
        try c.require(counter.count == n, "event_once")
        registry.disable(id)
        bus.publish(sample)
        try c.require(counter.count == n, "unsubscribe")
    }
    registry.unload(id)

    let permissions = Permissions()
    let login = Login()
    let helper = Helper()
    let model = SystemCapabilityViewModel(permissions: permissions, gatewayHelper: helper, uninstallerHelper: Helper(),
        launchAtLogin: login, authorizer: Denied(), confirmsDisablePermission: { _ in true })
    try await eventually { model.gatewayHelperInstalled }
    try c.require(model.screenRecordingGranted && !model.calendarGranted, "permission_initial")
    model.setScreenRecordingEnabled(false)
    try await eventually { permissions.settings == [.screenRecording] }
    try c.require(!model.screenRecordingGranted && !permissions.hasScreenRecordingPermission, "permission_revoked")
    model.setCalendarEnabled(true)
    try await eventually { permissions.guides.contains(.calendar) }
    model.setRemindersEnabled(true)
    try await eventually { permissions.guides.contains(.reminders) }
    try c.require(!model.calendarGranted && !model.remindersGranted, "access_denied")
    model.setLaunchAtLoginEnabled(true)
    try c.require(!model.launchAtLoginEnabled && model.statusMessage != nil, "login_rejected")
    login.denied = false
    model.setLaunchAtLoginEnabled(true)
    try c.require(model.launchAtLoginEnabled && login.isEnabled, "login_readback")
    model.setGatewayHelperEnabled(false)
    try await eventually { model.gatewayHelperOperation == nil }
    try c.require(helper.isHelperInstalled() && model.errorMessage != nil, "helper_protected")

    let resources = ResourceManager()
    try c.require(resources.cache.set(Data([42]), forKey: "a"), "cache_small")
    let over = Data(count: ResourceManager.BoundedCacheManager.maxSingleObjectBytes + 1)
    try c.require(!resources.cache.set(over, forKey: "b"), "cache_limit")
    resources.memory.reportPressure(.warning)
    try c.require(resources.cache.count == 0 && resources.cache.currentBytes == 0, "memory_pressure")
    let pool = ResourceManager.BoundedTaskScheduler(capacity: 2)
    try c.require(pool.tryEnqueue(taskId: "a") && pool.tryEnqueue(taskId: "b") && !pool.tryEnqueue(taskId: "c"), "queue_limit")
    try c.require(pool.dequeue() == "a" && pool.dequeue() == "b" && pool.pendingCount == 0 && pool.totalDropped == 1, "queue_drained")
    let power = ResourceManager.PowerManager()
    try c.require(power.recommendedBackgroundIntervalSeconds(baseSeconds: 10, lowPowerOverride: true) >
                  power.recommendedBackgroundIntervalSeconds(baseSeconds: 10, lowPowerOverride: false), "low_power")
    let processes = ResourceManager.EngineProcessManager()
    let now = Date(timeIntervalSince1970: 43)
    processes.register(engineId: "fixture", pid: 0, idleTimeoutSeconds: 20, now: now)
    try c.require(processes.collectIdleExpired(now: now).isEmpty && processes.activeCount == 1, "engine_busy")
    try c.require(processes.collectIdleExpired(now: now.addingTimeInterval(21)).first?.engineId == "fixture" && processes.activeCount == 0, "idle_exit")
}

private final class ReleaseFeed: GitHubReleaseClientProtocol, @unchecked Sendable {
    var versions = ["1.0.0"]
    var offline = false
    func fetchReleases(bypassCache: Bool) async throws -> [UpdateRelease] {
        if offline { throw URLError(.notConnectedToInternet) }
        let sample = URL(string: "https://fixture.invalid/OneBoard.dmg")!
        return versions.map { version in
            UpdateRelease(tagName: "v" + version, version: AppVersion(parsing: version)!, title: "Sample",
                notes: "Sample", publishedAt: .distantPast, releasePageURL: sample,
                dmgAsset: UpdateAsset(name: "OneBoard.dmg", size: 512, downloadURL: sample), sha256Asset: nil)
        }
    }
}

private final class RejectedInstaller: AppUpdateInstalling {
    var cancelled = false
    var delayed: (@Sendable (UpdateInstallStage) -> Void)?
    func install(release: UpdateRelease, onStage: @escaping @Sendable (UpdateInstallStage) -> Void) async throws {
        delayed = onStage
        if cancelled {
            try await Task.sleep(for: .milliseconds(200))
            throw AppUpdateInstallError.downloadCancelled
        }
        throw AppUpdateInstallError.checksumMismatch
    }
    func cancelCurrentDownload() { cancelled = true }
}

@MainActor func exerciseUpdates(_ c: Checks) async throws {
    let now = Date(timeIntervalSince1970: 1_772_000_000)
    let source = ReleaseFeed()
    let fake = RejectedInstaller()
    let prefs = UserDefaults(suiteName: UUID().uuidString)!
    let version = AppVersion(major: 1, minor: 0, patch: 1)
    var prompts = 0
    let updates = AppUpdateCoordinator(client: source, installer: fake, defaults: prefs,
        currentVersion: version, now: { now }, onPromptUpdate: { _ in prompts += 1 })
    await updates.checkForUpdates(manual: true)
    try c.require(updates.state == .upToDate(version) && prompts == 0, "no_downgrade")
    try c.require(!updates.shouldPerformAutoCheck(at: now.addingTimeInterval(3600)) &&
                  updates.shouldPerformAutoCheck(at: now.addingTimeInterval(21600)), "update_budget")
    source.versions = ["1.0.12", "1.0.3", "1.0.1"]
    await updates.checkForUpdates(manual: false)
    try c.require(updates.incrementalReleases.map(\.version.rawString) == ["1.0.12", "1.0.3"] && prompts == 1, "update_order")
    updates.skipAvailableVersion()
    await updates.checkForUpdates(manual: false)
    try c.require(prompts == 1, "skip_version")
    let before = updates.state
    source.offline = true
    await updates.checkForUpdates(manual: false)
    try c.require(updates.state == before && !updates.state.isBusy, "update_offline")
    source.offline = false
    await updates.checkForUpdates(manual: true)
    try c.require(prompts == 2, "update_manual")
    let checksum = String(repeating: "A1", count: 32)
    try c.require(AppUpdateInstaller.parseSHA256Hex(from: checksum + "  OneBoard.dmg") == checksum.lowercased() &&
                  AppUpdateInstaller.parseSHA256Hex(from: "short") == nil, "digest")
    let mount = URL(fileURLWithPath: "/Volumes/OneBoard/OneBoard.app")
    try c.require(!AppUpdateInstaller.isInPlaceReplaceSupported(targetAppURL: mount), "reject_mount")
    updates.startUpdate()
    try await eventually { !updates.state.isBusy }
    guard case .failed = updates.state else { throw Failure("UPDATE_NOT_REJECTED") }
    let rejected = updates.state
    fake.delayed?(.verifying)
    try await Task.sleep(for: .milliseconds(25))
    try c.require(updates.state == rejected, "late_verification")
    await updates.checkForUpdates(manual: true)
    fake.cancelled = true
    let oldCallback = fake.delayed
    updates.startUpdate()
    oldCallback?(.installing)
    try await Task.sleep(for: .milliseconds(25))
    guard case .downloading = updates.state else { throw Failure("STALE_UPDATE_PROGRESS") }
    try c.require(oldCallback != nil, "update_retry")
    try await eventually { !updates.state.isBusy }
    let recovered = updates.state
    fake.delayed?(.installing)
    try await Task.sleep(for: .milliseconds(25))
    try c.require(updates.state == recovered && updates.availableRelease?.version.rawString == "1.0.12", "cancel_update")
}

private struct ProfileResult: Sendable {
    let missing: Bool
    let protected: Bool
    let configured: Bool
    let repaired: Bool
    let conflict: Bool
    let restored: Bool
}

@concurrent private func profiles(_ home: URL) async throws -> [ProfileResult] {
    let examples: [MCPProfile: String] = [
        .codex: "model=\"fake\"\n[mcp_servers.other]\ncommand=\"fixture-secret\"\n",
        .workbuddy: #"{"foo":2,"mcpServers":{"other":{"command":"fixture-secret"}}}"#,
        .antigravity: "{\n \"mcpServers\":{\"other\":{\"command\":\"fixture-secret\"}},\"key\":3\n}\n",
        .deepseek: "# Example\n- update:\n    id: other\n    config:\n      command: fixture-secret\n",
    ]
    let path = home.appendingPathComponent("liboneboard_ffi.dylib").path
    let rust = CoreRustBridge(explicitLibraryPath: path)
    guard rust.loadedLibraryPath == path else { throw Failure("MISSING_CORE") }
    let discovery = MCPClientDiscovery(home: home, environment: [:], applications: [:], running: [])
    return try MCPProfile.allCases.map { profile in
        guard let file = discovery.detect(profile, managed: true)?.file, let initial = examples[profile],
              file.path.hasPrefix(home.path + "/") else { throw Failure("MISSING_PROFILE") }
        let disk = MCPConfigDisk(home: home, file: file, profile: profile)
        func target(_ command: String) -> MCPClientConfiguration {
            MCPClientConfiguration(profile: profile, disk: disk, directory: home.appendingPathComponent("private"),
                                    bridge: rust, command: command)
        }
        let old = target("/tmp/fixture/OneBoardMCP")
        let new = target("/Applications/OneBoard.app/Contents/Helpers/OneBoardMCP")
        let before = try old.inspect()
        let missing = before.state == .missing && !FileManager.default.fileExists(atPath: file.path)
        try disk.checkPath(create: true)
        func put(_ text: String) throws {
            try Data(text.utf8).write(to: file, options: .atomic)
            guard chmod(file.path, 0o600) == 0 else { throw Failure("MODE") }
        }
        try put(initial)
        var rejected = false
        do { try old.apply(.configure, expected: before.fingerprint) } catch { rejected = true }
        let unchanged = try disk.read().data == Data(initial.utf8)
        try old.apply(.configure, expected: old.inspect().fingerprint)
        let first = try disk.read()
        let marker = try old.inspect().marker
        let stale = try new.inspect().state == .stale
        try old.apply(.configure, expected: old.inspect().fingerprint)
        let again = try disk.read()
        try new.apply(.configure, expected: new.inspect().fingerprint)
        let state = try new.inspect()
        let active = try String(contentsOf: file, encoding: .utf8)
        let receipt = try String(contentsOf: new.receiptURL, encoding: .utf8)
        try put(active.replacingOccurrences(of: "OneBoardMCP", with: "EditedMCP"))
        var conflict = try new.inspect().state == .conflict
        let edited = try disk.read()
        for action in [ClientSetupAction.remove, .configure, .restore] {
            let snapshot = try new.inspect()
            do { try new.apply(action, expected: snapshot.fingerprint); conflict = false } catch {}
            if try disk.read() != edited { conflict = false }
        }
        try put(active)
        try new.apply(.remove, expected: new.inspect().fingerprint)
        let restored = try disk.read().data == Data(initial.utf8)
        try new.apply(.restore, expected: new.inspect().fingerprint)
        let undo = try new.inspect().marker == state.marker
        try new.apply(.remove, expected: new.inspect().fingerprint)
        let end = try disk.read().data == Data(initial.utf8)
        return ProfileResult(missing: missing, protected: unchanged && rejected && !receipt.contains("fixture-secret"),
                             configured: first == again && marker != nil && active.contains("fixture-secret"),
                             repaired: stale && state.state == .current && state.canUndo,
                             conflict: conflict, restored: restored && end && undo)
    }
}

@MainActor func exerciseAccess(_ c: Checks) async throws {
    let audited = ToolAccessStorage(directory: c.home.appendingPathComponent("audit"))
    let controller = ToolAccessController(storage: audited, store: InstalledPluginStore(
        pluginsRootURL: c.home.appendingPathComponent("empty"),
        registry: FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: UserDefaults(suiteName: UUID().uuidString)!),
        userDefaults: UserDefaults(suiteName: UUID().uuidString)!))
    controller.start(paused: true, items: { _, _, _ in [] }, reminders: { .missingPermission }, present: {})
    try await eventually { controller.status != .loading }
    try c.require(!controller.enabled && controller.status == .off && controller.listener == nil, "access_off")
    for result in try await profiles(c.home) {
        try c.require(result.missing, "client_readonly")
        try c.require(result.protected, "client_protect")
        try c.require(result.configured, "client_configure")
        try c.require(result.repaired, "client_repair")
        try c.require(result.conflict, "client_conflict")
        try c.require(result.restored, "client_remove_restore")
    }
    try c.require(!controller.enabled && controller.connections.isEmpty && controller.request == nil, "no_auto_grant")
    controller.setEnabled(true)
    try c.require(controller.status == .paused && controller.listener == nil, "paused")
    for _ in 0..<4 {
        controller.setPaused(false)
        try c.require(controller.status == .starting, "resuming")
        controller.setPaused(true)
        try c.require(controller.status == .paused && controller.listener == nil && controller.links.isEmpty &&
                      controller.connections.isEmpty && controller.broker == nil, "resume_cancelled")
    }
    controller.setEnabled(false)
    await controller.flush()
    let persisted = try await audited.load()
    try c.require(!persisted.enabled && persisted.activity.isEmpty, "access_persisted")
    _ = controller.shutDown()
    controller.setEnabled(true)
    try c.require(controller.status == .off && controller.listener == nil && !controller.enabled, "shutdown")
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var state = ToolAccessState()
    let anon = UUID()
    func item(_ age: TimeInterval, code: String = "OK") -> AccessActivity {
        AccessActivity(id: UUID(), time: now.addingTimeInterval(-age), subject: anon, action: .format,
                       decision: .allow, outcome: code, elapsedMS: 3)
    }
    state.activity = (1...1002).reversed().map { item(Double($0)) }
    state.activity += [item(ToolAccessState.retention), item(-1), item(0, code: "fixture-secret")]
    state.prune(now: now)
    try c.require(state.activity.count == 1000 && state.activity.first?.time == now.addingTimeInterval(-1000), "audit_trim")
    try c.require(try !String(decoding: JSONEncoder().encode(state), as: UTF8.self).contains("fixture-secret"), "no_audit_content")
    let visible = Set(AccessTool.allCases)
    var grant = AccessGrant()
    grant.tools = [.format]
    try c.require(grant.allowed(verified: false, eligible: visible, items: []), "unverified_format")
    grant.minutes = true
    try c.require(grant.allowed(verified: false, eligible: visible, items: []), "unverified_no_reuse")
    grant.tools = [.read, .complete]
    grant.minutes = false
    let record = AccessItem(id: "item", title: "title", completed: false, revision: 1)
    grant.item = record
    try c.require(grant.allowed(verified: false, eligible: visible, items: [record]), "unverified_no_private")
    try c.require(grant.allowed(verified: true, eligible: visible, items: [record]) &&
                  !grant.allowed(verified: true, eligible: visible, items: [.init(id: "item", title: "title", completed: true, revision: 2)]),
                  "revision_bound")
}

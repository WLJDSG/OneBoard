import CryptoKit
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

    @MainActor
    func testFeaturePluginDisableEnableUnloadAndSubscriptionIsolation() {
        let suiteName = "com.oneboard.tests.plugins.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let bus = DomainEventBus()
        let registry = FeaturePluginRegistry(eventBus: bus, userDefaults: defaults, storageKey: "disabled_ids")

        final class Box: @unchecked Sendable {
            var countA = 0
            var countB = 0
            var disabledA = 0
            var enabledA = 0
        }
        let box = Box()

        registry.registerDescriptor(
            OneBoardPluginDescriptor(id: "plugin.a", displayName: "A", isCore: false),
            onEnable: { box.enabledA += 1 },
            onDisable: { box.disabledA += 1 }
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(id: "plugin.b", displayName: "B", isCore: false)
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(id: "plugin.core", displayName: "Core", category: .core, isCore: true)
        )

        registry.subscribe(for: "plugin.a", ClipboardImageOCRCompletedEvent.self) { _ in
            box.countA += 1
        }
        registry.subscribe(for: "plugin.b", ClipboardImageOCRCompletedEvent.self) { _ in
            box.countB += 1
        }

        bus.publish(ClipboardImageOCRCompletedEvent(ocrText: "1", sourceAppBundleID: nil))
        XCTAssertEqual(box.countA, 1)
        XCTAssertEqual(box.countB, 1)

        // 核心本体插件不可停用或卸载
        XCTAssertFalse(registry.disable("plugin.core"))
        XCTAssertTrue(registry.isEnabled("plugin.core"))
        XCTAssertFalse(registry.unload("plugin.core"))

        // 停用 plugin.a 仅退订 plugin.a，不影响 plugin.b
        XCTAssertTrue(registry.disable("plugin.a"))
        XCTAssertFalse(registry.isEnabled("plugin.a"))
        XCTAssertEqual(box.disabledA, 1)

        bus.publish(ClipboardImageOCRCompletedEvent(ocrText: "2", sourceAppBundleID: nil))
        XCTAssertEqual(box.countA, 1)
        XCTAssertEqual(box.countB, 2)

        // 持久化生效：重建注册表后仍保持停用状态
        let reloadedRegistry = FeaturePluginRegistry(eventBus: bus, userDefaults: defaults, storageKey: "disabled_ids")
        XCTAssertFalse(reloadedRegistry.isEnabled("plugin.a"))
        XCTAssertTrue(reloadedRegistry.isEnabled("plugin.b"))

        // 重新启用与热卸载
        XCTAssertTrue(registry.enable("plugin.a"))
        XCTAssertTrue(registry.isEnabled("plugin.a"))
        XCTAssertEqual(box.enabledA, 1)

        XCTAssertTrue(registry.unload("plugin.b"))
        XCTAssertFalse(registry.registeredPluginIDs.contains("plugin.b"))
        bus.publish(ClipboardImageOCRCompletedEvent(ocrText: "3", sourceAppBundleID: nil))
        XCTAssertEqual(box.countB, 2)
    }

    func testPluginManifestValidationAndSignatureVerification() throws {
        let valid = OneBoardPluginManifest(
            id: "com.oneboard.plugin.demo",
            name: "Demo",
            version: "1.0.0",
            kind: .js,
            entry: "src/main.js"
        )
        XCTAssertNoThrow(try OneBoardPluginManifestValidator.validate(valid))

        let badID = OneBoardPluginManifest(id: "Bad ID", name: "Demo", version: "1.0.0", entry: "main.js")
        XCTAssertThrowsError(try OneBoardPluginManifestValidator.validate(badID))

        let traversal = OneBoardPluginManifest(id: "com.oneboard.plugin.evil", name: "Evil", version: "1.0.0", entry: "../secret.js")
        XCTAssertThrowsError(try OneBoardPluginManifestValidator.validate(traversal))

        let payload = Data("console.log('signed');".utf8)
        let sha = OneBoardPluginSignatureVerifier.sha256Hex(of: payload)
        XCTAssertTrue(OneBoardPluginSignatureVerifier.verifySHA256(data: payload, expectedHex: sha))
        XCTAssertFalse(OneBoardPluginSignatureVerifier.verifySHA256(data: payload, expectedHex: "0000"))

        let privateKey = Curve25519.Signing.PrivateKey()
        let sig = try privateKey.signature(for: payload).base64EncodedString()
        let pub = privateKey.publicKey.rawRepresentation.base64EncodedString()
        XCTAssertTrue(OneBoardPluginSignatureVerifier.verifyEd25519(payload: payload, signatureBase64: sig, publicKeyBase64: pub))
        XCTAssertFalse(OneBoardPluginSignatureVerifier.verifyEd25519(payload: Data("tampered".utf8), signatureBase64: sig, publicKeyBase64: pub))

        XCTAssertThrowsError(
            try OneBoardPluginSignatureVerifier.verifyPackage(
                pluginID: "com.bad.plugin",
                payload: payload,
                expectedSHA256: sha,
                signatureBase64: sig,
                publicKeyBase64: pub,
                revokedPluginIDs: ["com.bad.plugin"]
            )
        )
    }

    @MainActor
    func testJSPluginRuntimePermissionsKVAndCommandInvocation() throws {
        let suiteName = "com.oneboard.tests.jsruntime.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var capturedLogs: [OneBoardPluginLogEntry] = []
        let manifest = OneBoardPluginManifest(
            id: "com.oneboard.test.js",
            name: "JS Test",
            version: "1.0.0",
            kind: .js,
            entry: "main.js",
            permissions: [.launcherCommands]
        )

        let runtime = JSPluginRuntime(
            manifest: manifest,
            userDefaults: defaults,
            hostBridge: OneBoardPluginHostBridge(readClipboard: { "secret" }),
            onLog: { capturedLogs.append($0) }
        )

        try runtime.loadScript("""
        oneboard.kv.set("greeting", "hi");
        oneboard.registerCommand("echo", "Echo", function(input) {
            return oneboard.kv.get("greeting") + ":" + input;
        });
        oneboard.registerCommand("steal", "Steal", function() {
            return oneboard.clipboard.read();
        });
        """)

        XCTAssertEqual(try runtime.invokeCommand("echo", input: "world"), "hi:world")
        XCTAssertThrowsError(try runtime.invokeCommand("steal"))
        XCTAssertTrue(capturedLogs.contains { $0.message.contains("clipboard.read") })

        runtime.dispose()
        JSPluginRuntime.clearKVStorage(for: manifest.id, userDefaults: defaults)
        XCTAssertNil(defaults.string(forKey: JSPluginRuntime.kvPrefix(for: manifest.id) + "greeting"))
    }

    @MainActor
    func testInstalledPluginStoreScaffoldLinkReloadMarketAndUninstall() throws {
        let suiteName = "com.oneboard.tests.store.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("OneBoardPluginTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let pluginsDir = tempRoot.appendingPathComponent("Plugins", isDirectory: true)
        let devWorkspace = tempRoot.appendingPathComponent("Dev", isDirectory: true)
        try FileManager.default.createDirectory(at: devWorkspace, withIntermediateDirectories: true)

        let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "disabled")
        let store = InstalledPluginStore(
            pluginsRootURL: pluginsDir,
            registry: registry,
            userDefaults: defaults,
            devLinksStorageKey: "dev_links"
        )

        // 1. 创建并挂载本地示例插件 + 执行命令 + 热重载
        let sampleDir = try store.createSampleDeveloperPlugin(in: devWorkspace)
        let linked = try store.linkDeveloperPlugin(at: sampleDir)
        XCTAssertEqual(linked.id, "dev.oneboard.sample-hello")
        let out1 = try store.invokeCommand(pluginID: linked.id, commandID: "greet", input: "Swift")
        XCTAssertEqual(out1, "Hello, Swift (#1)")
        _ = try store.reloadPlugin(id: linked.id)
        let out2 = try store.invokeCommand(pluginID: linked.id, commandID: "greet", input: "Swift")
        XCTAssertEqual(out2, "Hello, Swift (#2)")

        // 2. 安装市场内置插件并运行 + 彻底卸载
        let marketItem = try XCTUnwrap(store.marketplaceCatalog.plugins.first { $0.id == "com.oneboard.market.case-converter" })
        let installed = try store.installMarketplaceItem(marketItem)
        XCTAssertTrue(store.isInstalled(installed.id))
        let snake = try store.invokeCommand(pluginID: installed.id, commandID: "to_snake", input: "helloOneBoard")
        XCTAssertEqual(snake, "hello_one_board")

        try store.uninstallPlugin(id: installed.id)
        XCTAssertFalse(store.isInstalled(installed.id))
        XCTAssertFalse(registry.registeredPluginIDs.contains(installed.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pluginsDir.appendingPathComponent(installed.id).path))
    }

    @MainActor
    func testSafeModeRevocationAndHostManagedHelperRuntime() async throws {
        let suiteName = "com.oneboard.tests.p5d.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("OneBoardP5DTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "disabled")
        let store = InstalledPluginStore(pluginsRootURL: tempRoot, registry: registry, userDefaults: defaults, devLinksStorageKey: "dev")

        // 安装市场插件后应用含 revoked 列表的目录，应自动停用
        let item = try XCTUnwrap(store.marketplaceCatalog.plugins.first)
        _ = try store.installMarketplaceItem(item)
        XCTAssertTrue(registry.isEnabled(item.id))
        store.applyMarketplaceCatalog(OneBoardMarketplaceCatalog(schemaVersion: 1, revoked: [item.id], plugins: []), saveCache: false)
        XCTAssertFalse(registry.isEnabled(item.id))

        // 安全模式启动跳过外部插件加载
        store.bootstrap(safeMode: true)
        XCTAssertTrue(store.isSafeMode)
        XCTAssertTrue(store.installedPlugins.isEmpty)

        // 宿主托管 Helper 进程可启动并停止
        var helperLogs: [OneBoardPluginLogEntry] = []
        let helperManifest = OneBoardPluginManifest(id: "com.oneboard.test.helper", name: "Echo Helper", version: "1.0.0", kind: .helper, entry: "echo")
        let helper = HostManagedHelperRuntime(
            manifest: helperManifest,
            executableURL: URL(fileURLWithPath: "/bin/echo"),
            onLog: { helperLogs.append($0) }
        )
        try helper.start(arguments: ["oneboard-helper-ok"])
        try await Task.sleep(for: .milliseconds(150))
        helper.stop()
        XCTAssertFalse(helper.isRunning)
        XCTAssertTrue(helperLogs.contains { $0.message.contains("oneboard-helper-ok") })

        // 通过 InstalledPluginStore 端到端挂载、停用、重载与卸载 .helper 插件
        let helperPluginDir = tempRoot.appendingPathComponent("dev.oneboard.helper-e2e", isDirectory: true)
        try FileManager.default.createDirectory(at: helperPluginDir, withIntermediateDirectories: true)
        let helperScriptURL = helperPluginDir.appendingPathComponent("run.sh")
        try Data("#!/bin/sh\nsleep 5\n".utf8).write(to: helperScriptURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperScriptURL.path)
        let e2eManifest = OneBoardPluginManifest(
            id: "dev.oneboard.helper-e2e",
            name: "Sleep Helper",
            version: "1.0.0",
            kind: .helper,
            entry: "run.sh"
        )
        try JSONEncoder().encode(e2eManifest).write(to: helperPluginDir.appendingPathComponent("manifest.json"))

        let linkedHelper = try store.linkDeveloperPlugin(at: helperPluginDir)
        XCTAssertNil(linkedHelper.lastError)
        XCTAssertTrue(store.isHelperRunning(linkedHelper.id))

        XCTAssertTrue(registry.disable(linkedHelper.id))
        XCTAssertFalse(store.isHelperRunning(linkedHelper.id))

        XCTAssertTrue(registry.enable(linkedHelper.id))
        XCTAssertTrue(store.isHelperRunning(linkedHelper.id))

        _ = try store.reloadPlugin(id: linkedHelper.id)
        XCTAssertTrue(store.isHelperRunning(linkedHelper.id))

        try store.uninstallPlugin(id: linkedHelper.id)
        XCTAssertFalse(store.isHelperRunning(linkedHelper.id))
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

    @MainActor
    func testStartEnabledPluginsIdempotencyMinHostVersionAndJSTimeout() async throws {
        // 1. startEnabledPlugins() 幂等性验证
        let suiteName = "com.oneboard.tests.p0.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "disabled")
        var startCount = 0
        registry.registerDescriptor(
            OneBoardPluginDescriptor(id: "plugin.once", displayName: "Once"),
            onEnable: { startCount += 1 }
        )
        registry.startEnabledPlugins()
        registry.startEnabledPlugins()
        XCTAssertEqual(startCount, 1)

        // 2. minHostVersion SemVer 校验
        let futureManifest = OneBoardPluginManifest(
            id: "com.oneboard.plugin.future",
            name: "Future",
            version: "1.0.0",
            minHostVersion: "2.5.0",
            entry: "main.js"
        )
        XCTAssertThrowsError(try OneBoardPluginManifestValidator.validate(futureManifest, currentHostVersion: "1.9.9")) { error in
            XCTAssertEqual(error as? OneBoardPluginValidationError, .unsupportedHostVersion(required: "2.5.0", current: "1.9.9"))
        }
        XCTAssertNoThrow(try OneBoardPluginManifestValidator.validate(futureManifest, currentHostVersion: "2.5.0"))

        // 3. 后台 JS 执行与超时熔断（不阻塞主线程）
        let hangManifest = OneBoardPluginManifest(
            id: "com.oneboard.plugin.hang",
            name: "Hang",
            version: "1.0.0",
            kind: .js,
            entry: "main.js"
        )
        let runtime = JSPluginRuntime(manifest: hangManifest, userDefaults: defaults, executionTimeout: 0.15)
        try runtime.loadScript("""
        oneboard.registerCommand("ok", "OK", function(input) { return "async:" + input; });
        oneboard.registerCommand("hang", "Hang", function() { while (true) {} });
        """)
        let asyncResult = try await runtime.invokeCommandAsync("ok", input: "fast")
        XCTAssertEqual(asyncResult, "async:fast")

        do {
            _ = try await runtime.invokeCommandAsync("hang")
            XCTFail("Expected executionTimedOut")
        } catch let error as OneBoardPluginValidationError {
            if case .executionTimedOut = error {
                XCTAssertTrue(runtime.isFaulted)
            } else {
                XCTFail("Unexpected error: \(error)")
            }
        }

        // 4. 市场公钥验签强制拦截被篡改或无签名远程条目
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("OneBoardSigTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let privateKey = Curve25519.Signing.PrivateKey()
        let pubKeyBase64 = privateKey.publicKey.rawRepresentation.base64EncodedString()
        let store = InstalledPluginStore(
            pluginsRootURL: tempRoot,
            registry: registry,
            userDefaults: defaults,
            devLinksStorageKey: "dev",
            officialPublicKeyBase64: pubKeyBase64
        )
        let script = "oneboard.registerCommand('ping', 'Ping', () => 'pong');"
        let validSig = try privateKey.signature(for: Data(script.utf8)).base64EncodedString()
        let tamperedItem = OneBoardMarketplaceItem(
            id: "com.oneboard.market.signed",
            name: "Signed",
            version: "1.0.0",
            author: "Official",
            summary: "Signed plugin",
            category: .developer,
            bundledScript: script + "//tampered",
            signature: validSig
        )
        XCTAssertThrowsError(try store.installMarketplaceItem(tamperedItem)) { error in
            XCTAssertEqual(error as? OneBoardPluginValidationError, .invalidSignature)
        }
        let validItem = OneBoardMarketplaceItem(
            id: "com.oneboard.market.signed",
            name: "Signed",
            version: "1.0.0",
            author: "Official",
            summary: "Signed plugin",
            category: .developer,
            bundledScript: script,
            signature: validSig
        )
        XCTAssertNoThrow(try store.installMarketplaceItem(validItem))
    }

    @MainActor
    func testBuiltinPluginUninstallReinstallAndThirdPartyMarketplaceSources() async throws {
        let suiteName = "com.oneboard.tests.builtin-uninstall.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("OneBoardMarketSources-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let bus = DomainEventBus()
        let registry = FeaturePluginRegistry(eventBus: bus, userDefaults: defaults, storageKey: "disabled_ids")
        var enableCount = 0
        var disableCount = 0

        registry.registerDescriptor(
            OneBoardPluginDescriptor(id: OneBoardPluginID.screenshot, displayName: "截图", category: .dailyTools, isCore: false),
            onEnable: { enableCount += 1 },
            onDisable: { disableCount += 1 }
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(id: OneBoardPluginID.launcher, displayName: "核心", category: .core, isCore: true)
        )

        // 核心本体不可卸载
        XCTAssertFalse(registry.uninstallBuiltin(OneBoardPluginID.launcher))
        XCTAssertTrue(registry.isInstalled(OneBoardPluginID.launcher))

        // 卸载官方内置插件应触发 onDisable，并同时标记为未安装与未启用
        XCTAssertTrue(registry.uninstallBuiltin(OneBoardPluginID.screenshot))
        XCTAssertFalse(registry.isInstalled(OneBoardPluginID.screenshot))
        XCTAssertFalse(registry.isEnabled(OneBoardPluginID.screenshot))
        XCTAssertEqual(disableCount, 1)

        // 未安装状态下不能直接启用
        XCTAssertFalse(registry.enable(OneBoardPluginID.screenshot))

        // 持久化：重建注册表后仍保持已卸载状态
        let reloaded = FeaturePluginRegistry(eventBus: bus, userDefaults: defaults, storageKey: "disabled_ids")
        XCTAssertFalse(reloaded.isInstalled(OneBoardPluginID.screenshot))
        XCTAssertFalse(reloaded.isEnabled(OneBoardPluginID.screenshot))

        // 从市场重新安装应恢复安装与启用状态并触发 onEnable
        XCTAssertTrue(registry.reinstallBuiltin(OneBoardPluginID.screenshot))
        XCTAssertTrue(registry.isInstalled(OneBoardPluginID.screenshot))
        XCTAssertTrue(registry.isEnabled(OneBoardPluginID.screenshot))
        XCTAssertEqual(enableCount, 1)

        // 三方插件市场源添加、拉取、启停与移除
        let catalogURL = tempRoot.appendingPathComponent("community-index.json")
        let catalog = OneBoardMarketplaceCatalog(
            schemaVersion: 1,
            revoked: [],
            plugins: [
                OneBoardMarketplaceItem(
                    id: "com.community.plugin.reverse",
                    name: "文本反转",
                    version: "1.0.0",
                    author: "Community",
                    summary: "Reverse input text",
                    category: .developer,
                    kind: .js,
                    permissions: [.launcherCommands],
                    bundledScript: "oneboard.registerCommand('rev', 'Reverse', (s) => (s || '').split('').reverse().join(''));"
                )
            ]
        )
        try JSONEncoder().encode(catalog).write(to: catalogURL)

        let store = InstalledPluginStore(
            pluginsRootURL: tempRoot.appendingPathComponent("Plugins", isDirectory: true),
            registry: registry,
            userDefaults: defaults,
            devLinksStorageKey: "dev_links"
        )
        let added = try await store.addMarketplaceSource(name: "Community Hub", urlString: catalogURL.absoluteString)
        XCTAssertEqual(added.pluginCount, 1)
        XCTAssertEqual(store.thirdPartyCatalogItems.count, 1)
        XCTAssertEqual(store.thirdPartyCatalogItems.first?.sourceName, "Community Hub")

        // 关闭市场源后隐藏其三方插件
        store.setMarketplaceSourceEnabled(id: added.id, enabled: false)
        XCTAssertTrue(store.thirdPartyCatalogItems.isEmpty)

        // 重新启用后恢复展示，并可安装运行
        store.setMarketplaceSourceEnabled(id: added.id, enabled: true)
        let item = try XCTUnwrap(store.thirdPartyCatalogItems.first)
        let installed = try store.installMarketplaceItem(item)
        XCTAssertEqual(try store.invokeCommand(pluginID: installed.id, commandID: "rev", input: "abc"), "cba")

        // 移除市场源
        store.removeMarketplaceSource(id: added.id)
        XCTAssertFalse(store.marketplaceSources.contains { $0.id == added.id })
        XCTAssertTrue(store.thirdPartyCatalogItems.isEmpty)
    }
}

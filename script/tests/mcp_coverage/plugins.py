"""Plugin business probes use the same Swift files as the installed plugins, with a private entry point."""

import hashlib
import os
import platform
import plistlib
import shutil
import subprocess as sp
import uuid
import zipfile
from pathlib import Path

from . import fixtures as f


def compile_probe(home, name, test, files, *, sdk=True, sqlite=True, extra=(), workers=(), swiftpm_sdk=False):
    app = home / (name + ".app")
    binary = app / "Contents/MacOS" / name
    binary.parent.mkdir(parents=True)
    bundle = dict(
        CFBundleIdentifier="dev.fixture." + name + "." + uuid.uuid4().hex,
        CFBundleName=name,
        CFBundleExecutable=name,
        CFBundlePackageType="APPL",
        CFBundleVersion="1",
        CFBundleShortVersionString="1.0",
        NSPrincipalClass="NSApplication",
        LSUIElement=True,
    )
    (app / "Contents/Info.plist").write_bytes(plistlib.dumps(bundle))
    dependencies = [f.SDK / "OneBoardPluginSDK.swift"] if sdk else []
    if sqlite:
        dependencies.extend([f.SDK / "OneBoardPluginSQLite.swift", "-lsqlite3"])
    # SwiftPM's compiled GRDB module requires the same SDK that built it.
    compiler = f.SWIFT[: f.SWIFT.index("-sdk")] if swiftpm_sdk and "-sdk" in f.SWIFT else f.SWIFT
    f.run(
        compiler + ["-parse-as-library", *f.WIRE, f.SRC / test, *dependencies, *files, *extra, "-o", binary]
    )
    for worker in workers:
        f.sign(shutil.copy2(worker, binary.parent / worker.name))
    f.sign(app)
    return binary


def all_sources(plugin):
    return sorted(f.sources(plugin).glob("*.swift"))


def system_adapter(home, source, *pairs):
    """Select a test system dependency, fail closed if its call site changes."""
    contents = source.read_text()
    for old, new, *counts in pairs:
        if contents.count(old) != (counts[0] if counts else 1):
            raise RuntimeError("Review fixture dependency in " + source.name)
        contents = contents.replace(old, new)
    target = home / source.name
    target.write_text(contents)
    return target


def text_core(home):
    f.core(home)
    directory = home / "CoreRust/target/debug"
    directory.mkdir(parents=True)
    shutil.move(home / "liboneboard_ffi.dylib", directory)


def text_tools(home):
    ssl = Path(os.environ.get("ONEBOARD_OPENSSL_ROOT", f.WORK / ("openssl-3.6.3-" + platform.machine())))
    bridge = f.sources("text-tools").parent / "CryptoBridge"
    obj = home / "CryptoBridge.o"
    f.run(
        f.NICE
        + [
            "xcrun",
            "clang",
            "-target",
            f"{platform.machine()}-apple-macosx15.0",
            "-I",
            bridge / "include",
            "-I",
            ssl / "include",
            "-c",
            bridge / "CryptoBridge.c",
            "-o",
            obj,
        ]
    )
    return compile_probe(
        home,
        "CoverageText",
        "TextTools.swift",
        all_sources("text-tools"),
        extra=[
            "-import-objc-header",
            bridge / "include/CryptoBridge.h",
            "-Xcc",
            "-I" + str(ssl / "include"),
            obj,
            ssl / "lib/libcrypto.a",
        ],
    )


def devices(home):
    status = f.sources("system-status")
    mouse = f.sources("mouse-scrolling")
    sources = all_sources("system-status")
    entry = status / "SystemStatusPluginEntry.swift"
    sources[sources.index(entry)] = system_adapter(
        home,
        entry,
        ("private var statusItem: NSStatusItem?", "private var statusItem: FixtureStatusItem?"),
        ("NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)", "FixtureStatusItem()"),
        ("NSStatusBar.system.removeStatusItem(statusItem)", "statusItem.remove()"),
    )
    return compile_probe(
        home,
        "CoverageDevices",
        "Devices.swift",
        [*sources, mouse / "MouseScrollConfiguration.swift", mouse / "MouseScrollService.swift"],
    )


def systems(home):
    sources = all_sources("app-uninstaller") + all_sources("gateway")

    def inject(plugin, filename, *pairs):
        path = f.sources(plugin) / filename
        sources[sources.index(path)] = system_adapter(home, path, *pairs)

    inject(
        "app-uninstaller",
        "ApplicationCatalog.swift",
        (
            '["/Applications", home.path + "/Applications",\n'
            '                     "/System/Applications", "/System/Cryptexes/App/System/Applications", "/System/Library/CoreServices/Applications"]',
            '[home.path + "/Applications"]',
        ),
    )
    inject(
        "app-uninstaller",
        "AppLeftoverScanner.swift",
        ("try fileManager.trashItem(at: item.url, resultingItemURL: nil)", "try FixtureTrash.move(item.url)"),
        (
            '? ensurePrivilegedAccess(reason: PluginHostBridge.localize("使用触控 ID 验证以清理系统级残留与权限"))',
            "? FixtureTrash.authorized",
        ),
    )
    inject(
        "gateway",
        "NetworkInspector.swift",
        (
            "var addresses: UnsafeMutablePointer<ifaddrs>?",
            "if FixtureTrash.offline { return nil }\n        var addresses: UnsafeMutablePointer<ifaddrs>?",
        ),
    )
    return compile_probe(home, "CoverageSystemTools", "SystemTools.swift", sources)


def launcher(home):
    return compile_probe(home, "CoverageLauncher", "Launcher.swift", all_sources("launcher"))


def clipboard(home):
    files = all_sources("clipboard")
    monitor = f.sources("clipboard") / "PasteboardMonitor.swift"
    paste = f.sources("clipboard") / "ClipboardPasteCoordinator.swift"
    files[files.index(monitor)] = system_adapter(
        home,
        monitor,
        ("NSPasteboard.general", "FixtureClipboard.shared", 5),
        ("NSWorkspace.shared.frontmostApplication?.bundleIdentifier", "FixtureClipboard.shared.source"),
        ("pasteboard: NSPasteboard,", "pasteboard: FixtureClipboard,"),
        ("contentType: contentType, pasteboard: pasteboard", "contentType: contentType, pasteboard: nil"),
    )
    files[files.index(paste)] = system_adapter(
        home, paste, ("NSPasteboard.general", "FixtureClipboard.shared", 2)
    )
    return compile_probe(home, "CoverageClipboard", "Clipboard.swift", files)


def isolated_group(home, path=None):
    path = path or f.SDK / "OneBoardPluginSDK.swift"
    key = "suiteName" if path.parent == f.SDK else "appGroupID"
    return system_adapter(
        home,
        path,
        (
            '"2P7R7KYFWG.com.oneboard.mac.widgets"',
            '"dev.fixture." + URL(fileURLWithPath: NSHomeDirectory()).lastPathComponent',
        ),
        (
            f"FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: {key})",
            f"Optional(URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent({key}))",
        ),
    )


def schedule(home):
    cal = f.sources("calendar")
    weather = home / "liboneboard_weather.a"
    f.run(["bash", cal.parent / "weather-cargo.sh", "build", weather], timeout=240)
    lunar = home / "LunarSwift.o"
    f.run(
        f.SWIFT
        + [
            "-parse-as-library",
            "-module-name",
            "LunarSwift",
            "-whole-module-optimization",
            "-emit-module",
            "-emit-module-path",
            home / "LunarSwift.swiftmodule",
            "-emit-object",
            "-o",
            lunar,
            *sorted((cal.parent / "Vendor/LunarSwift").rglob("*.swift")),
        ]
    )
    events = system_adapter(
        home,
        cal / "AppleCalendarSyncService.swift",
        ("store: EKEventStore", "store: FixtureCalendar", 4),
        ("AppleEventKitStore.shared.eventStore", "FixtureCalendar()"),
        ("EKEvent(eventStore: store)", "FixtureEvent()"),
        ("from event: EKEvent,", "from event: FixtureEvent,"),
    )
    widget = isolated_group(home, f.ROOT / "OneBoard/Shared/Widgets/WidgetSharedSnapshot.swift")
    # The two native bundles compile identical grid definitions in different modules.
    grid = (cal / "CalendarGrid.swift").read_text().removeprefix("import Foundation").strip()
    if not grid or grid not in (f.sources("todo") / "TodoPluginSupport.swift").read_text():
        raise RuntimeError("Review differences between the two calendar grids")
    return compile_probe(
        home,
        "CoverageSchedule",
        "Schedule.swift",
        [
            f.SRC / "EventDevices.swift",
            f.SRC / "FixtureHTTP.swift",
            f.SRC / "FixtureHost.swift",
            isolated_group(home),
            widget,
            f.ROOT / "OneBoard/Core/Resources/ResourceManager.swift",
            events,
            *all_sources("todo"),
            *(
                cal / (filename + ".swift")
                for filename in [
                    "CalendarRecurrence",
                    "CalendarWeather",
                    "CalendarWeatherLocation",
                    "HolidayStore",
                    "ChineseCalendarInfo",
                    "CalendarTodoBadge",
                ]
            ),
        ],
        sdk=False,
        extra=["-I", home, lunar, weather],
    )


def holidays(home):
    folder = home / "HolidayFixtures"
    folder.mkdir()
    shutil.copyfile(f.ROOT / "calendar-holidays/cn/v1/2027.json", folder / "2027.json")


def workflow(home):
    screenshot = f.sources("screenshot")
    return compile_probe(
        home,
        "CoverageWorkflow",
        "Workflow.swift",
        [
            f.SRC / "FixtureHost.swift",
            f.SDK / "Testing/PluginTestSupport.swift",
            isolated_group(home),
            *all_sources("todo"),
            *(
                screenshot / (name + ".swift")
                for name in (
                    "OCRService",
                    "ConfiguredAITranslationService",
                    "TranslationServiceType",
                    "TranslationService",
                )
            ),
        ],
        sdk=False,
        extra=["-D", "ONEBOARD_SDK_TESTING"],
    )


def screenshot(home):
    files = all_sources("screenshot")
    history = f.sources("screenshot") / "ScreenshotHistoryStore.swift"
    files[files.index(history)] = system_adapter(
        home, history, ('"com.oneboard.screenshotHistoryDidChange"', '"dev.fixture." + UUID().uuidString')
    )
    engine = f.sources("screenshot") / "ScreenRecordingEngine.swift"
    # The private writer receives synthetic CoreMedia frames on its own queue. No SCStream is started.
    version = system_adapter(
        home,
        engine,
        (
            "RecordingPreviewWindowManager.shared.show(record: record)",
            "_ = record; FixtureCapture.previewCount += 1",
        ),
    )
    with version.open("a") as out:
        out.write("\n" + (f.SRC / "RecordingInput.swift").read_text())
    files[files.index(engine)] = version
    for filename, count, hook in (
        (
            "StepGuideRecorder",
            2,
            """extension StepGuideRecorder {
            func fixtureClick() -> Int {
                isRecording = true
                defer { isRecording = false }
                handleLeftClick(at: .zero)
                return pendingCaptures
            }
        }""",
        ),
        (
            "RecordingPostProcessService",
            1,
            """extension KeystrokeOverlayMonitor {
            func fixtureKey() { handleKeyDown(keyCode: 1, modifiers: .command, characters: "s") }
        }""",
        ),
    ):
        origin = f.sources("screenshot") / (filename + ".swift")
        copy = system_adapter(
            home, origin, ("SecureInputMonitor.inspectSystemState().isLocked", "FixtureCapture.secure", count)
        )
        with copy.open("a") as out:
            out.write("\n" + hook + "\n")
        files[files.index(origin)] = copy
    return compile_probe(
        home,
        "CoverageScreenshot",
        "Screenshot.swift",
        [
            *files,
            f.SRC / "FixtureHost.swift",
            f.SDK / "VideoExport.swift",
            f.TESTS / "screenshot_annotations.swift",
        ],
        sqlite=False,
    )


def processing(home):
    root = f.ROOT / "OneBoard"
    tools = f.WORK / "file-tools"
    webp = tools / ("webp-1.6.0-" + platform.machine())
    plugin = "file-processing"
    # Use the package's verified toolchain, without fetching or installing anything.
    archive = tools / ("mac.tar.xz" if platform.machine() == "arm64" else "mac-x64.tar.xz")
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    assert ("sha=" + digest + " ;;") in (f.sources(plugin).parent / "build.sh").read_text()
    worker = home / "7zz"
    worker.write_bytes(sp.check_output(["/usr/bin/tar", "xfO", archive, "7zz"], timeout=30))
    worker.chmod(0o700)
    f.run(
        f.NICE + ["cargo", "build", "--offline", "--locked", "-j", "4", "-p", "oneboard-files"],
        cwd=f.ROOT / "CoreRust",
    )
    files = all_sources(plugin)
    engine = f.sources(plugin) / "FileEngine.swift"
    files[files.index(engine)] = system_adapter(
        home,
        engine,
        (
            "FileManager.default.temporaryDirectory",
            'URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("tmp")',
        ),
    )
    return compile_probe(
        home,
        "CoverageFiles",
        "Files.swift",
        [
            *files,
            f.SDK / "VideoExport.swift",
            root / "FolderPreviewExtension/ArchiveBrowser.swift",
            root / "Shared/FileIntegration/ArchiveSelection.swift",
            root / "Core/Resources/ResourceManager.swift",
        ],
        sqlite=False,
        extra=[
            "-import-objc-header",
            webp / "include/webp/encode.h",
            "-Xcc",
            "-I" + str(webp / "include"),
            webp / "lib/libwebp.a",
            webp / "lib/libsharpyuv.a",
        ],
        workers=[worker, f.ROOT / "CoreRust/target/debug/oneboard-files"],
    )


def media(home):
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        raise RuntimeError("ffmpeg is required for the synthetic AV fixture")
    f.run(
        f.NICE
        + [
            ffmpeg,
            "-nostdin",
            "-v",
            "error",
            "-f",
            "lavfi",
            "-i",
            "testsrc2=size=320x180:rate=20",
            "-f",
            "lavfi",
            "-i",
            "sine=frequency=500:sample_rate=44100",
            "-t",
            "2",
            "-threads",
            "2",
            "-c:v",
            "libx264",
            "-pix_fmt",
            "yuv420p",
            "-c:a",
            "aac",
            "-metadata",
            "artist=fixture-owner",
            "source.mp4",
        ],
        cwd=home,
        timeout=30,
    )


def archives(home):
    with zipfile.ZipFile(home / "outside.zip", "w") as out:
        out.writestr("../outside.txt", "out of range")
    with zipfile.ZipFile(home / "many.zip", "w") as out:
        for i in range(10001):
            out.writestr(f"{i}.txt", "")
    (home / "broken.zip").write_bytes(b"invalid")
    (home / "plain.txt").write_text("same")


def staging(home):
    plugin = "file-staging"
    files = all_sources(plugin)

    def swap(stem, *pairs):
        path = f.sources(plugin) / (stem + ".swift")
        files[files.index(path)] = system_adapter(home, path, *pairs)

    swap(
        "LanDropServer",
        ("NWListener", "FixtureListener", 3),
        ("NWConnection", "FixtureConnection", 3),
        ("Self.discoverLANInterfaces()", "[LanDropInterface]()"),
    )
    swap(
        "LanDropServer+HTTP",
        ("NWConnection", "FixtureConnection", 14),
        ("LanDropWindowManager.shared.confirmReceive(label)", "FixtureConsent.confirm(label)"),
    )
    swap(
        "DragDetector",
        ("private let pasteboard: NSPasteboard", "private let pasteboard: FixtureDragBoard"),
        (
            "pasteboard: NSPasteboard = NSPasteboard(name: .drag)",
            "pasteboard: FixtureDragBoard = FixtureDragBoard()",
        ),
        ("(NSEvent.pressedMouseButtons & 1) == 1", "false"),
    )
    swap(
        "DynamicIslandStateStore",
        ("NSWorkspace.shared.runningApplications", "[NSRunningApplication]()", 2),
        ("NotchPomodoroPillWindowManager.shared.updateVisibility()", "FixturePill.updateVisibility()", 5),
    )
    swap(
        "FileStagingViewModel",
        ("NSEvent.mouseLocation", "NSPoint(x: -100000, y: -100000)", 2),
        ("NotchPomodoroPillWindowManager.shared.updateVisibility()", "FixturePill.updateVisibility()", 3),
    )
    return compile_probe(
        home,
        "CoverageStaging",
        "Staging.swift",
        [*files, f.SRC / "FixtureHost.swift", f.SRC / "TransferDevices.swift"],
    )


def finder(home):
    root = f.ROOT / "OneBoard"
    shared = root / "Shared/FileIntegration"
    app = root / "App"
    controller = system_adapter(
        home, app / "FinderMenuController.swift", ("AXIsProcessTrusted()", "FinderProbe.ax", 3)
    )
    with controller.open("a") as out:
        out.write(
            "\nextension FinderMenuController { var fixtureIdle: Bool { mouse == nil && launch == nil && observer == nil } }\n"
        )
    # Exercise save/resolve/renew/remove with local portable bookmarks. Production scope refusal
    # runs separately against unmodified OneBoardKit in the storage case.
    access = system_adapter(
        home,
        root / "Shared/Permissions/FolderAccessStore.swift",
        ("[.withSecurityScope, .withoutUI]", "[.withoutUI]"),
        ("options: .withSecurityScope", "options: .minimalBookmark"),
        ("ICloudBackupStore.driveRoot", "URL(fileURLWithPath: NSHomeDirectory())"),
    )
    logic, ui = access.read_text().split("@MainActor\nenum FolderAuthorization {")
    assert "NSOpenPanel()" in ui
    access.write_text(logic)
    commands = system_adapter(
        home,
        shared / "FinderFileCreation.swift",
        ('"group.com.oneboard.mac"', '"dev.fixture.finder." + UUID().uuidString'),
        (
            "fileManager.temporaryDirectory",
            'URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("tmp")',
        ),
    )
    return compile_probe(
        home,
        "CoverageFinder",
        "Finder.swift",
        [
            *all_sources("finder-enhancements"),
            f.SRC / "FixtureHost.swift",
            root / "Core/Utilities/AppLogger.swift",
            root / "Core/Utilities/ProcessRunner.swift",
            root / "Core/Resources/ResourceManager.swift",
            root / "Core/Localization/L10n.swift",
            root / "Core/Localization/English.swift",
            root / "Shared/UI/SettingsReorderList.swift",
            root / "FolderPreviewExtension/FolderContents.swift",
            shared / "ArchiveSelection.swift",
            shared / "FinderMenuBuilder.swift",
            commands,
            controller,
            access,
            *(
                app / (name + ".swift")
                for name in (
                    "FinderServices",
                    "FinderMenuAccessibility",
                    "FinderMenuCut",
                    "FinderFileVisibility",
                    "FinderMenuPolicy",
                    "FinderMenuSymbols",
                    "FinderMenuEditor",
                )
            ),
        ],
        sqlite=False,
        extra=["-D", "FINDER_PLUGIN"],
    )


def capture(home):
    plugin = "network-capture"
    sources = all_sources(plugin)
    model = f.sources(plugin) / "CaptureViewModel.swift"
    sources[sources.index(model)] = system_adapter(
        home, model, ("let runtime = CaptureRuntime()", "let runtime = FixtureCaptureEngine()")
    )
    helpers = home / "CoverageNetwork.app/Contents/Helpers"
    helpers.mkdir(parents=True)
    # The fixture engine is the guardian's parent. The deny-signal policy also blocks
    # kill(pid, 0), which would misreport a live engine as dead and start restoration.
    guardian = system_adapter(
        home,
        f.sources(plugin).parent / "Runtime/CaptureProxyGuardian.swift",
        ("while kill(engine, 0) == 0 {", "while getppid() == engine {"),
    )
    for name, args in [
        (
            "oneboard-capture-guardian",
            ["-D", "GUARDIAN_TEST", guardian],
        ),
        ("NetworkSettings", [f.SRC / "NetworkSettings.swift"]),
    ]:
        f.run(f.SWIFT + ["-parse-as-library", *args, "-o", helpers / name])
        f.sign(helpers / name)
    return compile_probe(home, "CoverageNetwork", "Capture.swift", sources, sqlite=False, extra=["-lsqlite3"])


def remote(home):
    engine = f.sources("remote-desktop").parent / "Engine"
    verification = engine.parent / "Verification"
    vendor = f.WORK / "remote/Vendor/WebRTC.xcframework/macos-x86_64_arm64"
    rust = f.ROOT / "CoreRust"
    f.run(f.NICE + ["cargo", "build", "--locked", "--offline", "-j", "4", "-p", "oneboard-remote"], cwd=rust)
    framework = home / "CoverageRemote.app/Contents/Frameworks/WebRTC.framework"
    shutil.copytree(vendor / framework.name, framework, symlinks=True)
    f.sign(framework)
    files = [
        path
        for layer in ("Shared", "Cloud", "Mac")
        for path in sorted((engine / layer).glob("*.swift"))
        if path.name != "RemoteMacCapture.swift"
    ]
    video = engine / "Shared/RemoteVideoQuality.swift"
    files[files.index(video)] = system_adapter(
        home,
        video,
        (
            "if send { source.capturer(capturer, didCapture: frame) }",
            "if send { FixtureFrames.record(frame) }",
        ),
    )
    binary = compile_probe(
        home,
        "CoverageRemote",
        "Remote.swift",
        [
            *files,
            verification / "SyntheticCapture.swift",
            *(
                engine / "Desktop" / (stem + ".swift")
                for stem in ("ScreenSharingGuide", "RemoteStyle", "DepartureCheck")
            ),
        ],
        sqlite=False,
        sdk=False,
        extra=[
            "-D",
            "REMOTE_EPHEMERAL_VAULT",
            "-D",
            "REMOTE_POLICY_TESTS",
            "-F",
            vendor,
            "-framework",
            "WebRTC",
            "-Xlinker",
            "-rpath",
            "-Xlinker",
            "@executable_path/../Frameworks",
            "-import-objc-header",
            rust / "crates/oneboard-remote/include/oneboard_remote.h",
            rust / "target/debug/liboneboard_remote.a",
        ],
    )
    symbols = sp.check_output(["nm", "-u", binary], timeout=15)
    if any(symbol in symbols for symbol in (b"_SecItem", b"_SCStream", b"_CGDisplayCreateImage")):
        raise RuntimeError("Refusing remote probe with persistent vault or desktop capture")
    return binary


def ai(home):
    plugin = f.sources("ai-hub")
    files = sorted(plugin.rglob("*.swift"))
    keychain = plugin / "GeminiAccounts/Services/AntigravityKeychainTokenStore.swift"
    files[files.index(keychain)] = system_adapter(
        home, keychain, ('executablePath: "/usr/bin/security"', 'executablePath: "/dev/null"')
    )
    return compile_probe(
        home,
        "CoverageAI",
        "AI.swift",
        [
            *files,
            f.SRC / "FixtureHost.swift",
            f.SRC / "FixtureHTTP.swift",
        ],
    )


def intelligence(home):
    root = f.sources("local-intelligence") / "LocalIntelligence"
    models = root / "LocalIntelligence/Services"
    services = root / "ScreenMemory/Services"
    lib = f.WORK / "local-intelligence-swiftpm/release"
    files = sorted(
        path
        for path in root.rglob("*.swift")
        if "_SDK" not in path.parts
        and path.stem not in {"LocalMLXLLMRunner", "ScreenMemorySemanticEmbedder", "ScreenMemoryBERTEncoder"}
    )

    def adapt(src, *pairs):
        files[files.index(src)] = system_adapter(home, src, *pairs)

    # No model files, real screen, event tap, DOM process or HTTP request can be used here.
    embedder = (models / "ScreenMemorySemanticEmbedder.swift").read_text()
    _, codec = embedder.split("public enum ScreenMemoryVectorCodec {")
    vector = home / "VectorCodec.swift"
    vector.write_text("import Foundation\npublic enum ScreenMemoryVectorCodec {" + codec)
    adapt(models / "IntelligenceBackendRouter.swift", ("URLSession.shared", "IntelligenceDevice.session", 4))
    adapt(
        services / "WebArchiveService.swift",
        (
            "Self.extractMarkdownInSandboxedWebView(html: html, baseURL: parsedURL)",
            "IntelligenceDevice.extract(html: html)",
        ),
    )
    adapt(
        services / "ScreenMemoryCaptureScheduler.swift",
        (
            "SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)",
            "IntelligenceDevice.content()",
        ),
        (
            "SCScreenshotManager.captureImage(contentFilter: entry.filter, configuration: config)",
            "IntelligenceDevice.image()",
            2,
        ),
        ("AXIsProcessTrusted()", "IntelligenceDevice.hasInputPermission", 4),
        (
            "private var probeTimer: Timer?",
            """private var probeTimer: Timer?
    var fixtureRunning: Bool { appSwitchObserver != nil && probeTimer != nil }
    var fixtureStopped: Bool { appSwitchObserver == nil && probeTimer == nil && inputEventTap == nil && pruneTimer == nil }""",
        ),
    )
    return compile_probe(
        home,
        "CoverageIntelligence",
        "Intelligence.swift",
        [
            *files,
            vector,
            f.SRC / "IntelligenceDevice.swift",
            f.SRC / "FixtureHost.swift",
            f.SRC / "FixtureHTTP.swift",
        ],
        swiftpm_sdk=True,
        extra=["-I", lib, "-I", lib.parent / "checkouts/GRDB.swift/Sources/CSQLite", lib / "GRDB.o"],
    )

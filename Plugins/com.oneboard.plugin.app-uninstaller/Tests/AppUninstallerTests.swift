import XCTest
@testable import OneBoardKit
@testable import OneBoardAppUninstaller

final class AppUninstallerTests: XCTestCase {
    func testIndividualServicesAndProtectedApplications() {
        XCTAssertEqual(AppLeftoverScanner.resetService("kTCCServiceCamera"), "Camera")
        XCTAssertEqual(AppLeftoverScanner.resetService("kTCCServiceMicrophone"), "Microphone")
        XCTAssertNil(AppLeftoverScanner.resetService("kTCCServiceAll"))
        XCTAssertNil(AppLeftoverScanner.resetService("kTCCServiceAccessibility"))
        XCTAssertTrue(PluginApplicationPolicy.protectedID("com.apple.Safari"))
        XCTAssertTrue(PluginApplicationPolicy.protectedID("com.oneboard.mac"))
        XCTAssertFalse(PluginApplicationPolicy.canTrash(URL(fileURLWithPath: "/System/Applications/Example.app"), id: "sample.app"))
    }

    func testOnlySelectedServiceIsReset() {
        let app = TrashedAppInfo(bundleURL: URL(fileURLWithPath: "/tmp/Sample.app"), bundleID: "test.example.app",
            appName: "Sample", displayName: "Sample", embeddedBundleIDs: [], appGroupIDs: [])
        let permissions = ["Camera","Microphone","Accessibility"].map {
            AppPermissionItem(id: $0, serviceKey: "kTCCService" + $0, displayName: $0, symbolName: "",
                canAutoReset: $0 != "Accessibility", systemSettingsURLString: "", isSelected: $0 != "Microphone")
        }
        let result = AppUninstallScanResult(app: app, leftovers: [], permissions: permissions)
        var calls: [String] = []
        let report = AppLeftoverCleaner.clean(result: result, reset: { service, id in
            calls.append(service + ":" + id)
            return true
        })
        XCTAssertEqual(calls, ["Camera:test.example.app"])
        XCTAssertEqual(report.resetPermissionsCount, 1)
        XCTAssertEqual(report.trashedCount, 0)
    }

    func testScannerFindsBlenderLikeLeftoversIncludingExtensionsDarwinCacheAndSharedFileList() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("OneBoard.UninstallerTest.\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let darwinCache = root.appendingPathComponent("darwin-c", isDirectory: true)
        let appSupport = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        let containers = home.appendingPathComponent("Library/Containers", isDirectory: true)
        let scripts = home.appendingPathComponent("Library/Application Scripts", isDirectory: true)
        let sharedFileList = home.appendingPathComponent(
            "Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments",
            isDirectory: true
        )

        for dir in [
            appSupport.appendingPathComponent("Blender", isDirectory: true),
            appSupport.appendingPathComponent("UnrelatedApp", isDirectory: true),
            containers.appendingPathComponent("org.blenderfoundation.blender.thumbnailer", isDirectory: true),
            scripts.appendingPathComponent("org.blenderfoundation.blender.thumbnailer", isDirectory: true),
            darwinCache.appendingPathComponent("org.blenderfoundation.blender", isDirectory: true),
            sharedFileList,
        ] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Data("recent".utf8).write(to: sharedFileList.appendingPathComponent("org.blenderfoundation.blender.sfl4"))
        try Data("cache".utf8).write(to: darwinCache.appendingPathComponent("org.blenderfoundation.blender/data.bin"))

        let appInfo = TrashedAppInfo(
            bundleURL: home.appendingPathComponent(".Trash/Blender.app"),
            bundleID: "org.blenderfoundation.blender",
            appName: "Blender",
            displayName: "Blender",
            embeddedBundleIDs: ["org.blenderfoundation.blender.thumbnailer"],
            appGroupIDs: []
        )

        let result = AppLeftoverScanner.scan(
            app: appInfo,
            includeSystemLibrary: false,
            homeDirectory: home,
            darwinCacheDir: darwinCache,
            darwinTempDir: nil,
            fileManager: fm
        )

        let titles = Set(result.leftovers.map(\.title))
        XCTAssertTrue(titles.contains("Blender"))
        XCTAssertTrue(titles.contains("org.blenderfoundation.blender.thumbnailer"))
        XCTAssertTrue(titles.contains("org.blenderfoundation.blender"))
        XCTAssertTrue(titles.contains("org.blenderfoundation.blender.sfl4"))
        XCTAssertFalse(titles.contains("UnrelatedApp"))
    }

    func testMatcherRejectsShortNamesProtectedPrefixesAndSubstringFalsePositives() {
        let opera = TrashedAppInfo(
            bundleURL: URL(fileURLWithPath: "/tmp/Opera.app"),
            bundleID: "com.operasoftware.Opera",
            appName: "Opera",
            displayName: "Opera",
            embeddedBundleIDs: [],
            appGroupIDs: []
        )
        XCTAssertTrue(AppLeftoverScanner.matches(entryName: "com.operasoftware.Opera.plist", app: opera))
        XCTAssertTrue(AppLeftoverScanner.matches(entryName: "Opera", app: opera))
        XCTAssertFalse(AppLeftoverScanner.matches(entryName: "operations.pdf", app: opera))
        XCTAssertFalse(AppLeftoverScanner.matches(entryName: "com.oneboard.mac.plist", app: opera))
        XCTAssertFalse(AppLeftoverScanner.matches(entryName: "com.apple.Opera.plist", app: opera))

        let shortApp = TrashedAppInfo(
            bundleURL: URL(fileURLWithPath: "/tmp/Arc.app"),
            bundleID: "company.thebrowser.Browser",
            appName: "Arc",
            displayName: "Arc",
            embeddedBundleIDs: [],
            appGroupIDs: []
        )
        XCTAssertFalse(AppLeftoverScanner.matches(entryName: "Arc", app: shortApp))
        XCTAssertTrue(AppLeftoverScanner.matches(entryName: "company.thebrowser.Browser", app: shortApp))
    }

    func testCleanupReportSummaryOmitsZeroPermissionsCount() {
        let filesOnly = AppCleanupReport(trashedCount: 10, freedBytes: 4_900_000, resetPermissionsCount: 0, failedPaths: [])
        XCTAssertFalse(filesOnly.summaryText.contains("权限"))
        XCTAssertTrue(filesOnly.summaryText.contains("10"))

        let permsOnly = AppCleanupReport(trashedCount: 0, freedBytes: 0, resetPermissionsCount: 2, failedPaths: [])
        XCTAssertFalse(permsOnly.summaryText.contains("废纸篓"))
        XCTAssertTrue(permsOnly.summaryText.contains("2"))

        let withFailures = AppCleanupReport(trashedCount: 1, freedBytes: 1024, resetPermissionsCount: 0, failedPaths: ["/Library/Foo"])
        XCTAssertTrue(withFailures.summaryText.contains("1 项失败"))
    }
}

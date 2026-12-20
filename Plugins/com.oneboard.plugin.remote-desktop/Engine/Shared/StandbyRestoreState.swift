import Foundation

/// Minimal cross-process marker shared between the host plugin bundle and the signed engine.
/// Stores no keys, credentials, or device identifiers.
struct StandbyRestoreMarker: Codable, Equatable {
    var autoResume: Bool = false
    var hasLiveStandby: Bool = false
    var standbyPaused: Bool = false

    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("OneBoard", isDirectory: true)
            .appendingPathComponent("remote-desktop-standby.json")
    }

    static func shouldAutoLaunch(_ marker: StandbyRestoreMarker) -> Bool {
        marker.autoResume && marker.hasLiveStandby && !marker.standbyPaused
    }

    static func load(from url: URL = fileURL) -> StandbyRestoreMarker {
        guard let data = try? Data(contentsOf: url),
              data.count <= 4096,
              let decoded = try? JSONDecoder().decode(StandbyRestoreMarker.self, from: data) else {
            return StandbyRestoreMarker()
        }
        return decoded
    }

    static func save(_ marker: StandbyRestoreMarker, to url: URL = fileURL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(marker) {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func update(url: URL = fileURL, _ mutate: (inout StandbyRestoreMarker) -> Void) {
        var marker = load(from: url)
        mutate(&marker)
        save(marker, to: url)
    }
}

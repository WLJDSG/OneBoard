import Foundation

/// Read-only copy of StandbyRestoreMarker for the host plugin launcher bundle.
enum StandbyRestoreCheck {
    private struct Marker: Codable {
        var autoResume: Bool = false
        var hasLiveStandby: Bool = false
        var standbyPaused: Bool = false
    }

    static var shouldAutoLaunch: Bool {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        let url = base
            .appendingPathComponent("OneBoard", isDirectory: true)
            .appendingPathComponent("remote-desktop-standby.json")
        guard let data = try? Data(contentsOf: url),
              data.count <= 4096,
              let marker = try? JSONDecoder().decode(Marker.self, from: data) else {
            return false
        }
        return marker.autoResume && marker.hasLiveStandby && !marker.standbyPaused
    }
}

import AppKit
import Combine
import Foundation

enum IslandContextMode: Equatable {
    case stepGuide(Int)
    case recording
    case media
    case idle
}

struct IslandMediaSnapshot: Equatable {
    var appName: String = ""
    var title: String = ""
    var artist: String = ""
    var isPlaying: Bool = false
    var positionSeconds: Double = 0
    var durationSeconds: Double = 0
    var artworkData: Data?

    var hasActiveTrack: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var progress: Double {
        guard durationSeconds > 0 else { return 0 }
        return min(1, max(0, positionSeconds / durationSeconds))
    }

    var artworkImage: NSImage? {
        guard let artworkData else { return nil }
        return NSImage(data: artworkData)
    }
}

@MainActor
final class DynamicIslandStateStore: ObservableObject {
    static let shared = DynamicIslandStateStore()

    @Published var media = IslandMediaSnapshot()
    @Published var presetMinutes: Int = 25
    @Published var remainingSeconds: Int = 25 * 60
    @Published var isPomodoroRunning: Bool = false
    @Published var isRecording: Bool = false
    @Published var recordingElapsed: String = "00:00"
    @Published private(set) var guideCount: Int?
    @Published var currentTimeText: String = ""

    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private var clockTimer: Timer?
    private var mediaPollTask: Task<Void, Never>?
    private var generation = 0
    var isActive: Bool { clockTimer?.isValid == true }

    private init() {
        updateClockText()
    }

    func activate() {
        guard !isActive else { return }
        updateClockText()
        startTimers()
    }

    func deactivate() {
        generation &+= 1
        clockTimer?.invalidate()
        clockTimer = nil
        mediaPollTask?.cancel()
        mediaPollTask = nil
        media = IslandMediaSnapshot()
        isPomodoroRunning = false
        updateRecordingState(isRecording: false, elapsed: "00:00")
        updateGuideCount(nil)
    }

    var contextMode: IslandContextMode {
        if let guideCount { return .stepGuide(guideCount) }
        return Self.resolveContextMode(isRecording: isRecording, hasActiveMedia: media.hasActiveTrack)
    }

    func updateGuideCount(_ count: Int?) {
        let changed = (guideCount == nil) != (count == nil)
        guideCount = count
        guard changed else { return }
        NotchPomodoroPillWindowManager.shared.updateVisibility()
        if count != nil { FileStagingViewModel.shared.syncGuideShelf() }
    }

    func stopGuide() {
        PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.screenshot",
                                             action: "stopStepGuideAndOpenEditor")
        FileStagingViewModel.shared.hideFloatingShelf()
    }

    static func resolveContextMode(isRecording: Bool, hasActiveMedia: Bool) -> IslandContextMode {
        if isRecording { return .recording }
        if hasActiveMedia { return .media }
        return .idle
    }

    var isPomodoroActive: Bool {
        isPomodoroRunning || (remainingSeconds > 0 && remainingSeconds < presetMinutes * 60)
    }

    var formattedPomodoro: String {
        let m = max(0, remainingSeconds) / 60
        let s = max(0, remainingSeconds) % 60
        return String(format: "%02d:%02d", m, s)
    }

    func selectPreset(_ minutes: Int) {
        presetMinutes = max(1, minutes)
        remainingSeconds = presetMinutes * 60
        isPomodoroRunning = false
        NotchPomodoroPillWindowManager.shared.updateVisibility()
    }

    func togglePomodoro() {
        if remainingSeconds <= 0 {
            remainingSeconds = presetMinutes * 60
        }
        isPomodoroRunning.toggle()
        NotchPomodoroPillWindowManager.shared.updateVisibility()
    }

    func resetPomodoro() {
        isPomodoroRunning = false
        remainingSeconds = presetMinutes * 60
        NotchPomodoroPillWindowManager.shared.updateVisibility()
    }

    func tickOneSecond() {
        updateClockText()
        guard isPomodoroRunning else { return }
        if remainingSeconds > 0 {
            remainingSeconds -= 1
        } else {
            isPomodoroRunning = false
            NotchPomodoroPillWindowManager.shared.updateVisibility()
        }
    }

    func stopRecording() {
        _ = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.screenshot", action: "stopRecording")
    }

    func updateRecordingState(isRecording: Bool, elapsed: String) {
        self.isRecording = isRecording
        self.recordingElapsed = elapsed
    }

    func togglePlayPause() {
        runMediaCommand("playpause")
    }

    func nextTrack() {
        runMediaCommand("next track")
    }

    func previousTrack() {
        runMediaCommand("previous track")
    }

    func refreshMediaNow() {
        guard isActive, mediaPollTask == nil else { return }
        let hasRunningMediaApp = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.apple.Music" || $0.bundleIdentifier == "com.spotify.client"
        }
        if !hasRunningMediaApp {
            if media.hasActiveTrack {
                media = IslandMediaSnapshot()
            }
            return
        }
        mediaPollTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            let poll = Task.detached(priority: .utility) {
                Self.fetchRunningMediaSnapshot()
            }
            let snapshot = await withTaskCancellationHandler(operation: { await poll.value }, onCancel: { poll.cancel() })
            guard !Task.isCancelled else { return }
            self?.media = snapshot
            self?.mediaPollTask = nil
        }
    }

    private func startTimers() {
        let session = generation
        var pollCounter = 0
        clockTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == session, self.isActive else { return }
                self.tickOneSecond()
                pollCounter += 1
                if pollCounter % 3 == 0 {
                    self.refreshMediaNow()
                }
            }
        }
        clockTimer?.tolerance = 0.2
    }

    private func updateClockText() {
        currentTimeText = Self.clockFormatter.string(from: Date())
    }

    private func runMediaCommand(_ verb: String) {
        guard isActive else { return }
        let session = generation
        let appName = media.appName.isEmpty ? "Music" : media.appName
        Task { @MainActor [weak self] in
            guard self?.generation == session else { return }
            let script = "tell application \"\(appName)\" to \(verb)"
            await Task.detached(priority: .userInitiated) {
                _ = Self.runOsaScript(script)
            }.value
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard self?.generation == session else { return }
            self?.refreshMediaNow()
        }
    }

    private nonisolated static func fetchRunningMediaSnapshot() -> IslandMediaSnapshot {
        let runningApps = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        let candidates: [(bundleId: String, appName: String)] = [
            ("com.apple.Music", "Music"),
            ("com.spotify.client", "Spotify")
        ]

        for candidate in candidates where runningApps.contains(candidate.bundleId) {
            guard !Task.isCancelled else { break }
            let script = """
            tell application "\(candidate.appName)"
                if player state is playing or player state is paused then
                    set tName to name of current track
                    set tArtist to artist of current track
                    set pState to (player state is playing)
                    set pPos to player position
                    set pDur to duration of current track
                    return tName & "|||" & tArtist & "|||" & (pState as string) & "|||" & (pPos as string) & "|||" & (pDur as string)
                end if
            end tell
            return ""
            """
            if let output = runOsaScript(script), !output.isEmpty {
                let parts = output.components(separatedBy: "|||")
                if parts.count >= 5 {
                    let durationRaw = Double(parts[4].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                    let normalizedDuration = candidate.appName == "Spotify" && durationRaw > 1000 ? durationRaw / 1000.0 : durationRaw
                    let position = Double(parts[3].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                    let playing = parts[2].trimmingCharacters(in: .whitespacesAndNewlines) == "true"
                    guard !Task.isCancelled else { break }
                    let artworkData = fetchArtworkData(for: candidate.appName)
                    return IslandMediaSnapshot(
                        appName: candidate.appName,
                        title: parts[0],
                        artist: parts[1],
                        isPlaying: playing,
                        positionSeconds: position,
                        durationSeconds: normalizedDuration,
                        artworkData: artworkData
                    )
                }
            }
        }
        return IslandMediaSnapshot()
    }

    private nonisolated static func fetchArtworkData(for appName: String) -> Data? {
        if appName == "Spotify" {
            let urlScript = """
            tell application "Spotify"
                return artwork url of current track
            end tell
            """
            if let urlStr = runOsaScript(urlScript), let url = URL(string: urlStr) {
                return try? Data(contentsOf: url)
            }
            return nil
        }

        if appName == "Music" {
            let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("oneboard_music_art.dat")
            let artScript = """
            tell application "Music"
                if (count of artworks of current track) > 0 then
                    set artData to raw data of artwork 1 of current track
                    set fRef to open for access POSIX file "\(tempURL.path)" with write permission
                    set eof of fRef to 0
                    write artData to fRef
                    close access fRef
                    return "ok"
                end if
            end tell
            return ""
            """
            if runOsaScript(artScript) == "ok" {
                return try? Data(contentsOf: tempURL)
            }
        }
        return nil
    }

    private nonisolated static func runOsaScript(_ source: String) -> String? {
        let result = ProcessRunner.run(
            executablePath: "/usr/bin/osascript",
            arguments: ["-e", source],
            timeout: 5
        )
        guard !result.timedOut, result.exitCode == 0 else { return nil }
        return result.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

import AppKit
import CoreMedia
import CoreVideo
import Darwin
import os
@preconcurrency import ScreenCaptureKit

enum RemoteMacCaptureError: Error {
    case alreadyActive, unsafeSession, unsupportedSelection, invalidDisplay, streamInterrupted
}

/// One display, one picker transaction and one bounded capture queue per engine.
@MainActor
final class RemoteMacCapture {
    nonisolated fileprivate static let log = Logger(subsystem: "com.oneboard.remote", category: "capture")

    nonisolated static func shouldInterrupt(for status: SCFrameStatus) -> Bool {
        status == .stopped
    }

    var canFollowSpace: (() -> Bool)? { didSet { refreshHostVisibility() } }
    var onExclusionUpdated: (() -> Void)?
    var excludesEngineWindows: Bool { started && excludedProcesses.contains(getpid()) }
    private let screenCheck = RemoteScreenCheck()
    var canResume: Bool { screenCheck.allowed() }
    typealias Frame = @Sendable (CVPixelBuffer, CMTime) -> Void

    private var output: RemoteDisplayOutput?
    private var stream: SCStream?
    private var sourceSize = CGSize.zero
    private var displayRate = 0
    private var captureTarget: (quality: RemoteVideoQuality, fps: Int32) = (.p1080, 60)
    private var detailWork: Task<Void, Never>?

    func setCaptureProfile(quality: RemoteVideoQuality, maxFPS: Int32) {
        let clampedFPS = max(Int32(15), min(Int32(120), maxFPS))
        let request = (quality: quality, fps: clampedFPS)
        guard started, let stream, captureTarget != request else { return }
        captureTarget = request
        guard detailWork == nil else { return }
        detailWork = Task { [weak self, weak stream] in
            guard let self, let stream else { return }
            defer { if self.stream === stream { self.detailWork = nil } }
            repeat {
                let target = self.captureTarget
                guard let size = target.quality.size(width: Int(self.sourceSize.width), height: Int(self.sourceSize.height)),
                      self.stream === stream, self.output?.authorized == true, !Task.isCancelled else { return }
                do { try await stream.updateConfiguration(self.configuration(size, targetFPS: target.fps)) }
                catch {
                    let nsError = error as NSError
                    Self.log.error("updateConfiguration failed \(size.width, privacy: .public)x\(size.height, privacy: .public)@\(target.fps, privacy: .public) domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public)")
                    return
                }
                if self.captureTarget == target { break }
            } while !Task.isCancelled
        }
    }

    private var baseFilter: SCContentFilter?
    private var desktopFilter: SCContentFilter?
    private var showingHost = false
    private var activeDisplayID: CGDirectDisplayID?
    private var exclusionAnchor: NSPanel?
    private var filterWork: Task<Void, Never>?
    private var launcherLookup: Task<Void, Never>?
    private var lookup: Task<Void, Never>?
    private var excludedProcesses = Set<pid_t>()
    private var watch: RemoteMacSessionWatch?
    private var ready: ((CGDirectDisplayID) -> Void)?
    private var stopped: ((Error?) -> Void)?
    private var localPause = false
    private var started = false

    func present(onFrame: @escaping Frame, onReady: @escaping (CGDirectDisplayID) -> Void,
                 onStop: @escaping (Error?) -> Void) {
        guard let observer = prepare(onFrame, onReady, onStop, requiresTCC: false) else { return }
        let picker = SCContentSharingPicker.shared
        var options = SCContentSharingPickerConfiguration()
        options.allowedPickerModes = .singleDisplay
        options.allowsChangingSelectedContent = false
        picker.defaultConfiguration = options
        picker.maximumStreamCount = 1
        picker.add(observer)
        picker.isActive = true
        picker.present(using: .display)
    }

    private func ensureExclusionAnchor() {
        guard exclusionAnchor == nil, Bundle.main.bundleIdentifier != nil else { return }
        let anchor = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered,
                             defer: false)
        anchor.alphaValue = 0
        anchor.ignoresMouseEvents = true
        anchor.sharingType = .none
        anchor.hasShadow = false
        anchor.hidesOnDeactivate = false
        anchor.isReleasedWhenClosed = false
        anchor.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        exclusionAnchor = anchor
    }

    private func fetchShareableContentWithEngine() async -> SCShareableContent? {
        ensureExclusionAnchor()
        let pid = getpid()
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(50)) }
            guard !Task.isCancelled else { return nil }
            if let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
               content.applications.contains(where: { $0.processID == pid }) || attempt == 1 {
                return content
            }
        }
        return nil
    }

    func ensureEngineExclusionIfNeeded() {
        guard started, !excludesEngineWindows,
              let id = activeDisplayID, let observer = output, let capture = stream,
              lookup == nil, RemotePrivacyCurtain.isEnabled, CGPreflightScreenCaptureAccess() else { return }
        installEngineExclusion(displayID: id, observer: observer, capture: capture)
    }

    /// Only for a locally approved, still valid device grant resolved by full display UUID.
    /// A grant never substitutes for macOS screen capture permission and cannot open a TCC prompt.
    func resume(displayID: CGDirectDisplayID, onFrame: @escaping Frame,
                onReady: @escaping (CGDirectDisplayID) -> Void,
                onStop: @escaping (Error?) -> Void) {
        guard let observer = prepare(onFrame, onReady, onStop, requiresTCC: true) else { return }
        guard CGPreflightScreenCaptureAccess(), let uuid = RemoteMacSession.identifier(displayID),
              RemoteMacSession.display(for: uuid) == displayID else {
            interrupted(observer, RemoteMacCaptureError.unsafeSession)
            return
        }
        lookup = Task { [weak self, weak observer] in
            guard !Task.isCancelled, RemoteMacSession.usable, CGPreflightScreenCaptureAccess() else {
                if let observer { self?.interrupted(observer, RemoteMacCaptureError.unsafeSession) }
                return
            }
            let content = await self?.fetchShareableContentWithEngine()
            guard let self, let observer, self.output === observer, !Task.isCancelled else { return }
            self.lookup = nil
            guard RemoteMacSession.usable, CGPreflightScreenCaptureAccess(),
                  RemoteMacSession.display(for: uuid) == displayID, let content,
                  let display = content.displays.first(where: { $0.displayID == displayID }) else {
                self.interrupted(observer, RemoteMacCaptureError.invalidDisplay)
                return
            }
            let local = content.applications.filter {
                $0.processID == getpid() || $0.bundleIdentifier == "com.oneboard.mac"
            }
            self.excludedProcesses = Set(local.map(\.processID))
            let filter = SCContentFilter(display: display, excludingApplications: local, exceptingWindows: [])
            self.baseFilter = filter
            let engine = local.filter { $0.processID == getpid() }
            if !engine.isEmpty {
                self.desktopFilter = SCContentFilter(display: display, excludingApplications: engine, exceptingWindows: [])
            }
            self.selected(filter, by: observer, designated: displayID)
        }
    }

    // Never pass old frames through a change of audience. The system picker
    // retains its user-selected filter. Only trusted display capture is updated.
    func refreshHostVisibility() {
        guard started else { return }
        let allowed = canFollowSpace?() == true
        if !allowed { clearPanel() }
        guard let stream, let baseFilter, let desktopFilter else {
            updateVisibility()
            return
        }
        if showingHost != allowed { output?.setVisible(false) }
        guard filterWork == nil, showingHost != allowed else { return }
        filterWork = Task { [weak self, weak stream] in
            guard let self, let stream else { return }
            while !Task.isCancelled, self.stream === stream {
                let target = self.canFollowSpace?() == true
                if self.showingHost == target { break }
                do { try await stream.updateContentFilter(target ? desktopFilter : baseFilter) }
                catch {
                    if self.stream === stream { self.finish(error: error, notify: true) }
                    return
                }
                guard self.stream === stream else { return }
                self.showingHost = target
            }
            guard self.stream === stream else { return }
            self.filterWork = nil
            self.updateVisibility()
        }
    }

    func clearPanel() {
        launcherLookup?.cancel()
        launcherLookup = nil
    }

    // This lookup only frames the search UI. It cannot grant capture access.
    func includeLauncher(_ number: CGWindowID, on displayID: CGDirectDisplayID,
                         ready: @escaping @MainActor (CGRect) -> Void) {
        guard let stream, started, !localPause else { return }
        clearPanel()
        launcherLookup = Task { [weak self, weak stream] in
            for attempt in 0..<5 {
                if attempt > 0 { try? await Task.sleep(for: .milliseconds(120)) }
                guard !Task.isCancelled, let self, let stream, self.stream === stream, self.started,
                      self.canFollowSpace?() == true, self.output?.authorized == true, RemoteMacSession.usable else { return }
                guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
                      let display = content.displays.first(where: { $0.displayID == displayID }),
                      let window = content.windows.first(where: { $0.windowID == number }),
                      window.owningApplication?.processID == getppid(),
                      window.owningApplication?.bundleIdentifier == "com.oneboard.mac" else { continue }
                guard !Task.isCancelled, self.stream === stream, self.canFollowSpace?() == true else { return }
                let screen = display.frame
                let rect = screen.intersection(window.frame)
                guard self.stream === stream, !Task.isCancelled, !rect.isEmpty, !self.localPause else { return }
                ready(CGRect(x: (rect.minX - screen.minX) / screen.width,
                             y: (rect.minY - screen.minY) / screen.height,
                             width: rect.width / screen.width, height: rect.height / screen.height))
                return
            }
        }
    }

    private func prepare(_ frame: @escaping Frame, _ onReady: @escaping (CGDirectDisplayID) -> Void,
                         _ onStop: @escaping (Error?) -> Void, requiresTCC: Bool) -> RemoteDisplayOutput? {
        guard output == nil else { onStop(RemoteMacCaptureError.alreadyActive); return nil }
        guard RemoteMacSession.usable else { onStop(RemoteMacCaptureError.unsafeSession); return nil }
        let observer = RemoteDisplayOutput(owner: self, frame: frame, requiresTCC: requiresTCC, screenCheck: screenCheck)
        output = observer
        ready = onReady
        stopped = onStop
        watch = RemoteMacSessionWatch(interrupt: { [weak self, weak observer] in
            guard let self, let observer else { return }
            self.interrupted(observer, RemoteMacCaptureError.unsafeSession)
        }, activation: { [weak self, weak observer] in
            guard let self, let observer, self.output === observer, self.started else { return }
            self.updateVisibility()
        }, spaceChanged: { [weak self, weak observer] in
            guard let self, let observer, self.output === observer else { return }
            guard self.started, !self.localPause, self.canFollowSpace?() == true else {
                self.interrupted(observer, RemoteMacCaptureError.unsafeSession)
                return
            }
            self.updateVisibility()
        })

        return observer
    }

    /// Pause before showing local consent UI. Do not resume until the UI has been dismissed.
    func setLocallyPaused(_ paused: Bool) {
        localPause = paused
        updateVisibility()
    }

    func stop() { finish(error: nil, notify: false) }

    private func updateVisibility() {
        guard started, let output else { return }
        guard RemoteMacSession.usable, output.authorized else {
            interrupted(output, RemoteMacCaptureError.unsafeSession)
            return
        }
        let app = NSWorkspace.shared.frontmostApplication
        let localUI = app?.processIdentifier == getpid() ||
            (app?.bundleIdentifier == "com.oneboard.mac" && canFollowSpace?() != true)
        let excluded = app.map { excludedProcesses.contains($0.processIdentifier) } == true
        if localPause || filterWork != nil || (localUI && !excluded) {
            output.setVisible(false)
        } else if RemoteMacSession.isProtected(app) {
            interrupted(output, RemoteMacCaptureError.unsafeSession)
        } else {
            output.setVisible(true)
        }
    }

    private func configuration(_ size: (width: Int, height: Int), targetFPS: Int32 = 60) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = size.width
        config.height = size.height
        let fps = max(Int32(15), min(targetFPS, displayRate > 0 ? Int32(displayRate) : targetFPS))
        // Follow the compositor when the panel refresh rate matches or trails the target.
        config.minimumFrameInterval = displayRate > 0 && displayRate <= Int(fps)
            ? .zero : CMTime(value: 1, timescale: fps)
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.queueDepth = 3
        config.preservesAspectRatio = true
        config.showsCursor = true
        config.capturesAudio = false
        config.captureMicrophone = false
        return config
    }

    fileprivate func selected(_ filter: SCContentFilter, by observer: RemoteDisplayOutput,
                              designated: CGDirectDisplayID? = nil) {
        guard output === observer else { return }
        guard stream == nil, filter.style == .display, RemoteMacSession.usable, observer.authorized,
              (designated != nil) == observer.requiresTCC else {
            interrupted(observer, RemoteMacCaptureError.unsupportedSelection)
            return
        }
        let id: CGDirectDisplayID
        if let designated {
            id = designated
        } else if #available(macOS 15.2, *) {
            guard filter.includedDisplays.count == 1, let display = filter.includedDisplays.first else {
                interrupted(observer, RemoteMacCaptureError.unsupportedSelection)
                return
            }
            id = display.displayID
        } else {
            // Older filters have no display ID. Never guess between multiple displays.
            var count: UInt32 = 0
            guard CGGetActiveDisplayList(0, nil, &count) == .success, count == 1 else {
                interrupted(observer, RemoteMacCaptureError.unsupportedSelection)
                return
            }
            id = CGMainDisplayID()
        }
        guard let bounds = RemoteMacSession.bounds(id), bounds.size == filter.contentRect.size else {
            interrupted(observer, RemoteMacCaptureError.invalidDisplay)
            return
        }

        let scale = CGFloat(filter.pointPixelScale)
        let pixels = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        guard pixels.width >= 2, pixels.height >= 2,
              pixels.width <= CGFloat(Int32.max), pixels.height <= CGFloat(Int32.max),
              let size = RemoteVideoQuality.p1080.size(width: Int(pixels.width), height: Int(pixels.height)) else {
            interrupted(observer, RemoteMacCaptureError.invalidDisplay)
            return
        }
        displayRate = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }?.maximumFramesPerSecond ?? 0
        sourceSize = pixels
        let config = configuration(size, targetFPS: captureTarget.fps)
        let capture = SCStream(filter: filter, configuration: config, delegate: observer)
        do {
            try capture.addStreamOutput(observer, type: .screen, sampleHandlerQueue: observer.queue)
        } catch {
            interrupted(observer, error)
            return
        }
        stream = capture
        capture.startCapture { [weak self, weak observer, weak capture] error in
            DispatchQueue.main.async {
                guard let capture else { return }
                guard let self, let observer, self.output === observer, self.stream === capture else {
                    if error == nil { capture.stopCapture(completionHandler: nil) }
                    return
                }
                guard error == nil, RemoteMacSession.bounds(id) == bounds, RemoteMacSession.usable,
                      observer.authorized else {
                    self.interrupted(observer, error ?? RemoteMacCaptureError.invalidDisplay)
                    return
                }
                let notify = self.ready
                self.ready = nil
                self.activeDisplayID = id
                self.started = true
                notify?(id)
                guard self.output === observer else { return }
                self.refreshHostVisibility()
                self.updateVisibility()
                if self.baseFilter == nil, RemotePrivacyCurtain.isEnabled, CGPreflightScreenCaptureAccess() {
                    self.installEngineExclusion(displayID: id, observer: observer, capture: capture)
                }
            }
        }
    }

    private func installEngineExclusion(displayID: CGDirectDisplayID,
                                        observer: RemoteDisplayOutput,
                                        capture: SCStream) {
        lookup?.cancel()
        lookup = Task { [weak self, weak observer, weak capture] in
            let content = await self?.fetchShareableContentWithEngine()
            guard let self, let observer, let capture, self.output === observer, self.stream === capture,
                  !Task.isCancelled else { return }
            self.lookup = nil
            guard let content,
                  let display = content.displays.first(where: { $0.displayID == displayID }) else { return }
            let local = content.applications.filter {
                $0.processID == getpid() || $0.bundleIdentifier == "com.oneboard.mac"
            }
            let engine = local.filter { $0.processID == getpid() }
            guard !engine.isEmpty else { return }
            let base = SCContentFilter(display: display, excludingApplications: local, exceptingWindows: [])
            let desktop = SCContentFilter(display: display, excludingApplications: engine, exceptingWindows: [])
            let follow = self.canFollowSpace?() == true
            do {
                try await capture.updateContentFilter(follow ? desktop : base)
            } catch {
                return
            }
            guard self.output === observer, self.stream === capture, !Task.isCancelled else { return }
            self.excludedProcesses = Set(local.map(\.processID))
            self.baseFilter = base
            self.desktopFilter = desktop
            self.showingHost = follow
            self.onExclusionUpdated?()
        }
    }

    fileprivate func interrupted(_ observer: RemoteDisplayOutput, _ error: Error?) {
        guard output === observer else { return }
        finish(error: error, notify: true)
    }

    private func finish(error: Error?, notify: Bool) {
        guard let observer = output else { return }
        observer.close()
        output = nil
        lookup?.cancel()
        lookup = nil
        launcherLookup?.cancel()
        launcherLookup = nil
        detailWork?.cancel()
        detailWork = nil
        captureTarget = (.p1080, 60)
        filterWork?.cancel()
        filterWork = nil
        showingHost = false
        activeDisplayID = nil
        desktopFilter = nil
        baseFilter = nil
        exclusionAnchor?.orderOut(nil)
        exclusionAnchor?.close()
        exclusionAnchor = nil
        excludedProcesses.removeAll()
        let callback = stopped
        ready = nil
        stopped = nil
        watch = nil
        localPause = false
        started = false
        if !observer.requiresTCC {
            let picker = SCContentSharingPicker.shared
            picker.remove(observer)
            picker.isActive = false
        }
        if let capture = stream {
            stream = nil
            try? capture.removeStreamOutput(observer, type: .screen)
            capture.stopCapture(completionHandler: nil)
        }
        if notify { callback?(error) }
    }
}

// Input and video may reach the same system preflight concurrently. Only
// callers already waiting on that check share its result. Never cache access.
private final class RemoteScreenCheck: @unchecked Sendable {
    private final class Request {
        let ready = DispatchGroup()
        var result = false
        init() { ready.enter() }
    }
    private let lock = NSLock()
    private var active: Request?

    func allowed() -> Bool {
        let (request, start) = lock.withLock { () -> (Request, Bool) in
            if let active { return (active, false) }
            let next = Request()
            active = next
            return (next, true)
        }
        if start {
            let result = CGPreflightScreenCaptureAccess()
            lock.withLock {
                active = nil
                request.result = result
            }
            request.ready.leave()
        } else {
            request.ready.wait()
        }
        return request.result
    }
}

/// Separate observer for each presentation. Late system callbacks cannot approve another request.
private final class RemoteDisplayOutput: NSObject, SCContentSharingPickerObserver, SCStreamOutput,
                                         SCStreamDelegate, @unchecked Sendable {
    weak var owner: RemoteMacCapture?
    let queue = DispatchQueue(label: "com.oneboard.remote.capture", qos: .userInitiated)
    private let lock = NSLock()
    private var callback: RemoteMacCapture.Frame?
    private var visibleAfter: UInt64?
    let requiresTCC: Bool
    private let screenCheck: RemoteScreenCheck
    var authorized: Bool { !requiresTCC || screenCheck.allowed() }

    init(owner: RemoteMacCapture, frame: @escaping RemoteMacCapture.Frame, requiresTCC: Bool, screenCheck: RemoteScreenCheck) {
        self.screenCheck = screenCheck
        self.owner = owner
        self.callback = frame
        self.requiresTCC = requiresTCC
    }

    func setVisible(_ visible: Bool) {
        lock.withLock {
            if !visible {
                visibleAfter = nil
            } else if visibleAfter == nil {
                visibleAfter = mach_absolute_time()
            }
        }
    }

    func close() {
        lock.withLock {
            callback = nil
            visibleAfter = nil
        }
    }

    private func interrupt(_ error: Error?) {
        close()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.owner?.interrupted(self, error)
        }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        interrupt(nil)
    }

    func contentSharingPickerStartDidFailWithError(_ error: Error) { interrupt(error) }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter,
                              for stream: SCStream?) {
        guard stream == nil else { interrupt(RemoteMacCaptureError.unsupportedSelection); return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.owner?.selected(filter, by: self)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let nsError = error as NSError
        RemoteMacCapture.log.error("stream stopped domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public)")
        interrupt(error)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let list = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let metadata = list.first, let raw = metadata[.status] as? Int,
              let status = SCFrameStatus(rawValue: raw) else { return }
        switch status {
        case .complete: break
        case .idle, .started, .blank, .suspended: return
        case .stopped:
            RemoteMacCapture.log.error("stream reported SCFrameStatus.stopped")
            interrupt(RemoteMacCaptureError.streamInterrupted)
            return
        @unknown default: return
        }
        guard RemoteMacSession.usable, authorized else {
            interrupt(RemoteMacCaptureError.unsafeSession)
            return
        }
        guard let buffer = sampleBuffer.imageBuffer, let time = metadata[.displayTime] as? NSNumber,
              sampleBuffer.presentationTimeStamp.isNumeric else { return }
        let send = lock.withLock { () -> RemoteMacCapture.Frame? in
            guard let visibleAfter, time.uint64Value >= visibleAfter else { return nil }
            return callback
        }
        send?(buffer, sampleBuffer.presentationTimeStamp)
    }
}

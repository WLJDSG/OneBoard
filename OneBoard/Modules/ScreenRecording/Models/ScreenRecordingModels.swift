import CoreGraphics
import Foundation

struct ScreenRecordingConfig: Equatable {
    var region: CGRect = .zero
    var screenDisplayID: CGDirectDisplayID = CGMainDisplayID()
    var captureSystemAudio: Bool = true
    var captureMicrophone: Bool = false
    var showKeystrokes: Bool = false
    var fps: Int = 60
}

enum ScreenRecordingState: Equatable {
    case idle
    case selecting
    case preparing(CGRect)
    case recording(startedAt: Date)
    case finishing

    var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }
}

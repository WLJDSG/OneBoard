import Foundation

/// A pure read-only operation. Neither entry point accesses the clipboard or external services.
private struct TextSize: Decodable, Sendable {
    let text: String

    init(from decoder: Decoder) throws {
        let fields = try decoder.singleValueContainer().decode([String: String].self)
        guard fields.count == 1, let text = fields["text"], text.utf8.count <= 4096 else {
            throw PluginAutomationError.invalidInput
        }
        self.text = text
    }

    var result: String { #"{"characters":\#(text.count),"utf8Bytes":\#(text.utf8.count)}"# }
}

@objc(ExampleTextSizeEntry)
public final class ExampleTextSizeEntry: NSObject, OneBoardNativePluginEntryPoint {
    @MainActor private var active = false
    @MainActor private lazy var jobs = PluginAutomationTasks()
    public required override init() { super.init() }

    @MainActor public func activate() { active = true }
    @MainActor public func deactivate() {
        active = false
        jobs.cancelAll()
    }

    @MainActor public func performAction(_ action: String, payloadJSON: String?) -> String? {
        guard active, action == "measure", let payloadJSON, payloadJSON.utf8.count <= 32 * 1024,
              let input = try? JSONDecoder().decode(TextSize.self, from: Data(payloadJSON.utf8)) else { return nil }
        return input.result
    }

    @MainActor public func performAutomation(_ requestID: String, requestJSON: String,
        beginCommit: @escaping @Sendable () -> Bool, completion: @escaping @Sendable (String) -> Void) {
        guard active else { completion(PluginAutomationError.denied.response); return }
        guard let request = try? PluginAutomationRequest<TextSize>.decode(requestJSON),
              request.actionID == "example.text_size" else {
            completion(PluginAutomationError.invalidInput.response)
            return
        }
        jobs.start(requestID, completion: completion) {
            try Task.checkCancellation()
            let result = request.arguments.result
            try Task.checkCancellation()
            return #"{"result":\#(result)}"#
        }
    }

    @MainActor public func cancelAutomation(_ requestID: String) { jobs.cancel(requestID) }
}

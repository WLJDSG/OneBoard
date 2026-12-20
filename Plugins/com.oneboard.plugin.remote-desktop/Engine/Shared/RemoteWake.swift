import Dispatch
import Foundation
import dnssd

/// A one-shot DNS-SD hint for an explicitly selected, paired Mac. Resolution
/// is not evidence of wake, availability, authentication or an unlocked session.
@MainActor
final class RemoteWake {
    // At most one outstanding operation across sessions. Retain its owner only
    // until the first reply, explicit cancellation or the four-second deadline.
    private static var current: RemoteWake?
    private static var nextAttempt: ContinuousClock.Instant?
    private var query: DNSServiceRef?
    private var expiry: Task<Void, Never>?

    static func eligible(_ device: SavedRemote) -> Bool {
        guard !device.host, device.wakeOnDemand == true,
              device.remotePublic.count == 32, device.signingPublic.count == 32,
              device.id.utf8.count == 32,
              device.id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { return false }
        return device.serviceName == "OneBoard · " + String(device.id.prefix(14))
    }

    /// Only for an explicit user connection, never discovery, retries or recovery.
    /// True means the OS accepted the resolve request, with no result implied.
    @discardableResult
    func attempt(_ device: SavedRemote) -> Bool {
        guard Self.eligible(device), Self.current == nil else { return false }
        let now = ContinuousClock.now
        if let next = Self.nextAttempt, now < next { return false }
        Self.nextAttempt = now.advanced(by: .seconds(15))

        // For a saved service the SDK specifies interface index zero. The
        // domain and service type are fixed, and no resolved address is used.
        var reference: DNSServiceRef?
        let result = DNSServiceResolve(
            &reference, DNSServiceFlags(kDNSServiceFlagsWakeOnResolve), 0,
            device.serviceName, "_ob-remote._tcp", "local.",
            { ref, _, _, _, _, _, _, _, _, _ in
                MainActor.assumeIsolated {
                    guard let owner = RemoteWake.current, owner.query == ref else { return }
                    owner.cancel()
                }
            }, nil
        )
        guard result == kDNSServiceErr_NoError, let reference else { return false }
        guard DNSServiceSetDispatchQueue(reference, DispatchQueue.main) == kDNSServiceErr_NoError else {
            DNSServiceRefDeallocate(reference)
            return false
        }
        query = reference
        Self.current = self
        expiry = Task { [weak self] in
            do { try await Task.sleep(until: now.advanced(by: .seconds(4)), clock: .continuous) }
            catch { return }
            self?.cancel()
        }
        return true
    }

    func cancel() {
        guard let reference = query else { return }
        query = nil
        expiry?.cancel()
        expiry = nil
        // DNS-SD requires deallocation on the same queue that receives replies.
        DNSServiceRefDeallocate(reference)
        Self.current = nil
    }
}

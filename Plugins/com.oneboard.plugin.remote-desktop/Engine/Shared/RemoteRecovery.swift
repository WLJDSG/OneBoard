import Foundation
import Network

/// Watch only an established, paired viewer. A network loss can schedule one
/// fresh authentication. Closing, backgrounding, or cancelling stops the watch.
@MainActor
final class RemoteRecovery {
    private var monitor: NWPathMonitor?
    private weak var owner: RemoteSession?
    private weak var current: RemoteLink?
    private var binding: SavedRemote?
    private var deadline: Task<Void,Never>?
    private var retry: Task<Void,Never>?
    private var lost = false
    private var initial: [NWInterface.InterfaceType]?
    private static let kinds: [NWInterface.InterfaceType] = [.wifi,.wiredEthernet,.cellular,.other]

    func watch(session:RemoteSession, link:RemoteLink, device:SavedRemote) {
        cancel()
        owner = session
        current = link
        binding = device
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            DispatchQueue.main.async {
                guard let self, let monitor, self.monitor === monitor else { return }
                self.changed(path)
            }
        }
        monitor.start(queue:.main)
    }
    private func changed(_ path:NWPath) {
        guard let owner, let binding else { cancel(); return }
        let up = path.status == .satisfied
        let kinds = Self.kinds.filter { path.usesInterfaceType($0) }
        if !lost, let link = current, !up || (initial != nil && initial != kinds) {
            lost = true
            owner.remove(link,"网络已变化，恢复后请重新验证身份。")
            owner.browse()
            deadline = Task { [weak self] in
                try? await Task.sleep(for:.seconds(90))
                if !Task.isCancelled { self?.cancel() }
            }
        }
        initial = kinds
        retry?.cancel()
        guard up, lost else { return }
        retry = Task { [weak self, weak owner] in
            try? await Task.sleep(for:.seconds(3))
            guard !Task.isCancelled, let self, let owner, self.lost else { return }
            self.cancel()
            guard owner.links.isEmpty, !owner.hosting, owner.savedPeers.contains(where:{ $0.id == binding.id })
            else { return }
            owner.connectCloud(binding, userInitiated: false)
        }
    }
    func disconnected(_ link:RemoteLink) {
        guard current === link, !lost else { return }
        if let path = monitor?.currentPath, path.status != .satisfied {
            current = nil
            lost = true
            deadline = Task { [weak self] in
                try? await Task.sleep(for:.seconds(90))
                if !Task.isCancelled { self?.cancel() }
            }
        } else { cancel() }
    }
    func cancel() {
        monitor?.cancel()
        monitor = nil
        retry?.cancel()
        retry = nil
        deadline?.cancel()
        deadline = nil
        initial = nil
        current = nil
        owner = nil
        binding = nil
        lost = false
    }
}

#if ONEBOARD_REMOTE_UI_TESTS
import Foundation
import Network

/// The test build only discovers its in-app loopback fixture. TLS, media,
/// input messages and file transfers still use the production transports.
@MainActor
enum MobileTestEndpoints {
    static let defaults = UserDefaults(suiteName: "com.oneboard.mobile.uitests")!
    private static var server: MobileFixture?
    private static var devices: [RemoteDevice] = []
    private static var available: [RemoteDevice] {
        guard let pin = server?.pinDevice else { return devices }
        return devices + [pin]
    }

    static func discover(_ session: RemoteSession) {
        guard ProcessInfo.processInfo.environment["ONEBOARD_TEST_SESSION"] == "1" else { return }
        if server != nil { session.nearby = available; return }
        do {
            server = try MobileFixture.startForTesting { [weak session] port, stall in
                guard let server else { return }
                devices = [("fixture", server.fixtureName, port),
                           ("stall", "OneBoard Pending", stall)].compactMap { id, name, number in
                    guard let value = NWEndpoint.Port(rawValue: number) else { return nil }
                    return RemoteDevice(id: id, name: name, endpoint: .hostPort(host: "127.0.0.1", port: value))
                }
                session?.nearby = available
            }
        } catch { session.status = "本机测试对端启动失败" }
    }
}
#endif

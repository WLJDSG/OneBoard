import AppKit
import Foundation

/// Owned by the settings window. Use disconnect() when closing the window.
/// This object never requests a subscription or creates any billing or TURN resource.
@MainActor
final class CloudflareProvisioner {
    private let configuration: CloudflareOAuthConfiguration?
    private var browser: CloudflareBrowser?
    private var transport: CloudflareTransport?
    private var expiry: Task<Void, Never>?
    private var busy = false

    init(configuration: CloudflareOAuthConfiguration?) {
        self.configuration = configuration
    }

    func authorize(from window: NSWindow) async throws -> [CloudflareAccount] {
        guard let configuration else { throw CloudflareSetupError.notConfigured }
        guard !busy else { throw CloudflareSetupError.busy }
        busy = true
        defer { busy = false }
        disconnect()
        let request = try CloudflareAuthorization(configuration)
        let browser = CloudflareBrowser(window)
        self.browser = browser
        do {
            let callback = try await browser.start(request)
            guard self.browser === browser else { throw CloudflareSetupError.cancelled }
            self.browser = nil
            let body = try request.exchangeBody(for: callback)
            let transport = CloudflareTransport()
            self.transport = transport
            let accounts = try await transport.authorize(body)
            guard self.transport === transport else { throw CloudflareSetupError.cancelled }
            expiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(600)) } catch { return }
                self?.disconnect()
            }
            return accounts
        } catch {
            disconnect()
            throw error
        }
    }

    func inspect(account: CloudflareAccount) async throws -> CloudflareReadiness {
        guard !busy else { throw CloudflareSetupError.busy }
        guard let transport else { throw CloudflareSetupError.authorizationRequired }
        busy = true
        defer { busy = false }
        let status = try await transport.inspect(account: account)
        guard self.transport === transport else { throw CloudflareSetupError.cancelled }
        return status
    }

    func deployInvitations(account: CloudflareAccount, template: URL, ownerDeviceID: String,
                           ownerPublicKey: String, approved: Bool) async throws -> URL {
        guard approved else { throw CloudflareSetupError.approvalRequired }
        guard !busy else { throw CloudflareSetupError.busy }
        guard let digest = configuration?.templateSHA256 else { throw CloudflareSetupError.notConfigured }
        guard let transport else { throw CloudflareSetupError.authorizationRequired }
        busy = true
        defer {
            busy = false
            disconnect()
        }
        let package = try await InvitationPackage.prepare(
            folder: template, expectedHash: digest, accountID: account.id,
            ownerDeviceID: ownerDeviceID, ownerPublicKey: ownerPublicKey
        )
        guard self.transport === transport else { throw CloudflareSetupError.cancelled }
        let endpoint = try await transport.deploy(package, account: account)
        guard self.transport === transport else { throw CloudflareSetupError.cancelled }
        return endpoint
    }

    func disconnect() {
        browser?.cancel()
        browser = nil
        expiry?.cancel()
        expiry = nil
        if let transport {
            self.transport = nil
            Task { await transport.invalidate() }
        }
    }
}

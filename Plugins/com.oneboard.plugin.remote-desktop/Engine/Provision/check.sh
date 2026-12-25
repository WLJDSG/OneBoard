#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../../.." && pwd)"
work="$repo/.build-work/remote/ProvisionChecks"
mkdir -p "$work"
node "$here/../../Cloudflare/stage.mjs" --invitation-only
cat > "$work/ProvisionChecks.swift" <<'SWIFT'
import CryptoKit
import Foundation

@main
struct ProvisionChecks {
    static func main() async throws {
        let callback = URL(string: "https://callback.example.invalid/oneboard/remote")!
        let client = CloudflareOAuthConfiguration(clientID: "test-only-client", callback: callback,
                                                  scopes: ["test.read"], templateSHA256: nil)
        let grant = try CloudflareAuthorization(client)
        let other = try CloudflareAuthorization(client)
        precondition(grant.verifier != other.verifier && grant.state != other.state)
        precondition(grant.verifier.count == 43 && !grant.url.absoluteString.contains(grant.verifier))
        precondition(grant.url.host == "dash.cloudflare.com" && grant.url.path == "/oauth2/auth")
        let pass = callback.absoluteString + "?state=" + grant.state + "&code=tmp%2Bvalue%26tail"
        let form = try grant.exchangeBody(for: URL(string: pass)!)
        precondition(String(decoding: form, as: UTF8.self).contains("code=tmp%2Bvalue%26tail"))
        for invalid in [
            pass.replacingOccurrences(of: "callback.example", with: "another.example"),
            pass.replacingOccurrences(of: "/remote?", with: "/remote/extra?"),
            pass.replacingOccurrences(of: "https:", with: "http:"),
            pass.replacingOccurrences(of: grant.state, with: other.state),
            pass + "&state=" + grant.state, pass + "&code=second", pass + "#fragment", pass + "&error=access_denied"
        ] {
            do {
                _ = try grant.exchangeBody(for: URL(string: invalid)!)
                fatalError("Unexpected callback acceptance")
            } catch CloudflareSetupError.invalidCallback {}
        }
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let pinned = try await Task.detached {
            try String(contentsOf: folder.appendingPathComponent("template.sha256"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
        let owner = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let account = CloudflareAccount(id: String(repeating: "1", count: 32), name: "offline")
        let device = UUID().uuidString
        let pack = try await InvitationPackage.prepare(folder: folder, expectedHash: pinned, accountID: account.id,
                                                       ownerDeviceID: device, ownerPublicKey: owner)
        precondition(pack.body.range(of: Data("ACCOUNT_LEDGER".utf8)) != nil)
        precondition(pack.body.range(of: Data("new_sqlite_classes".utf8)) != nil)
        let localID = String(repeating: "2", count: 32)
        let address = URL(string: "https://" + pack.scriptName + ".sample.workers.dev")!
        let binding = PersonalServiceBinding(accountID: account.id, ownerID: localID, endpoint: address, version: 1)
        try binding.validate(owner: localID)
        do {
            try binding.validate(owner: String(repeating: "3", count: 32))
            fatalError("Wrong signing identity")
        } catch PersonalServiceStore.Failure.identityChanged {}
        do {
            let wrong = PersonalServiceBinding(accountID: String(repeating: "4", count: 32),
                                               ownerID: localID, endpoint: address, version: 1)
            try wrong.validate(owner: localID)
            fatalError("Wrong deployment")
        } catch PersonalServiceStore.Failure.identityChanged {}
        // Option A: manual self-deployed Worker binding checks.
        let manualAcct = PersonalServiceBinding.manualAccountID(for: localID)
        precondition(manualAcct.utf8.count == 32 && manualAcct == PersonalServiceBinding.manualAccountID(for: localID))
        let manualNormalized = PersonalServiceBinding.normalizedEndpoint(from: "  https://My-Remote.Example.workers.dev/  ")
        precondition(manualNormalized?.absoluteString == "https://my-remote.example.workers.dev")
        precondition(PersonalServiceBinding.normalizedEndpoint(from: "http://my-remote.example.workers.dev") == nil)
        precondition(PersonalServiceBinding.normalizedEndpoint(from: "https://example.com") == nil)
        precondition(PersonalServiceBinding.normalizedEndpoint(from: "https://my-remote.example.workers.dev/path") == nil)
        let manualBinding = PersonalServiceBinding(accountID: manualAcct, ownerID: localID, endpoint: manualNormalized!, version: 1, manual: true)
        try manualBinding.validate(owner: localID)
        do {
            try manualBinding.validate(owner: String(repeating: "3", count: 32))
            fatalError("Manual binding accepted wrong owner")
        } catch PersonalServiceStore.Failure.identityChanged {}
        do {
            let oauthWrongPrefix = PersonalServiceBinding(accountID: manualAcct, ownerID: localID, endpoint: manualNormalized!, version: 1)
            try oauthWrongPrefix.validate(owner: localID)
            fatalError("OAuth binding skipped prefix check")
        } catch PersonalServiceStore.Failure.identityChanged {}
        do {
            _ = try await InvitationPackage.prepare(folder: folder, expectedHash: String(repeating: "0", count: 64),
                                                     accountID: account.id, ownerDeviceID: device, ownerPublicKey: owner)
            fatalError("Untrusted package")
        } catch CloudflareSetupError.templateRejected {}
        let setup = CloudflareProvisioner(configuration: nil)
        for approved in [false, true] {
            do {
                _ = try await setup.deployInvitations(account: account, template: folder, ownerDeviceID: device,
                                                       ownerPublicKey: owner, approved: approved)
                fatalError("Deployment should not start")
            } catch let error as CloudflareSetupError {
                precondition(error == (approved ? .notConfigured : .approvalRequired))
            }
        }
    }
}
SWIFT
nice -n 10 xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx15.0" -parse-as-library \
    "$here"/Cloudflare*.swift "$here/InvitationPackage.swift" "$here/PersonalServiceStore.swift" \
    "$here/../Cloud/RemoteMailbox.swift" "$here/../Cloud/SignalingEndpointResolver.swift" "$here/../Cloud/WorkerTransport.swift" \
    "$work/ProvisionChecks.swift" -o "$work/ProvisionChecks"
"$work/ProvisionChecks" "$repo/.build-work/remote/WorkerInvitation"
echo "Cloudflare provisioning offline checks passed."

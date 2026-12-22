import Darwin
import Foundation
import Security

package struct PeerIdentity: Sendable {
    package let identifier: String
    package let team: String
    package let pid: pid_t
    package let executable: URL
    private let hardened: Bool
    private let unsafeEntitlements: Bool

    package static let tokenSize = MemoryLayout<audit_token_t>.size

    /// 用内核给出的完整审计令牌查询运行代码，不能用进程名或 PID 代替。
    private static func token(_ fd: Int32) throws -> audit_token_t {
        var peer = audit_token_t()
        var size = socklen_t(tokenSize)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &peer, &size) == 0, Int(size) == tokenSize,
              sameLogin(peer) else { throw LocalTransportFailure.unauthorized }
        return peer
    }

    private static func sameLogin(_ peer: audit_token_t) -> Bool {
        var local = audit_token_t()
        var count = mach_msg_type_number_t(tokenSize / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_AUDIT_TOKEN), $0, &count)
            }
        }
        return result == KERN_SUCCESS && Int(count) == capacity && peer.val.5 > 1
            && peer.val.1 == geteuid() && peer.val.3 == getuid()
            && peer.val.0 == local.val.0 && peer.val.6 == local.val.6
    }

    /// 普通管道没有可核验来源。仅当两个方向都由同一个直接上游持有时传送内核证明。
    package static func standardStreamProof() -> Data {
        if var input = try? token(STDIN_FILENO), var output = try? token(STDOUT_FILENO),
           input.val.5 == getppid(), memcmp(&input, &output, tokenSize) == 0 {
            return Data(bytes: &input, count: tokenSize)
        }
        return Data(count: tokenSize)
    }

    private static func inspect(_ token: audit_token_t?) throws -> PeerIdentity {
        var code: SecCode?
        if var t = token {
            let attributes = [kSecGuestAttributeAudit as String: Data(bytes: &t, count: tokenSize)]
            guard SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &code) == errSecSuccess
            else { throw LocalTransportFailure.unauthorized }
        } else {
            guard SecCodeCopySelf([], &code) == errSecSuccess else { throw LocalTransportFailure.unauthorized }
        }
        var requirement: SecRequirement?
        var staticCode: SecStaticCode?
        var dictionary: CFDictionary?
        guard let code,
              SecRequirementCreateWithString("anchor apple generic" as CFString, [], &requirement) == errSecSuccess,
              let requirement, SecCodeCheckValidity(code, [], requirement) == errSecSuccess,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &dictionary) == errSecSuccess,
              let fields = dictionary as? [String: Any],
              let identifier = fields[kSecCodeInfoIdentifier as String] as? String,
              let team = fields[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty,
              let executable = fields[kSecCodeInfoMainExecutable as String] as? URL,
              !identifier.isEmpty, identifier.utf8.count <= 160,
              identifier.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                  || (97...122).contains($0) || [45, 46, 95].contains($0) })
        else { throw LocalTransportFailure.unauthorized }
        let flags = (fields[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let entitlements = fields[kSecCodeInfoEntitlementsDict as String] as? [String: Any] ?? [:]
        let insecure = ["get-task-allow", "cs.disable-library-validation", "cs.allow-dyld-environment-variables",
                        "cs.allow-unsigned-executable-memory"].contains { entitlements["com.apple.security." + $0] as? Bool == true }
        return PeerIdentity(identifier: identifier, team: team, pid: token.map { pid_t($0.val.5) } ?? getpid(),
                            executable: executable.resolvingSymlinksInPath().standardizedFileURL,
                            hardened: flags & 0x10000 != 0, unsafeEntitlements: insecure)
    }

    package static func verify(_ fd: Int32, endpoint: LocalEndpoint, peerIsHost: Bool) throws -> PeerIdentity {
        let peer = try inspect(token(fd))
        let local = try inspect(nil)
        let (host, bridge) = peerIsHost ? (peer, local) : (local, peer)
        guard host.identifier == "com.oneboard.mac", host.team == bridge.team,
              bridge.identifier == host.identifier + ".mcp", bridge.hardened, !bridge.unsafeEntitlements,
              host.executable.path == endpoint.bundle.appendingPathComponent("Contents/MacOS/OneBoard").path,
              bridge.executable.path == endpoint.bundle.appendingPathComponent("Contents/Helpers/OneBoardMCP").path
        else { throw LocalTransportFailure.unauthorized }
        return peer
    }

    package static func verifiedClient(_ proof: Data) -> PeerIdentity? {
        guard proof.count == tokenSize else { return nil }
        let token = proof.withUnsafeBytes { $0.loadUnaligned(as: audit_token_t.self) }
        guard sameLogin(token), let client = try? inspect(token), client.hardened, !client.unsafeEntitlements,
              client.identifier != "com.oneboard.mac.mcp" else { return nil }
        return client
    }
}

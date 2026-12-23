import AppKit
import CryptoKit
import SwiftUI

/// The remote engine has its own process and window. It does not inherit the
/// plugin host's UI or OAuth tokens.
@MainActor
struct PersonalServiceView: View {
    @ObservedObject var session: RemoteSession
    @StateObject private var model = PersonalServiceModel()
    @State private var accountID = ""
    @State private var peerID = ""
    @State private var manualURL = ""
    @State private var copiedCommand = false
    @State private var showDeployParams = false
    @State private var confirmation: Confirmation?

    init(session: RemoteSession) { self.session = session }

    private enum Confirmation: Identifiable {
        case deploy(CloudflareAccount)
        case register(SavedRemote)
        case unbind(PersonalServiceBinding)

        var id: String {
            switch self {
            case .deploy(let account): return "account-" + account.id
            case .register(let peer): return "peer-" + peer.id
            case .unbind(let service): return "unbind-" + (service.endpoint.host ?? service.accountID)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                RemoteSectionHeader("邀请服务")
                RemoteCard {
                    VStack(alignment: .leading, spacing: 12) {
                        if model.loaded {
                            if let service = model.binding {
                                deviceSettings(service)
                            } else {
                                if model.canAuthorize {
                                    accountSettings
                                    Divider()
                                }
                                manualSettings
                            }
                        }
                        if let progress = model.progress {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(progress).font(.system(size: 13)).foregroundStyle(.secondary)
                            }
                        }
                        if let message = model.message {
                            note(message)
                        }
                    }
                    .padding(18)
                    .disabled(model.progress != nil)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                RemoteSectionHeader("备用中继")
                RemoteCard {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 13) {
                            RemoteIcon("arrow.triangle.branch")
                            Text("自动中继已关闭").font(.system(size: 14, weight: .medium))
                            Spacer()
                            Text("仅直连").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Text(verbatim: model.relayDescription)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 47)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                }
            }
        }
        .onAppear { model.load() }
        .onDisappear { model.disconnect() }
        .alert(item: $confirmation, content: alert)
    }

    @ViewBuilder private var accountSettings: some View {
        if model.accounts.isEmpty {
            note("使用个人账户传递加密邀请。配置需要脚本编辑权限，可能涉及账户里的其他 Worker。")
            Button("连接 Cloudflare") { model.signIn(from: NSApp.keyWindow) }
                .buttonStyle(RemotePrimaryButton())
        } else {
            Picker("账户", selection: $accountID) {
                Text("选择账户").tag("")
                ForEach(model.accounts, id: \.id) { account in
                    Text(verbatim: account.name + " · " + String(account.id.suffix(6))).tag(account.id)
                }
            }
            if let account = model.accounts.first(where: { $0.id == accountID }) {
                if model.inspected == account, let readiness = model.readiness {
                    if let domain = readiness.workerSubdomain {
                        note("将在 \(domain).workers.dev 下新建个人邀请服务。")
                        Button("创建邀请服务…") { confirmation = .deploy(account) }
                            .buttonStyle(RemotePrimaryButton())
                    } else {
                        note("无法确认 workers.dev 子域。请在 Cloudflare 检查子域设置和访问权限。")
                    }
                } else {
                    Button("检查服务") { model.inspect(account) }
                        .buttonStyle(RemoteSecondaryButton())
                }
            }
            Button("结束本次授权") {
                accountID = ""
                model.disconnect()
            }
            .buttonStyle(RemoteSecondaryButton())
        }
    }

    @ViewBuilder private var manualSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 13) {
                RemoteIcon("link.badge.plus")
                VStack(alignment: .leading, spacing: 2) {
                    Text("自部署个人 Worker").font(.system(size: 14, weight: .medium))
                    Text("免费、无需绑卡，仅转发加密信令").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                note("1. 在本机终端使用你的免费 Cloudflare 账号部署邀请 Worker（不启用 TURN 中继）。")
                note("2. 将部署输出的 https://<名称>.<子域>.workers.dev 地址填入下方并验证绑定。")
            }
            TextField("https://oneboard-remote.<你的子域>.workers.dev", text: $manualURL)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
            HStack(spacing: 10) {
                Button("验证并绑定") {
                    model.bindManual(rawURL: manualURL)
                }
                .buttonStyle(RemotePrimaryButton())
                .disabled(manualURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.ownerDeviceID.isEmpty)
                Button(copiedCommand ? "已复制部署命令" : "复制部署命令") {
                    let board = NSPasteboard.general
                    board.clearContents()
                    board.setString(model.manualDeployCommand(), forType: .string)
                    copiedCommand = true
                }
                .buttonStyle(RemoteSecondaryButton())
                .disabled(model.ownerDeviceID.isEmpty || model.ownerPublicKey.isEmpty)
            }
            if !model.ownerDeviceID.isEmpty {
                DisclosureGroup("查看本机公开部署参数", isExpanded: $showDeployParams) {
                    VStack(alignment: .leading, spacing: 8) {
                        paramRow("ACCOUNT_ID", model.manualAccountID)
                        paramRow("OWNER_DEVICE_ID", model.ownerDeviceID)
                        paramRow("OWNER_PUBLIC_KEY", model.ownerPublicKey)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RemotePalette.secondaryFill.opacity(0.65), in: .rect(cornerRadius: 8))
                    .padding(.top, 6)
                }
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            }
        }
    }

    private func paramRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: label).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Text(verbatim: value).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
        }
    }

    @ViewBuilder private func deviceSettings(_ service: PersonalServiceBinding) -> some View {
        HStack(spacing: 13) {
            RemoteIcon("network")
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: service.endpoint.host ?? "").font(.system(size: 14, weight: .medium)).textSelection(.enabled)
                Text(service.manual == true ? "已绑定自部署 Worker · 仅信令" : "已绑定个人邀请服务 · 仅信令")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            Button("解除绑定…", role: .destructive) { confirmation = .unbind(service) }
                .buttonStyle(RemoteSecondaryButton())
                .foregroundStyle(.red)
        }
        Divider()
        let online = session.savedPeers.filter { peer in
            session.hosting && peer.host && session.matchedConnectedLink(for: peer) != nil
        }
        if online.isEmpty {
            note("先向一台已配对设备共享本机，再授权它使用备用邀请。")
        } else {
            Picker("已连接的设备", selection: $peerID) {
                Text("选择设备").tag("")
                ForEach(online) { peer in
                    Text(verbatim: peer.name + " · " + String(peer.id.suffix(6))).tag(peer.id)
                }
            }
            if let peer = online.first(where: { $0.id == peerID }) {
                if let address = peer.worker {
                    if address == service.endpoint {
                        note("已绑定当前邀请服务。")
                        Button("重新发送服务地址") { session.offerWorker(address, to: peer) }
                            .buttonStyle(RemoteSecondaryButton())
                    } else {
                        note("设备已绑定其他邀请服务。")
                    }
                } else {
                    Button("授权这台设备…") { confirmation = .register(peer) }
                        .buttonStyle(RemotePrimaryButton())
                }
                if !RemoteSession.allowsCrossNetwork(peer.access) {
                    note("提示：请在「设备权限」中开启「允许跨网直连」以在蜂窝网络下生效。")
                }
            }
        }
    }

    private func note(_ value: String) -> some View {
        Text(verbatim: value).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func alert(_ action: Confirmation) -> Alert {
        switch action {
        case .deploy(let account):
            return Alert(title: Text("创建个人邀请服务？"),
                         message: Text("将在 \(account.name) 中新建 Worker 和存储空间。用量超过账户套餐额度可能产生费用。"),
                         primaryButton: .default(Text("创建服务")) { model.deploy(account) },
                         secondaryButton: .cancel())
        case .register(let peer):
            return Alert(title: Text("允许这台设备收发邀请？"),
                         message: Text("将向个人服务登记 \(peer.name) 的公钥及主控端身份。对方需在当前连接中确认服务地址。"),
                         primaryButton: .default(Text("登记并发送地址")) {
                             model.register(peer, session: session)
                         }, secondaryButton: .cancel())
        case .unbind(let service):
            return Alert(title: Text("解除绑定个人邀请服务？"),
                         message: Text("将从本机移除 \(service.endpoint.host ?? "") 的绑定，并清除已配对设备上关联的 Worker 地址。不会删除 Cloudflare 账户中的 Worker。"),
                         primaryButton: .destructive(Text("解除绑定")) {
                             model.unbind(session: session)
                         }, secondaryButton: .cancel())
        }
    }
}

@MainActor
private final class PersonalServiceModel: ObservableObject {
    @Published private(set) var accounts = [CloudflareAccount]()
    @Published private(set) var inspected: CloudflareAccount?
    @Published private(set) var readiness: CloudflareReadiness?
    @Published private(set) var binding: PersonalServiceBinding?
    @Published private(set) var loaded = false
    @Published private(set) var progress: String?
    @Published private(set) var message: String?
    @Published private(set) var ownerDeviceID = ""
    @Published private(set) var ownerPublicKey = ""
    @Published private(set) var manualAccountID = ""
    private let provisioner: CloudflareProvisioner
    private var task: Task<Void, Never>?
    let canAuthorize: Bool

    init() {
        let configuration = Self.configuration()
        canAuthorize = configuration != nil
        provisioner = CloudflareProvisioner(configuration: configuration)
    }

    private static func configuration() -> CloudflareOAuthConfiguration? {
        let info = Bundle.main.infoDictionary
        guard let client = info?["OneBoardCloudflareClientID"] as? String,
              let address = info?["OneBoardCloudflareCallback"] as? String, let callback = URL(string: address),
              let scopes = info?["OneBoardCloudflareScopes"] as? [String],
              let digest = info?["OneBoardCloudflareTemplateSHA256"] as? String,
              digest.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil else { return nil }
        let configuration = CloudflareOAuthConfiguration(
            clientID: client, callback: callback, scopes: scopes, templateSHA256: digest
        )
        return (try? CloudflareAuthorization(configuration)) == nil ? nil : configuration
    }

    var relayDescription: String {
        switch readiness?.relayStatus {
        case .activationRequired: return "当前账户需要先开通 Realtime。"
        case .subscriptionSeen: return "检测到订阅，尚无法核实账户全部中继用量。"
        case .unverified: return "无法确认 Realtime 订阅和账户用量。"
        case nil: return "未核实账户订阅和完整用量，连接仍使用直连。"
        }
    }

    private func perform(_ label: String, _ operation: @escaping @MainActor () async throws -> Void) {
        guard task == nil else { return }
        message = nil
        progress = label
        task = Task { [weak self] in
            do { try await operation() }
            catch {
                guard !Task.isCancelled else { return }
                self?.message = Self.description(error)
            }
            guard !Task.isCancelled else { return }
            self?.progress = nil
            self?.task = nil
        }
    }

    func manualDeployCommand() -> String {
        "bash Plugins/com.oneboard.plugin.remote-desktop/Cloudflare/deploy-personal.sh" +
            " --account-id \(manualAccountID)" +
            " --owner-device-id \(ownerDeviceID)" +
            " --owner-public-key \(ownerPublicKey)"
    }

    func load() {
        perform("正在读取邀请配置") { [self] in
            let key = try await RemoteVault.shared.identity().signer
            let pub = key.publicKey.rawRepresentation.remoteBase64URL
            let owner = WorkerMailbox.deviceID(key.publicKey.rawRepresentation)
            let saved = try await PersonalServiceStore.shared.load()
            if let saved {
                try saved.validate(owner: owner)
            }
            try Task.checkCancellation()
            ownerDeviceID = owner
            ownerPublicKey = pub
            manualAccountID = PersonalServiceBinding.manualAccountID(for: owner)
            binding = saved
            loaded = true
        }
    }

    func bindManual(rawURL: String) {
        guard binding == nil else { return }
        guard let address = PersonalServiceBinding.normalizedEndpoint(from: rawURL) else {
            message = "请输入有效的 https://<名称>.<子域>.workers.dev 地址。"
            return
        }
        perform("正在验证 Worker 所有权") { [self] in
            let signer = try await RemoteVault.shared.identity().signer
            let owner = WorkerMailbox.deviceID(signer.publicKey.rawRepresentation)
            let account = PersonalServiceBinding.manualAccountID(for: owner)
            let result = PersonalServiceBinding(accountID: account, ownerID: owner, endpoint: address, version: 1, manual: true)
            try result.validate(owner: owner)
            guard let transport = WorkerTransport(baseURL: address) else { throw MailboxFailure.invalidBinding }
            defer { transport.close() }
            do {
                _ = try await transport.login(deviceID: owner, key: signer)
            } catch MailboxFailure.authRequired, MailboxFailure.revoked {
                message = "Worker 拒绝了本机身份，请核对部署参数中的 ACCOUNT_ID、OWNER_DEVICE_ID 和 OWNER_PUBLIC_KEY。"
                return
            } catch {
                message = "无法连接到该 Worker，请确认地址正确、已完成部署且当前网络可访问 workers.dev。"
                return
            }
            try Task.checkCancellation()
            try await PersonalServiceStore.shared.save(result, owner: owner)
            binding = result
            message = "已验证并绑定个人邀请服务。"
        }
    }

    func unbind(session: RemoteSession) {
        guard let service = binding else { return }
        perform("正在解除绑定") { [self] in
            try await PersonalServiceStore.shared.clear()
            binding = nil
            session.clearWorkerEndpoint(service.endpoint)
            message = "已解除本机个人邀请服务绑定。"
        }
    }

    func signIn(from window: NSWindow?) {
        guard let window else { message = "请在远程桌面窗口中重新打开设置。"; return }
        perform("正在等待 Cloudflare 授权") { [self] in
            accounts = try await provisioner.authorize(from: window)
        }
    }

    func inspect(_ account: CloudflareAccount) {
        perform("正在检查子域和订阅") { [self] in
            readiness = try await provisioner.inspect(account: account)
            inspected = account
        }
    }

    func deploy(_ account: CloudflareAccount) {
        guard account == inspected, binding == nil, readiness?.workerSubdomain != nil,
              let resources = Bundle.main.resourceURL else { return }
        perform("正在创建并验证服务") { [self] in
            defer { clearAuthorization() }
            let signer = try await RemoteVault.shared.identity().signer
            let publicKey = signer.publicKey.rawRepresentation
            let owner = WorkerMailbox.deviceID(publicKey)
            let address = try await provisioner.deployInvitations(
                account: account, template: resources.appendingPathComponent("WorkerInvitation", isDirectory: true),
                ownerDeviceID: owner, ownerPublicKey: publicKey.remoteBase64URL, approved: true
            )
            let result = PersonalServiceBinding(accountID: account.id, ownerID: owner, endpoint: address, version: 1)
            try result.validate(owner: owner)
            guard let transport = WorkerTransport(baseURL: address) else { throw MailboxFailure.invalidBinding }
            defer { transport.close() }
            do {
                _ = try await transport.login(deviceID: owner, key: signer)
                try Task.checkCancellation()
                try await PersonalServiceStore.shared.save(result, owner: owner)
            } catch {
                throw CloudflareSetupError.deploymentUnconfirmed(InvitationPackage.name(accountID: account.id))
            }
            binding = result
        }
    }

    func register(_ peer: SavedRemote, session: RemoteSession) {
        guard let service = binding, session.hosting, peer.host,
              peer.worker == nil, peer.signingPublic.count == 32 else { return }
        perform("正在登记设备") { [self] in
            guard let link = session.matchedConnectedLink(for: peer) else {
                throw MailboxFailure.invalidBinding
            }
            try await PersonalServiceDevices.register(peer, service: service) {
                session.hosting && session.links.contains { $0 === link && $0.connected }
            }
            try Task.checkCancellation()
            guard session.hosting,
                  session.links.contains(where: { $0 === link && $0.connected }) else {
                message = "公钥已登记。设备已断开，请重新连接后再发送服务地址。"
                return
            }
            session.offerWorker(service.endpoint, to: peer)
            message = "公钥已登记，请在对方设备上确认邀请服务。"
        }
    }

    func disconnect() {
        task?.cancel()
        task = nil
        progress = nil
        clearAuthorization()
    }

    private func clearAuthorization() {
        provisioner.disconnect()
        accounts.removeAll()
        inspected = nil
        readiness = nil
    }

    private static func description(_ error: Error) -> String {
        if let issue = error as? CloudflareSetupError {
            switch issue {
            case .authorizationExpired, .authorizationRequired: return "授权已失效，请重新登录 Cloudflare。"
            case .cancelled: return "已取消授权。"
            case .notConfigured, .templateRejected: return "无法验证邀请模板，请检查应用版本。"
            case .insufficientScope: return "账户权限不足，无法配置邀请服务。"
            case .scriptConflict: return "发现同名服务，请在 Cloudflare 核对已有配置。"
            case .deploymentUnconfirmed(let name): return "无法确认部署结果。请先在 Cloudflare 检查 \(name)，避免重复创建。"
            case .activationRequired: return "账户尚未开通所需服务。"
            case .invalidCallback: return "未通过回调验证，请重新登录。"
            default: return "暂时无法连接 Cloudflare，请检查网络和账户权限。"
            }
        }
        if error is PersonalServiceStore.Failure { return "无法验证本机邀请配置，请检查钥匙串和设备身份。" }
        return "无法确认设备授权，请检查配对状态和当前连接。"
    }
}

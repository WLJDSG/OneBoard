import SwiftUI
import AVFoundation
import VisionKit

@MainActor
final class MobileOrientation: NSObject, UIApplicationDelegate {
    static var locked = false
    private static var previous: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return .all }
        return Self.locked ? .landscape : .allButUpsideDown
    }

    static func rotate(_ enabled: Bool, failed: @escaping @MainActor () -> Void) {
        guard UIDevice.current.userInterfaceIdiom == .phone, locked != enabled else { return }
        if !enabled { locked = false }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) else { return }
        if enabled {
            switch scene.interfaceOrientation {
            case .landscapeLeft: previous = .landscapeLeft
            case .landscapeRight: previous = .landscapeRight
            default: previous = .portrait
            }
        }
        locked = enabled
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: enabled ? .landscape : previous)) { _ in
            Task { @MainActor in
                if enabled && locked { locked = false; failed() }
            }
        }
    }
}

@main
struct OneBoardMobileApp: App {
    @UIApplicationDelegateAdaptor(MobileOrientation.self) private var orientation
    #if ONEBOARD_REMOTE_UI_TESTS
    init() {
        if ProcessInfo.processInfo.environment["ONEBOARD_TEST_SESSION"] == "1" {
            for key in ["remote.boardPins", "remote.shortcuts", "remote.toolsLeft", "remote.drag3"] {
                MobileTestEndpoints.defaults.removeObject(forKey: key)
            }
        }
    }
    var body: some Scene {
        WindowGroup { MobileRemoteRoot().scrollIndicators(.never).defaultAppStorage(MobileTestEndpoints.defaults) }
    }
    #else
    var body: some Scene { WindowGroup { MobileRemoteRoot().scrollIndicators(.never) } }
    #endif
}

@MainActor
private struct MobileRemoteRoot: View {
    @StateObject private var session = RemoteSession()
    @Environment(\.scenePhase) private var phase
    @State private var target = ""
    @State private var attempting = false

    var body: some View {
        ZStack {
            Group {
                if session.connected {
                    MobileWorkspace(session: session, target: target)
                } else {
                    MobilePairing(session: session, attempting: $attempting, target: $target)
                }
            }
            .allowsHitTesting(phase == .active)
            .accessibilityHidden(phase != .active)
            if phase != .active {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                    .overlay(Image(systemName: "lock.fill").font(.title).foregroundStyle(.secondary))
                    .accessibilityLabel("已暂停显示")
            }
        }
        .task { if !session.connected { session.browse() } }
        .onChange(of: phase) { _, phase in
            if phase != .active { session.releaseAll() }
            if phase == .background {
                attempting = false
                if session.connected { session.suspendViewer() } else { session.stop() }
            } else if phase == .active {
                session.resumeViewer()
                if !session.connected && !session.connecting && !attempting { session.browse() }
            }
        }
        .onChange(of: session.connected) { wasConnected, connected in
            attempting = false
            if wasConnected && !connected && phase == .active { session.browse() }
        }
        .onChange(of: session.connecting) { _, connecting in
            if !connecting {
                attempting = false
                if !session.connected && phase == .active { session.browse() }
            }
        }
    }
}

enum MobilePairCode {
    static func parse(_ source: String) -> String? {
        let prefix = "oneboard-remote:v1:"
        let value = source.hasPrefix(prefix) ? String(source.dropFirst(prefix.count)) : source
        guard value.utf8.count == 32 else { return nil }
        return PairingMaterial(value)?.code
    }
}

@MainActor
private struct MobilePairing: View {
    @ObservedObject var session: RemoteSession
    @Binding var attempting: Bool
    @Binding var target: String
    @State private var scanning = false
    @State private var editingDeviceName = false
    @State private var proposedName = ""
    @State private var forgotten: SavedRemote?
    @FocusState private var enteringCode: Bool
    private var remembered: [SavedRemote] { session.savedPeers.filter { !$0.host } }
    private var invitations: [RemoteDevice] {
        if RemoteShortCode.valid(session.pairingCode) {
            return session.pinTargets.count > 1 ? session.pinTargets : []
        }
        #if ONEBOARD_REMOTE_UI_TESTS
        return session.nearby.filter { !RemoteShortCode.isService($0.name) }
        #else
        return []
        #endif
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        enteringCode = false
                        scanning = true
                    } label: {
                        Label("扫码连接", systemImage: "qrcode.viewfinder")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 35)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("扫码配对")
                    HStack {
                        SecureField("6 位配对码", text: $session.pairingCode)
                            .accessibilityIdentifier("remote.code")
                            .font(.title3.monospacedDigit())
                            #if ONEBOARD_REMOTE_UI_TESTS
                            .keyboardType(ProcessInfo.processInfo.environment["ONEBOARD_TEST_PAIRING_CHOICE"] == nil
                                ? .asciiCapable : .asciiCapableNumberPad)
                            #else
                            .keyboardType(.asciiCapableNumberPad)
                            #endif
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($enteringCode)
                            .onChange(of: session.pairingCode) { _, code in
                                if let value = MobilePairCode.parse(code), value != code {
                                    session.pairingCode = value
                                } else if code.count > 64 {
                                    session.pairingCode = ""
                                }
                            }
                            .onSubmit { quickConnect() }
                        Button("连接") { quickConnect() }
                            .buttonStyle(.bordered).disabled(!valid || !invitations.isEmpty)
                            .accessibilityIdentifier("remote.quickConnect")
                    }.frame(minHeight: 42)
                } header: { Text("在同网 Mac 上点「添加设备」") } footer: {
                    if !attempting && !session.pairingCode.isEmpty && !valid {
                        Text("请输入 6 位数字，或重新扫码。")
                    } else if !attempting && MobilePairCode.parse(session.pairingCode) != nil {
                        Label("已读取配对码", systemImage: "checkmark.circle")
                    }
                }
                .disabled(attempting)
                if !invitations.isEmpty && !attempting {
                    Section {
                        ForEach(invitations) { device in
                            Button {
                                #if ONEBOARD_REMOTE_UI_TESTS
                                if ["fixture", "stall"].contains(device.id) {
                                    begin(name: device.name) {
                                        session.connect(device)
                                        if device.id == "stall", let link = session.viewer {
                                            session.deadline(link, seconds: 5)
                                        }
                                    }
                                    return
                                }
                                #endif
                                quickConnect(device)
                            } label: {
                                HStack {
                                    Label(device.name.replacingOccurrences(of: "OneBoard PIN · ", with: "OneBoard · "),
                                          systemImage: "desktopcomputer")
                                        .lineLimit(2).foregroundStyle(.primary)
                                    Spacer()
                                    Text("连接")
                                }.frame(minHeight: 38)
                            }
                            .accessibilityIdentifier("remote.nearby.\(device.id)")
                        }
                    } header: { Text("选择 Mac") }
                    .disabled(!valid)
                }
                if attempting || !session.status.isEmpty {
                    Section {
                        if !session.status.isEmpty { Text(session.status).font(.callout) }
                        if attempting {
                            Button("取消连接", role: .destructive) {
                                attempting = false
                                session.stop()
                                session.browse()
                            }
                        }
                    }
                }
                if !remembered.isEmpty {
                    Section {
                        ForEach(remembered) { peer in
                            Button {
                                enteringCode = false
                                target = peer.name
                                session.connectCloud(peer)
                                attempting = session.connecting
                            } label: {
                                HStack {
                                    Label(peer.displayName, systemImage: "desktopcomputer")
                                        .lineLimit(2).foregroundStyle(.primary)
                                    Spacer()
                                    Text("连接")
                                }.frame(minHeight: 38)
                            }
                            .accessibilityIdentifier("remote.saved")
                            .contextMenu {
                                if let wake = peer.wakeOnDemand {
                                    Button(wake ? "关闭按需唤醒" : "开启按需唤醒") {
                                        session.configureWake(peer, enabled: !wake)
                                    }
                                }
                            }
                            .swipeActions(allowsFullSwipe: false) {
                                Button("忘记", role: .destructive) { forgotten = peer }
                            }
                        }
                    } header: { Text("已记住的 Mac") }
                    .disabled(attempting)
                }
                if !attempting {
                    Button("重新查找") { session.status = ""; session.browse() }
                }
            }
            .scrollIndicators(.never)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("远程桌面")
            .toolbar {
                Button {
                    proposedName = RemoteSession.localDeviceName
                    editingDeviceName = true
                } label: { Image(systemName: "pencil.line") }
                    .accessibilityLabel("本机名称").disabled(attempting)
            }
            .alert("本机名称", isPresented: $editingDeviceName) {
                TextField("显示在 Mac 上的名称", text: $proposedName)
                Button("使用默认名称") { UserDefaults.standard.removeObject(forKey: "remote.deviceName") }
                Button("保存") {
                    if let name = RemoteSession.cleanName(proposedName) { UserDefaults.standard.set(name, forKey: "remote.deviceName") }
                }.disabled(RemoteSession.cleanName(proposedName) == nil || proposedName.count > 32)
                Button("取消", role: .cancel) {}
            }
            .alert("忘记这台 Mac？", isPresented: Binding(
                get: { forgotten != nil }, set: { if !$0 { forgotten = nil } }
            ), presenting: forgotten) { peer in
                Button("忘记", role: .destructive) { session.forget(peer) }
                Button("取消", role: .cancel) {}
            } message: { peer in
                Text("再次连接 \(peer.name) 时需要重新配对。")
            }
            .sheet(isPresented: $scanning) {
                QRSheet { code in
                    session.pairingCode = code
                    scanning = false
                    quickConnect()
                }
            }
        }
    }

    private var valid: Bool { session.isValidPairingCode }

    private func quickConnect(_ device: RemoteDevice? = nil) {
        begin(name: "Mac") { session.quickConnect(device) }
    }

    private func begin(name: String, action: () -> Void) {
        guard valid, !attempting else { return }
        enteringCode = false
        target = name
        action()
        attempting = session.connecting
    }
}

@MainActor
private struct QRSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var authorized: Bool?
    @State private var scanError: LocalizedStringKey?
    let accept: (String) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if let scanError {
                    ContentUnavailableView(scanError, systemImage: "qrcode")
                } else if let authorized {
                    if authorized && DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                        MobileScanner(accept: accept, failure: { scanError = $0 })
                    } else {
                        ContentUnavailableView("无法使用相机，请返回输入配对码", systemImage: "camera")
                    }
                } else { ProgressView() }
            }
            .navigationTitle("扫描 Mac 配对码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("取消") { dismiss() } }
            .task {
                guard DataScannerViewController.isSupported else { authorized = false; return }
                authorized = await AVCaptureDevice.requestAccess(for: .video)
            }
        }
    }
}

@MainActor
private struct MobileScanner: UIViewControllerRepresentable {
    let accept: (String) -> Void
    let failure: (LocalizedStringKey) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                recognizesMultipleItems: false)
        scanner.delegate = context.coordinator
        DispatchQueue.main.async { [weak scanner] in
            guard let scanner, scanner.delegate != nil else { return }
            do { try scanner.startScanning() }
            catch { failure("相机不可用，请返回输入配对码") }
        }
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.delegate = nil
        controller.stopScanning()
    }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let owner: MobileScanner
        init(owner: MobileScanner) { self.owner = owner }
        func dataScanner(_ scanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            scanner.stopScanning()
            owner.failure("相机不可用，请返回输入配对码")
        }
        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard scanner.isScanning else { return }
            for item in addedItems {
                guard case let .barcode(barcode) = item, let code = barcode.payloadStringValue else { continue }
                scanner.stopScanning()
                if let valid = MobilePairCode.parse(code) { owner.accept(valid) }
                else { owner.failure("二维码无效，请扫描 Mac 上的配对码") }
                return
            }
        }
    }
}

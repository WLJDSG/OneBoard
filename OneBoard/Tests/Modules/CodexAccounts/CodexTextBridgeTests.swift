import Foundation
import XCTest
@testable import OneBoardKit
@testable import OneBoardPersistence

final class CodexTextBridgeTests: XCTestCase {
    private func fixture(workspace: String = "workspace-a", expiry: Double = Date().timeIntervalSince1970 + 3600) throws -> (CodexAccountProfile, Data) {
        let profile = CodexAccountProfile(title: "test", email: "test@example.com", accountID: workspace)
        let payload = try JSONSerialization.data(withJSONObject: ["exp": expiry, "https://api.openai.com/auth": ["chatgpt_account_id": workspace]])
            .base64EncodedString().replacingOccurrences(of: "=", with: "")
        return (profile, try JSONSerialization.data(withJSONObject: ["tokens": ["account_id": workspace, "access_token": "header.\(payload).signature", "refresh_token": "must-never-transfer"]]))
    }
    func testSelectionSeparatesAccountsModelsAndLegacyProviders() {
        let id = UUID(); let selection = CodexModelSelection(accountID: id, model: "model:version")
        XCTAssertEqual(CodexModelSelection(selection.rawValue), selection)
        XCTAssertNil(CodexModelSelection(id.uuidString))
        XCTAssertNil(CodexModelSelection("codex:\(id):"))
        XCTAssertNil(CodexModelSelection("codex:bad:model"))
    }
    func testCredentialRejectsExpiryUnknownWorkspaceAndMismatch() throws {
        let (profile, data) = try fixture()
        XCTAssertEqual(try CodexTextCredential(profile: profile, data: data).workspaceID, "workspace-a")
        let (_, expired) = try fixture(expiry: 0)
        XCTAssertThrowsError(try CodexTextCredential(profile: profile, data: expired))
        var other = profile; other.accountID = "workspace-b"
        XCTAssertThrowsError(try CodexTextCredential(profile: other, data: data))
        other.accountID = nil
        XCTAssertThrowsError(try CodexTextCredential(profile: other, data: data))
    }
    func testMockProcessUsesIsolatedAccountAndAcceptsOnlyMatchingFinalText() throws {
        let (profile, data) = try fixture()
        let credential = try CodexTextCredential(profile: profile, data: data)
        try withMock { executable in
            let result = try CodexBridgeProcess().perform(executable: executable, credential: credential,
                selection: CodexModelSelection(accountID: profile.id, model: "test-model"), prompt: "hello", images: [])
            XCTAssertEqual(result.text, "你好")
            let models = try CodexBridgeProcess().perform(executable: executable, credential: credential, selection: nil, prompt: nil, images: []).models
            XCTAssertEqual(models.map(\.id), ["test-model"])
        }
    }
    func testCancelledProcessDoesNotContinue() throws {
        let (profile, data) = try fixture(); let process = CodexBridgeProcess(); process.cancel()
        try withMock { executable in
            XCTAssertThrowsError(try process.perform(executable: executable, credential: CodexTextCredential(profile: profile, data: data), selection: nil, prompt: nil, images: [])) { XCTAssertTrue($0 is CancellationError) }
        }
    }
    func testLiveConfiguredAccountsWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["ONEBOARD_CODEX_LIVE_TEST"] == "1" else {
            throw XCTSkip("真实账号验收仅在显式指定时运行")
        }
        try DatabaseManager.shared.initializeOneBoard()
        let profiles = CodexAccountStore.shared.profiles
        guard !profiles.isEmpty else { throw XCTSkip("本机没有可验收的已登录账号") }
        var verified = 0
        for profile in profiles {
            let models = try await CodexTextBridge.models(accountID: profile.id)
            XCTAssertFalse(models.isEmpty)
            if verified == 0, let model = models.first {
                let text = try await CodexTextBridge.complete(selection: .init(accountID: profile.id, model: model.id), prompt: "Translate hello into Simplified Chinese. Return only the translation.")
                XCTAssertFalse(text.isEmpty)
                print("Codex live text request completed; output characters: \(text.count)")
            }
            verified += 1
        }
        print("Codex live account model catalogs verified: \(verified)")
    }

    private func withMock(_ operation: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oneboard-rpc-test-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("codex")
        let code = #"""
        #!/usr/bin/python3
        import sys,json,os
        assert 'oneboard-codex-' in os.environ['CODEX_HOME']
        assert 'OPENAI_API_KEY' not in os.environ
        assert not os.path.exists(os.path.join(os.environ['CODEX_HOME'],'auth.json'))
        def send(x): print(json.dumps(x),flush=True)
        for line in sys.stdin:
            r=json.loads(line);m=r['method'];p=r.get('params',{});result={}
            if 'id' not in r: continue
            if m=='initialize': result={'userAgent':'oneboard_text/0.153.4 (mock)'}
            elif m=='account/read': result={'account':None}
            elif m=='account/login/start':
                assert p['chatgptAccountId']=='workspace-a'
                assert 'refresh' not in json.dumps(p)
                result={'type':'chatgptAuthTokens'}
            elif m=='model/list': result={'data':[{'model':'test-model','displayName':'Test','hidden':False},{'model':'hidden','hidden':True}],'nextCursor':None}
            elif m=='thread/start':
                assert p['environments']==[] and p['ephemeral'] and p['model']=='test-model'
                assert p['config']['features.shell_tool']==False and p['config']['features.multi_agent']==False
                result={'thread':{'id':'t','ephemeral':True},'model':'test-model','instructionSources':[],'runtimeWorkspaceRoots':[],'sandbox':{'type':'readOnly','networkAccess':False}}
            elif m=='turn/start':
                result={'turn':{'id':'u'}}
                # 故意在 RPC 响应前发事件，确保调用层不会丢失结果。
                for tid,text,phase in [('other','错号','final_answer'),('t','过程说明','commentary'),('t','你好','final_answer')]:
                    send({'method':'item/completed','params':{'threadId':tid,'turnId':'u','item':{'type':'agentMessage','text':text,'phase':phase}}})
                send({'method':'turn/completed','params':{'threadId':'t','turn':{'id':'u','status':'completed'}}})
            send({'id':r['id'],'result':result})
        """#
        try Data(code.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        try operation(executable)
    }
}

import XCTest
@testable import OneBoardKit

@MainActor
final class LanDropServerTests: XCTestCase {
    func testPrivateLANIPv4AndInterfaceFiltering() {
        XCTAssertTrue(LanDropServer.isPrivateLANIPv4("192.168.1.23"))
        XCTAssertTrue(LanDropServer.isPrivateLANIPv4("10.0.0.5"))
        XCTAssertTrue(LanDropServer.isPrivateLANIPv4("172.16.0.1"))
        XCTAssertTrue(LanDropServer.isPrivateLANIPv4("172.31.255.254"))

        XCTAssertFalse(LanDropServer.isPrivateLANIPv4("172.15.0.1"))
        XCTAssertFalse(LanDropServer.isPrivateLANIPv4("172.32.0.1"))
        XCTAssertFalse(LanDropServer.isPrivateLANIPv4("127.0.0.1"))
        XCTAssertFalse(LanDropServer.isPrivateLANIPv4("169.254.1.1"))
        XCTAssertFalse(LanDropServer.isPrivateLANIPv4("8.8.8.8"))

        XCTAssertTrue(LanDropServer.isAllowedInterfaceName("en0"))
        XCTAssertTrue(LanDropServer.isAllowedInterfaceName("en5"))
        XCTAssertFalse(LanDropServer.isAllowedInterfaceName("utun0"))
        XCTAssertFalse(LanDropServer.isAllowedInterfaceName("awdl0"))
        XCTAssertFalse(LanDropServer.isAllowedInterfaceName("llw0"))
        XCTAssertFalse(LanDropServer.isAllowedInterfaceName("bridge0"))
        XCTAssertFalse(LanDropServer.isAllowedInterfaceName("lo0"))
    }

    func testSanitizeUploadFileNamePreventsPathTraversal() {
        XCTAssertEqual(LanDropServer.sanitizeUploadFileName("../../etc/passwd"), "passwd")
        XCTAssertEqual(LanDropServer.sanitizeUploadFileName("..\\..\\secret.txt"), "secret.txt")
        XCTAssertEqual(LanDropServer.sanitizeUploadFileName("."), "upload.bin")
        XCTAssertEqual(LanDropServer.sanitizeUploadFileName(".."), "upload.bin")
        XCTAssertEqual(LanDropServer.sanitizeUploadFileName(""), "upload.bin")
        XCTAssertEqual(LanDropServer.sanitizeUploadFileName("产品截图 2026.png"), "产品截图 2026.png")
    }

    func testLoopbackHTTPAuthManifestStreamingRangeUploadAndText() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("LanDropTests-\(UUID().uuidString)", isDirectory: true)
        let receiveDir = tempRoot.appendingPathComponent("recv", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let sampleURL = tempRoot.appendingPathComponent("sample-测试.bin")
        let samplePayload = Data("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".utf8)
        try samplePayload.write(to: sampleURL)

        var receivedFiles: [URL] = []
        var receivedTexts: [String] = []

        let server = LanDropServer(receiveDirectoryURL: receiveDir)
        server.onReceiveFile = { url in receivedFiles.append(url) }
        server.onReceiveText = { text in receivedTexts.append(text) }
        server.start(files: [sampleURL], text: "Hello OneBoard")
        defer { server.stop() }

        // 等待 NWListener 就绪并分配端口
        for _ in 0..<50 {
            if server.isRunning && server.port > 0 { break }
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        XCTAssertTrue(server.isRunning)
        XCTAssertGreaterThan(server.port, 0)

        let base = "http://127.0.0.1:\(server.port)"
        let token = server.token
        let session = URLSession(configuration: .ephemeral)

        // 1. 错误 Token 返回 404
        let (_, badResp) = try await session.data(from: URL(string: "\(base)/s/wrong-token")!)
        XCTAssertEqual((badResp as? HTTPURLResponse)?.statusCode, 404)

        // 2. 有效 H5 页面包含 execCommand 降级复制
        let (htmlData, htmlResp) = try await session.data(from: URL(string: "\(base)/s/\(token)")!)
        XCTAssertEqual((htmlResp as? HTTPURLResponse)?.statusCode, 200)
        let html = String(data: htmlData, encoding: .utf8) ?? ""
        XCTAssertTrue(html.contains("execCommand('copy')"))

        // 3. Manifest 返回共享清单
        let (manifestData, manifestResp) = try await session.data(from: URL(string: "\(base)/api/s/\(token)/manifest")!)
        XCTAssertEqual((manifestResp as? HTTPURLResponse)?.statusCode, 200)
        let manifestObj = try JSONSerialization.jsonObject(with: manifestData) as? [String: Any]
        XCTAssertEqual(manifestObj?["text"] as? String, "Hello OneBoard")
        let files = manifestObj?["files"] as? [[String: Any]] ?? []
        XCTAssertEqual(files.count, 1)
        let fileID = try XCTUnwrap(files.first?["id"] as? String)

        // 4. 全量下载与 Range 分片下载
        let (dlData, dlResp) = try await session.data(from: URL(string: "\(base)/api/s/\(token)/file/\(fileID)")!)
        XCTAssertEqual((dlResp as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(dlData, samplePayload)

        var rangeReq = URLRequest(url: URL(string: "\(base)/api/s/\(token)/file/\(fileID)")!)
        rangeReq.setValue("bytes=0-9", forHTTPHeaderField: "Range")
        let (rangeData, rangeResp) = try await session.data(for: rangeReq)
        XCTAssertEqual((rangeResp as? HTTPURLResponse)?.statusCode, 206)
        XCTAssertEqual(rangeData, Data("0123456789".utf8))

        // 5. 路径穿越拦截返回 404
        let (_, traversalResp) = try await session.data(from: URL(string: "\(base)/api/s/\(token)/file/../../etc/passwd")!)
        XCTAssertEqual((traversalResp as? HTTPURLResponse)?.statusCode, 404)

        // 6. 流式上传（带路径穿越前缀，验证净化与落盘内容）
        let uploadPayload = Data(repeating: 0xAB, count: 600_000)
        var upReq = URLRequest(url: URL(string: "\(base)/api/s/\(token)/upload?name=../../hello%20%E4%B8%AD%E6%96%87.bin")!)
        upReq.httpMethod = "POST"
        upReq.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (_, upResp) = try await session.upload(for: upReq, from: uploadPayload)
        XCTAssertEqual((upResp as? HTTPURLResponse)?.statusCode, 200)

        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(receivedFiles.count, 1)
        let savedURL = try XCTUnwrap(receivedFiles.first)
        XCTAssertEqual(savedURL.lastPathComponent, "hello 中文.bin")
        XCTAssertTrue(savedURL.path.hasPrefix(receiveDir.path))
        XCTAssertEqual(try Data(contentsOf: savedURL), uploadPayload)

        // 7. appendSharedFiles 动态追加文件而不更换 token
        let extraURL = tempRoot.appendingPathComponent("extra.txt")
        try Data("extra-content".utf8).write(to: extraURL)
        server.appendSharedFiles([extraURL])
        XCTAssertEqual(server.token, token)
        let (manifest2Data, _) = try await session.data(from: URL(string: "\(base)/api/s/\(token)/manifest")!)
        let manifest2Obj = try JSONSerialization.jsonObject(with: manifest2Data) as? [String: Any]
        let files2 = manifest2Obj?["files"] as? [[String: Any]] ?? []
        XCTAssertEqual(files2.count, 2)

        // 8. 文本接收
        var txtReq = URLRequest(url: URL(string: "\(base)/api/s/\(token)/text")!)
        txtReq.httpMethod = "POST"
        txtReq.httpBody = Data("验证码 654321".utf8)
        let (_, txtResp) = try await session.data(for: txtReq)
        XCTAssertEqual((txtResp as? HTTPURLResponse)?.statusCode, 200)

        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(receivedTexts, ["验证码 654321"])

        // 9. stop() 后立即拒绝旧会话链接
        server.stop()
        XCTAssertFalse(server.isRunning)
        do {
            let (_, afterStopResp) = try await session.data(from: URL(string: "\(base)/s/\(token)")!)
            XCTAssertNotEqual((afterStopResp as? HTTPURLResponse)?.statusCode, 200)
        } catch {
            // 连接被立即关闭/拒绝，符合预期
        }
    }
}

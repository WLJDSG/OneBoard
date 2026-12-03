import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import OneBoardKit

final class StagedFileBatchProcessorTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("OneBoardBatchTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
        try super.tearDownWithError()
    }

    func testCreateZipArchiveProducesNonEmptyZip() async throws {
        let f1 = tempDir.appendingPathComponent("a.txt")
        let f2 = tempDir.appendingPathComponent("b.txt")
        try "hello oneboard".write(to: f1, atomically: true, encoding: .utf8)
        try "batch zip test".write(to: f2, atomically: true, encoding: .utf8)

        let result = try await StagedFileBatchProcessor.createZipArchive(from: [f1, f2], destinationDir: tempDir)
        XCTAssertEqual(result.outputURLs.count, 1)
        XCTAssertTrue(result.outputURLs[0].pathExtension == "zip")
        XCTAssertGreaterThan(result.outputBytes, 0)
    }

    func testCreateZipArchiveHandlesFolderAndDuplicateBasenames() async throws {        let dirA = tempDir.appendingPathComponent("dirA", isDirectory: true)
        let dirB = tempDir.appendingPathComponent("dirB", isDirectory: true)
        let folder = tempDir.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let f1 = dirA.appendingPathComponent("note.txt")
        let f2 = dirB.appendingPathComponent("note.txt")
        let f3 = folder.appendingPathComponent("inside.txt")
        try "first".write(to: f1, atomically: true, encoding: .utf8)
        try "second".write(to: f2, atomically: true, encoding: .utf8)
        try "folder content".write(to: f3, atomically: true, encoding: .utf8)

        let result = try await StagedFileBatchProcessor.createZipArchive(from: [f1, f2, folder], destinationDir: tempDir)
        XCTAssertEqual(result.outputURLs.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.outputURLs[0].path))
        XCTAssertGreaterThan(result.outputBytes, 0)
    }

    /// 回归：早先从暂存目录用符号链接摆文件，`/usr/bin/zip` 会跳过链接，
    /// 打出只有空目录的包；用户双击解压后看起来什么都解不出来。
    /// 另一个坑是 Info-ZIP 3.0 没有 UNICODE_SUPPORT，中文名会被写成 `?`。
    func testZipArchiveContainsRealFileEntries() async throws {
        let source = tempDir.appendingPathComponent("归档测试.txt")
        try "zip payload".write(to: source, atomically: true, encoding: .utf8)

        let result = try await StagedFileBatchProcessor.createZipArchive(from: [source], destinationDir: tempDir)
        let archive = try XCTUnwrap(result.outputURLs.first)

        let unzipped = tempDir.appendingPathComponent("unzipped", isDirectory: true)
        try FileManager.default.createDirectory(at: unzipped, withIntermediateDirectories: true)
        _ = try runTool("/usr/bin/ditto", ["-x", "-k", archive.path, unzipped.path])

        // 归档内套一层与压缩包同名的文件夹，解压后不会和原文件同名覆盖。
        let extracted = unzipped.appendingPathComponent(archive.deletingPathExtension().lastPathComponent)
            .appendingPathComponent("归档测试.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: extracted.path), "解压后缺少文件：\(extracted.path)")
        XCTAssertEqual(try String(contentsOf: extracted, encoding: .utf8), "zip payload")
    }

    private func runTool(_ path: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "\(path) 执行失败")
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    func testConvertImageToJPEGAndStripEXIFMetadata() throws {
        let srcURL = tempDir.appendingPathComponent("sample.jpg")
        try writeSampleJPEGWithEXIF(to: srcURL)

        let converted = try StagedFileBatchProcessor.convertImages(from: [srcURL], format: .jpeg, quality: 0.65, destinationDir: tempDir)
        XCTAssertEqual(converted.outputURLs.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: converted.outputURLs[0].path))

        let stripped = try StagedFileBatchProcessor.stripImageMetadata(from: [srcURL], destinationDir: tempDir)
        XCTAssertEqual(stripped.outputURLs.count, 1)
        let outSource = CGImageSourceCreateWithURL(stripped.outputURLs[0] as CFURL, nil)!
        let props = CGImageSourceCopyPropertiesAtIndex(outSource, 0, nil) as? [CFString: Any]
        XCTAssertNil(props?[kCGImagePropertyGPSDictionary])
        let bytes = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: stripped.outputURLs[0].path)[.size] as? Int64)
        XCTAssertGreaterThan(bytes, 256, "清元数据不能只写出一二十字节的空壳文件")
    }

    /// 回归：早先把 EXIF/GPS/TIFF/IPTC 设成 `kCFNull`，PNG 与 HEIC 的 finalize 会直接失败，
    /// JPEG 则写出 20 字节的空壳却返回成功。清元数据应原样保持格式，并产出可解码的非空文件。
    func testStripMetadataKeepsPNGFormatAndWritesRealFile() throws {
        let srcURL = tempDir.appendingPathComponent("shot.png")
        try writeSamplePNGWithAlpha(to: srcURL)

        let stripped = try StagedFileBatchProcessor.stripImageMetadata(from: [srcURL], destinationDir: tempDir)
        let output = try XCTUnwrap(stripped.outputURLs.first)
        XCTAssertEqual(output.pathExtension, "png")

        let bytes = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int64)
        XCTAssertGreaterThan(bytes, 256)

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
        XCTAssertNotNil(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        // PNG 的 EXIF 字典里仍会有像素尺寸这类结构信息，这里只断言隐私字段被清掉。
        let exif = props?[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertNil(exif?[kCGImagePropertyExifDateTimeOriginal])
        XCTAssertNil(exif?[kCGImagePropertyExifLensModel])
        XCTAssertNil(props?[kCGImagePropertyGPSDictionary])
        XCTAssertNil(props?[kCGImagePropertyIPTCDictionary])
    }

    private func writeSampleJPEGWithEXIF(to url: URL) throws {
        let width = 64, height = 64
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(NSColor.systemBlue.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        let props: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 24.1477,
                kCGImagePropertyGPSLongitude: 120.6736,
            ]
        ]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    // MARK: - 编码能力与格式回退

    /// macOS 只能解码 WebP，不能写入；回退格式必须是系统真的能编码的，否则运行期仍会失败。
    func testPreferredAlphaFormatIsEncodable() {
        let preferred = StagedImageFormat.preferredAlphaFormat()
        XCTAssertTrue(preferred.canEncode, "\(preferred.rawValue) 无法编码")
        XCTAssertTrue(preferred.preservesAlpha)
        XCTAssertNotEqual(preferred, .jpeg)
        XCTAssertEqual(StagedImageFormat.supportedFormats().contains(.webp), StagedImageFormat.webp.canEncode)
    }

    /// 透明图转到 JPEG 会丢掉透明通道，必须自动换格式而不是产出黑底图。
    func testTransparentImageNeverConvertsToJPEG() throws {
        let srcURL = tempDir.appendingPathComponent("alpha.png")
        try writeSamplePNGWithAlpha(to: srcURL)

        let result = try StagedFileBatchProcessor.convertImages(from: [srcURL], format: .jpeg, quality: 0.8, destinationDir: tempDir)
        let output = try XCTUnwrap(result.outputURLs.first)
        XCTAssertNotEqual(output.pathExtension, "jpg")
        XCTAssertTrue(["heic", "png", "webp"].contains(output.pathExtension))
        XCTAssertTrue(result.summaryText.contains(StagedImageFormat.preferredAlphaFormat().rawValue))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: XCTFail("输出丢了透明通道")
        default: break
        }
    }

    /// 指定系统不支持的格式时按能力回退，并且摘要要写出实际格式。
    func testUnsupportedFormatFallsBackInsteadOfFailing() throws {
        let srcURL = tempDir.appendingPathComponent("plain.png")
        try writeSamplePNGWithAlpha(to: srcURL)

        let result = try StagedFileBatchProcessor.convertImages(from: [srcURL], format: .webp, quality: 0.8, destinationDir: tempDir)
        let output = try XCTUnwrap(result.outputURLs.first)
        if StagedImageFormat.webp.canEncode {
            XCTAssertEqual(output.pathExtension, "webp")
        } else {
            XCTAssertNotEqual(output.pathExtension, "webp")
            XCTAssertTrue(result.summaryText.contains(StagedImageFormat.preferredAlphaFormat().rawValue))
        }
        XCTAssertGreaterThan(result.outputBytes, 0)
    }

    /// 快压入口同样不能把带 Alpha 的图压成 JPEG。
    func testCompressMixedKeepsAlphaChannel() async throws {
        let srcURL = tempDir.appendingPathComponent("mixed.png")
        try writeSamplePNGWithAlpha(to: srcURL)

        let result = try await StagedFileBatchProcessor.compressMixedFiles(from: [srcURL], preset: .balanced, destinationDir: tempDir)
        let output = try XCTUnwrap(result.outputURLs.first)
        XCTAssertNotEqual(output.pathExtension, "jpg")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: XCTFail("输出丢了透明通道")
        default: break
        }
    }

    /// 直接写入不可编码格式时给出可读错误，而不是静默产出空文件。
    func testUnsupportedFormatErrorIsReadable() {
        let message = StagedBatchError.imageFormatUnsupported(.webp).errorDescription ?? ""
        XCTAssertTrue(message.contains("WebP"))
        XCTAssertTrue(message.contains("HEIC"))
    }

    private func writeSamplePNGWithAlpha(to url: URL) throws {
        let width = 48, height = 48
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(NSColor.systemBlue.withAlphaComponent(0.5).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        let cgImage = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }
}

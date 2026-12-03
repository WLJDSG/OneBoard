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

    func testCreateZipArchiveHandlesFolderAndDuplicateBasenames() async throws {
        let dirA = tempDir.appendingPathComponent("dirA", isDirectory: true)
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
}

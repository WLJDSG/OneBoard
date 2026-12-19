import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 批内复用 Vision 模型。父端关闭、空闲或识别超时后退出，由系统回收模型和图形缓冲区。
@main
enum FileImageWorker {
    static func main() {
        do {
            let channel = try FileImageChannel(STDIN_FILENO)
            while true {
                try channel.waitForInput(until: FileImageChannel.deadline(after: 4))
                alarm(35)
                try autoreleasepool {
                    let deadline = FileImageChannel.deadline(after: 30)
                    let data = try channel.read(limit: ScreenMemoryImageIndex.byteLimit, until: deadline)
                    let text: String
                    if data.isEmpty {
                        let frame = try channel.read(limit: ScreenMemoryImageIndex.byteLimit, until: deadline)
                        guard let source = CGImageSourceCreateWithData(frame as CFData, nil),
                              CGImageSourceGetType(source) == UTType.tiff.identifier as CFString,
                              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                              let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...4096).contains(width),
                              let height = properties[kCGImagePropertyPixelHeight] as? Int, (1...4096).contains(height),
                              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
                        else { throw FileImageChannel.Failure.invalidLength }
                        text = try ScreenMemoryImageIndex.recognizeFrame(image)
                    } else {
                        text = (try? ScreenMemoryImageIndex.analyze(data)) ?? ""
                    }
                    let response = Data(text.utf8)
                    guard response.count <= FileImageChannel.textLimit else { throw FileImageChannel.Failure.invalidLength }
                    try channel.write(response, until: deadline)
                }
                alarm(0)
            }
        } catch {
            // 父进程可检测连接关闭。图片及识别结果均不写入日志。
            return
        }
    }
}

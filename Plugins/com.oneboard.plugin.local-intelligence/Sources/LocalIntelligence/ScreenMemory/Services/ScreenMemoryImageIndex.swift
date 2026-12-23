import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// 文件图片与屏幕记忆共用本地识别配置。请求只在处理当前图片时存在。
enum ScreenMemoryImageIndex {
    static let extensions: Set<String> = ["png", "jpg", "jpeg", "heic", "webp"]
    static let byteLimit = 24 * 1024 * 1024
    static let maxFileSizeBytes = 100 * 1024 * 1024
    static let pixelLimit = 1_600

    static func textRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        return request
    }

    /// 屏幕记忆使用原尺寸像素和相同的中英文字识别配置，不做文件图片的缩放或场景分类。
    static func recognizeFrame(_ image: CGImage) throws -> String {
        let request = textRequest()
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    static func analyze(_ data: Data) throws -> String? {
        guard !data.isEmpty, data.count <= byteLimit,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?,
              [UTType.png.identifier, UTType.jpeg.identifier, UTType.heic.identifier, UTType.webP.identifier].contains(type),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int,
              let h = info[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 100_000_000 / h else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelLimit,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        try Task.checkCancellation()
        let ocr = textRequest()
        let classifier = VNClassifyImageRequest()
        classifier.preferBackgroundProcessing = true
        ocr.preferBackgroundProcessing = true
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([ocr, classifier])
        let lines = (ocr.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let labels = (classifier.results ?? []).filter { $0.confidence >= 0.30 }.prefix(6).map(\.identifier)
        return searchableText(lines: lines, labels: labels)
    }

    /// 超过 IPC 字节上限的大图按流式缩略降采样后再送独立识别进程，避免整图读入内存或放大通道上限。
    static func downsampledPayload(for url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?,
              [UTType.png.identifier, UTType.jpeg.identifier, UTType.heic.identifier, UTType.webP.identifier].contains(type),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int,
              let h = info[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 100_000_000 / h else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelLimit,
            kCGImageSourceShouldCacheImmediately: false,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let destinationOptions: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.85]
        CGImageDestinationAddImage(destination, thumbnail, destinationOptions as CFDictionary)
        guard CGImageDestinationFinalize(destination), output.length > 0, output.length <= byteLimit else {
            return nil
        }
        return output as Data
    }

    static func searchableText(lines: [String], labels: [String]) -> String {
        var tags = ["图片"]
        for label in labels {
            if let translated = categories[label] { tags.append(translated) }
            tags.append(label.replacingOccurrences(of: "_", with: " "))
        }
        let body = String(lines.joined(separator: "\n").prefix(8_000))
        let lower = body.lowercased()
        let diagram = labels.contains("diagram") || lower.contains("架构图") || lower.contains("architecture diagram")
        if diagram && ["server", "服务器", "nginx", "kubernetes", "负载均衡"].contains(where: lower.contains) {
            tags.append("服务器架构图")
        }
        return tags.joined(separator: " ") + (body.isEmpty ? "" : "\n" + body)
    }

    // Vision 返回英文标识符。保留原词供英文检索，同时补充常用中文名称。
    private static let categories = [
        "diagram":"示意图 流程图 架构图", "chart":"图表", "screenshot":"截图 屏幕截图",
        "document":"文档", "printed_page":"印刷页 文件", "receipt":"小票 收据", "map":"地图",
        "illustrations":"插画", "whiteboard":"白板", "chalkboard":"黑板", "book":"书籍",
        "computer":"电脑 计算机", "computer_monitor":"显示器", "computer_keyboard":"键盘",
        "laptop":"笔记本电脑", "phone":"手机 电话", "circuit_board":"电路板",
        "mountain":"山峰 高山 风景", "forest":"森林 树林", "tree":"树木", "plant":"植物",
        "sky":"天空", "blue_sky":"蓝天", "cloudy":"多云", "night_sky":"夜空", "snow":"雪景",
        "sunset_sunrise":"日出 日落 晚霞", "beach":"海滩 沙滩", "ocean":"海洋 大海 海边",
        "water":"水", "water_body":"水面", "river":"河流", "lake":"湖泊", "waterfall":"瀑布",
        "cityscape":"城市风景", "skyscraper":"高楼 摩天大楼", "building":"建筑", "bridge":"桥梁",
        "rocks":"岩石", "hill":"山丘", "land":"陆地", "structure":"建筑结构", "road":"公路", "street":"街道", "outdoor":"户外", "park":"公园", "flower":"花卉 鲜花",
        "people":"人物 人群", "baby":"婴儿", "cat":"猫咪", "adult_cat":"猫", "dog":"狗 犬",
        "animal":"动物", "bird":"鸟", "food":"食物 美食", "fruit":"水果", "coffee":"咖啡",
        "dessert":"甜点", "drink":"饮料", "car":"汽车", "vehicle":"车辆", "bicycle":"自行车",
        "train":"火车", "airplane":"飞机", "interior_room":"室内 房间", "living_room":"客厅"
    ]
}

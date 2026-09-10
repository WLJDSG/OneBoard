// Copyright (Ice) © 2023–2025 Jordan Baird
// Copyright (Thaw) © 2026 Toni Förster
// Licensed under the GNU GPLv3.
// Adapted for OneBoard on 2026-09-10 from Thaw 2.0.1
// d5eab80b4e1f62328a8b130994220e49524a48d1.
// Sources: Shared/Bridging/{Bridging,Shims}.swift MenuBarItemImageCache.swift and Thaw/Utilities/Extensions.swift.
// OneBoard changes: scoped namespace, optional symbols, serial capture, bounded batches,
// per-window crop validation; AppKit presentation and preference storage stay in OneBoard.

import AppKit

/// Thaw 的窗口几何与 SkyLight 捕获核心；保留上游许可及可核对的源提交。
enum ThawWindowCapture {
    private static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    typealias CaptureFunction = @convention(c) (CGRect, CFArray, CGWindowImageOption) -> Unmanaged<CGImage>?
    private static let createImageFromArray: CaptureFunction? = {
        guard let handle, let symbol = dlsym(handle, "SLWindowListCreateImageFromArray") else { return nil }
        return unsafeBitCast(symbol, to: CaptureFunction.self)
    }()
    private typealias ConnectionFunction = @convention(c) () -> Int32
    private typealias BoundsFunction = @convention(c) (Int32, CGWindowID, UnsafeMutablePointer<CGRect>) -> CGError
    private static let connection: ConnectionFunction? = {
        guard let handle, let symbol = dlsym(handle, "CGSDefaultConnectionForThread") else { return nil }
        return unsafeBitCast(symbol, to: ConnectionFunction.self)
    }()
    private static let screenRect: BoundsFunction? = {
        guard let handle, let symbol = dlsym(handle, "CGSGetScreenRectForWindow") else { return nil }
        return unsafeBitCast(symbol, to: BoundsFunction.self)
    }()
    static func getWindowBounds(for windowID: CGWindowID) -> CGRect? {
        guard let connection, let screenRect else { return nil }
        var bounds = CGRect.zero
        guard screenRect(connection(), windowID, &bounds) == .success else { return nil }
        return bounds
    }

    static func createCGWindowArray(with windowIDs: [CGWindowID]) -> NSArray? {
        var pointers: [UnsafeRawPointer?] = windowIDs.compactMap { windowID -> UnsafeRawPointer? in
            UnsafeRawPointer(bitPattern: UInt(windowID))
        }
        guard !pointers.isEmpty else {
            return nil
        }
        var callbacks = CFArrayCallBacks(
            version: 0,
            retain: nil,
            release: nil,
            copyDescription: nil,
            equal: nil
        )
        let array = CFArrayCreate(nil, &pointers, pointers.count, &callbacks)
        return array as NSArray?
    }

    private static func maximumActiveDisplayScale() -> CGFloat {
        var maximum: CGFloat = 1
        for displayID in getActiveDisplayList() {
            guard
                let mode = CGDisplayCopyDisplayMode(displayID),
                mode.width > 0
            else {
                continue
            }
            maximum = max(maximum, CGFloat(mode.pixelWidth) / CGFloat(mode.width))
        }
        return maximum
    }

    static func isValidCaptureBounds(_ bounds: CGRect, scale: CGFloat = 1.0) -> Bool {
        if bounds.isNull {
            return true
        }
        // NOTE: there is no public `CGRect.isFinite`. A member by that name
        // exists, but it is `package`-visibility inside SwiftUICore and is
        // inaccessible here. Check the four components instead —
        // `FloatingPoint.isFinite` is genuinely public and rejects both NaN
        // and infinity, which also covers the `CGRect.infinite` sentinel.
        guard
            bounds.origin.x.isFinite,
            bounds.origin.y.isFinite,
            bounds.size.width.isFinite,
            bounds.size.height.isFinite,
            scale.isFinite,
            scale > 0
        else {
            return false
        }
        // `width`/`height` return the standardized (absolute) extents, so a
        // negatively-sized rect would pass a `> 0` test against them. Check
        // the raw `size` components, which keep the sign.
        guard bounds.size.width > 0, bounds.size.height > 0 else {
            return false
        }
        let pixelWidth = (bounds.width * scale).rounded()
        let pixelHeight = (bounds.height * scale).rounded()
        guard
            pixelWidth <= CGFloat(maximumCaptureDimension),
            pixelHeight <= CGFloat(maximumCaptureDimension)
        else {
            return false
        }
        return true
    }

    static func resolvedScale(
        imagePixelWidth: Int,
        boundsWidth: CGFloat,
        expected: CGFloat
    ) -> CGFloat? {
        guard boundsWidth > 0, imagePixelWidth > 0, expected > 0 else {
            return nil
        }

        let derived = CGFloat(imagePixelWidth) / boundsWidth

        // Integer pixel widths make the derived value slightly noisy for
        // narrow items, so compare with a tolerance rather than exactly.
        if abs(derived - expected) <= scaleTolerance {
            return expected
        }

        // Only trust a disagreement that lands on a real backing scale
        // factor. Anything else is not a scale mismatch, it is bad input.
        return plausibleBackingScales.first { abs(derived - $0) <= scaleTolerance }
    }

    static let maximumCaptureDimension = 16384
    private static let plausibleBackingScales: [CGFloat] = [1, 2, 3]
    private static let scaleTolerance: CGFloat = 0.05
    private static let captureQueue = DispatchQueue(label: "com.oneboard.menu-capture")

    private static func getActiveDisplayList() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success else { return [] }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return [] }
        return Array(displays.prefix(Int(count)))
    }

    static func captureWindowsImage(windowIDs: [CGWindowID], screenBounds: CGRect,
                                   options: CGWindowImageOption = [.boundsIgnoreFraming, .bestResolution]) -> CGImage? {
        guard !screenBounds.isNull,
              isValidCaptureBounds(screenBounds, scale: maximumActiveDisplayScale()),
              let fn = createImageFromArray,
              let windowArray = createCGWindowArray(with: windowIDs) else { return nil }
        return fn(screenBounds, windowArray as CFArray, options)?.takeRetainedValue()
    }

    struct Window {
        let id: CGWindowID
        let bounds: CGRect
    }

    /// 上游批量捕获/裁剪路径；不同菜单栏或相距过远的窗口分批，避免跨屏巨大空隙。
    static func images(for windows: [Window]) async -> [CGWindowID: CGImage] {
        await withCheckedContinuation { continuation in
            captureQueue.async {
                var result: [CGWindowID: CGImage] = [:]
                let scale = maximumActiveDisplayScale()
                var batch: [Window] = []
                var boundsUnion = CGRect.null
                func flush() {
                    defer { batch = []; boundsUnion = .null }
                    guard !batch.isEmpty,
                          let compositeImage = captureWindowsImage(windowIDs: batch.map(\.id), screenBounds: boundsUnion),
                          let effectiveScale = resolvedScale(imagePixelWidth: compositeImage.width,
                                                             boundsWidth: boundsUnion.width, expected: scale),
                          abs(CGFloat(compositeImage.height) - boundsUnion.height * effectiveScale) <= 1 else { return }
                    for window in batch {
                        let bounds = window.bounds
                        let cropRect = CGRect(x: (bounds.origin.x - boundsUnion.origin.x) * effectiveScale,
                                              y: (bounds.origin.y - boundsUnion.origin.y) * effectiveScale,
                                              width: bounds.width * effectiveScale, height: bounds.height * effectiveScale)
                        if let image = compositeImage.cropping(to: cropRect)?.thawDetachedCopy() { result[window.id] = image }
                    }
                }
                for window in windows.sorted(by: { $0.bounds.minX < $1.bounds.minX }) {
                    guard isValidCaptureBounds(window.bounds, scale: scale), !window.bounds.isNull,
                          getWindowBounds(for: window.id) == window.bounds else { continue }
                    let combined = boundsUnion.union(window.bounds)
                    if !batch.isEmpty && (window.bounds.minY != boundsUnion.minY || window.bounds.height != boundsUnion.height ||
                        window.bounds.minX - boundsUnion.maxX > 128 || !isValidCaptureBounds(combined, scale: scale)) { flush() }
                    batch.append(window)
                    boundsUnion = boundsUnion.union(window.bounds)
                }
                flush()
                continuation.resume(returning: result)
            }
        }
    }
}

private extension CGImage {
    func thawDetachedCopy() -> CGImage {
        guard width > 0, height > 0 else { return self }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        // Prefer a context matching the source's color space, alpha/bitmap
        // info, and bit depth so the copy doesn't silently convert pixel
        // formats. Some source formats can't back a bitmap context, so fall
        // back to the previous device-RGB path when creation fails (or the
        // source has no color space, e.g. masks).
        if let sourceColorSpace = colorSpace,
           let context = CGContext(
               data: nil,
               width: width,
               height: height,
               bitsPerComponent: bitsPerComponent,
               bytesPerRow: 0,
               space: sourceColorSpace,
               bitmapInfo: bitmapInfo.rawValue
           )
        {
            context.draw(self, in: rect)
            if let image = context.makeImage() {
                return image
            }
        }
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return self
        }
        context.draw(self, in: rect)
        return context.makeImage() ?? self
    }
}

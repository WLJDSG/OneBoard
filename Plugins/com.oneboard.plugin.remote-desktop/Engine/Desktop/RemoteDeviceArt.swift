import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 设备外形取自本机系统，屏幕使用山湖插画。设备名称来自已配对记录。
@MainActor
struct RemoteDeviceArt: View {
    enum Kind: CaseIterable {
        case notebook, mini, phone, pad

        var types: [String] {
            switch self {
            case .notebook: ["macbookair-13-2025-sky-blue", "macbookair-13-2022-midnight"]
            case .mini: ["macmini-2024", "macmini-2020"]
            case .phone: ["iphone-16-pro-4", "iphone-16-pro-1"]
            case .pad: ["ipad-air-m3-7", "ipad-air-m2-7"]
            }
        }

        var symbol: String {
            switch self {
            case .notebook: "laptopcomputer"
            case .mini: "macmini.fill"
            case .phone: "iphone.gen3"
            case .pad: "ipad"
            }
        }

        // 相对系统图标的屏幕区域，保留外壳、摄像头与边框。
        var screen: (width: CGFloat, height: CGFloat, radius: CGFloat, variant: Int) {
            switch self {
            case .notebook: (0.567, 0.373, 0.009, 0)
            case .mini: (0, 0, 0, 0)
            case .phone: (0.422, 0.916, 0.069, 3)
            case .pad: (0.593, 0.854, 0.017, 1)
            }
        }
    }

    // 固定四个展示资源。未注册的类型不向系统请求通用文件图标。
    private static let icons: [Kind: NSImage] = {
        var images = [Kind: NSImage]()
        for kind in Kind.allCases {
            for name in kind.types {
                guard let type = UTType("com.apple." + name), type.isDeclared else { continue }
                images[kind] = NSWorkspace.shared.icon(for: type)
                break
            }
        }
        return images
    }()

    let kind: Kind
    let size: CGFloat
    private var legacyMobile = false

    init(_ kind: Kind, size: CGFloat) {
        self.kind = kind
        self.size = size
    }

    init(name: String, size: CGFloat) {
        let model = name.lowercased()
        let kind: Kind
        if model.contains("ipad") { kind = .pad }
        else if model.contains("iphone") { kind = .phone }
        else if model.contains("book") { kind = .notebook }
        else { kind = .mini }
        self.init(kind, size: size)
        // Legacy pairings didn't send a device family. Don't infer an iPad from a shared label.
        legacyMobile = model.contains("iphone") && model.contains("ipad")
    }

    var body: some View {
        if legacyMobile {
            ZStack {
                RemoteDeviceArt(.pad, size: size * 0.92).single.offset(x: -size * 0.09)
                RemoteDeviceArt(.phone, size: size * 0.59).single
                    .offset(x: size * 0.26, y: size * 0.14)
            }.frame(width: size, height: size)
        } else {
            single
        }
    }

    private var single: some View {
        ZStack {
            if let image = Self.icons[kind] {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                if kind != .mini {
                    let spec = kind.screen
                    RemoteLandscape(variant: spec.variant)
                        .frame(width: size * spec.width, height: size * spec.height)
                        .clipShape(.rect(cornerRadius: size * spec.radius))
                        .overlay(alignment: .top) {
                            if kind == .phone {
                                Capsule().fill(.black).frame(width: size * 0.14, height: size * 0.043)
                                    .padding(.top, size * 0.012)
                            } else if kind == .notebook {
                                RoundedRectangle(cornerRadius: size * 0.005)
                                    .fill(.black).frame(width: size * 0.07, height: size * 0.014)
                            }
                        }
                        .offset(y: size * (kind == .notebook ? 0.037 : kind == .phone ? -0.014 : -0.010))
                }
            } else {
                Image(systemName: kind.symbol).resizable().scaledToFit()
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.primary, Color.accentColor, .cyan)
                    .frame(width: size * 0.78, height: size * 0.85)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

import AppKit
import SwiftUI

private enum OfficialAppIconCache {
    static let cache = NSCache<NSString, NSImage>()

    static func icon(bundleIdentifier: String) -> NSImage? {
        let key = bundleIdentifier as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        cache.setObject(icon, forKey: key)
        return icon
    }
}

enum AIVendorBrand: Equatable {
    case codex
    case claude
    case gemini
    case antigravity
    case deepseek
    case workbuddy
    case generic

    static func from(client: AIClient) -> AIVendorBrand {
        switch client {
        case .codex: return .codex
        case .claude: return .claude
        case .antigravity: return .antigravity
        case .workbuddy: return .workbuddy
        }
    }

    static func from(presetID: String?, title: String = "", baseURL: String = "", model: String = "") -> AIVendorBrand {
        let combined = [presetID ?? "", title, baseURL, model]
            .joined(separator: " ")
            .lowercased()
        if combined.contains("workbuddy") { return .workbuddy }
        if combined.contains("deepseek") { return .deepseek }
        if combined.contains("antigravity") { return .antigravity }
        if combined.contains("gemini") || combined.contains("google") || combined.contains("generativelanguage") { return .gemini }
        if combined.contains("claude") || combined.contains("anthropic") { return .claude }
        if combined.contains("openai") || combined.contains("codex") || combined.contains("chatgpt") || combined.contains("gpt-") { return .codex }
        return .generic
    }

    static func from(profile: AIProviderProfile) -> AIVendorBrand {
        let brand = from(
            presetID: profile.presetID,
            title: profile.title,
            baseURL: profile.baseURL,
            model: profile.model
        )
        if brand != .generic { return brand }
        if profile.apiFormat == .geminiNative { return .gemini }
        if profile.kind == .official {
            return from(client: profile.client)
        }
        return .generic
    }

    var tintColor: Color {
        switch self {
        case .codex: return Color(red: 0.06, green: 0.64, blue: 0.50)
        case .claude: return Color(red: 0.85, green: 0.47, blue: 0.34)
        case .gemini: return Color(red: 0.26, green: 0.52, blue: 0.96)
        case .antigravity: return Color(red: 0.31, green: 0.39, blue: 0.96)
        case .deepseek: return Color(red: 0.30, green: 0.42, blue: 1.00)
        case .workbuddy: return Color(red: 0.09, green: 0.57, blue: 0.96)
        case .generic: return FeaturePalette.accent
        }
    }
}

/// 各 AI 厂商与 Agent 客户端专属矢量品牌图标（OpenAI/ChatGPT、Anthropic/Claude、Google/Gemini、Antigravity、DeepSeek）。
struct AIVendorBrandIcon: View {
    let brand: AIVendorBrand
    var size: CGFloat = 15

    var body: some View {
        Group {
            if let officialIcon = officialAppIcon {
                Image(nsImage: officialIcon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            } else {
                vectorIcon
            }
        }
        .accessibilityHidden(true)
    }

    private var officialAppIcon: NSImage? {
        switch brand {
        case .antigravity:
            return OfficialAppIconCache.icon(bundleIdentifier: Constants.antigravityDesktopBundleIdentifier)
        case .workbuddy:
            return OfficialAppIconCache.icon(bundleIdentifier: Constants.workBuddyDesktopBundleIdentifier)
        default:
            return nil
        }
    }

    private var vectorIcon: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24
            let t = CGAffineTransform(scaleX: s, y: s)
            let color = brand.tintColor

            switch brand {
            case .codex:
                // OpenAI / ChatGPT 六瓣螺旋环标志
                for i in 0..<6 {
                    let angle = CGFloat(i) * (.pi / 3)
                    let cx = 12 + cos(angle) * 4.2
                    let cy = 12 + sin(angle) * 4.2
                    var petal = Path(roundedRect: CGRect(x: cx - 3.6, y: cy - 2.3, width: 7.2, height: 4.6), cornerRadius: 2.3)
                    let rot = CGAffineTransform(translationX: cx, y: cy)
                        .rotated(by: angle + .pi / 6)
                        .translatedBy(x: -cx, y: -cy)
                    petal = petal.applying(rot).applying(t)
                    context.stroke(petal, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }

            case .claude:
                // Anthropic Claude 放射星芒标志
                for i in 0..<8 {
                    let angle = CGFloat(i) * (.pi / 4)
                    var ray = Path()
                    ray.move(to: CGPoint(x: 12 + cos(angle) * 2.1, y: 12 + sin(angle) * 2.1))
                    ray.addLine(to: CGPoint(x: 12 + cos(angle) * 9.0, y: 12 + sin(angle) * 9.0))
                    context.stroke(ray.applying(t), with: .color(color), style: StrokeStyle(lineWidth: 1.9, lineCap: .round))
                }

            case .gemini:
                // Google Gemini 四角星芒标志
                var star = Path()
                star.move(to: CGPoint(x: 12, y: 2.5))
                star.addQuadCurve(to: CGPoint(x: 21.5, y: 12), control: CGPoint(x: 13.5, y: 10.5))
                star.addQuadCurve(to: CGPoint(x: 12, y: 21.5), control: CGPoint(x: 13.5, y: 13.5))
                star.addQuadCurve(to: CGPoint(x: 2.5, y: 12), control: CGPoint(x: 10.5, y: 13.5))
                star.addQuadCurve(to: CGPoint(x: 12, y: 2.5), control: CGPoint(x: 10.5, y: 10.5))
                star.closeSubpath()
                context.fill(star.applying(t), with: .color(color))

            case .antigravity:
                // Google Antigravity 飞翼箭头标志
                var wing = Path()
                wing.move(to: CGPoint(x: 12, y: 3.2))
                wing.addLine(to: CGPoint(x: 19.6, y: 19.6))
                wing.addLine(to: CGPoint(x: 12, y: 15.6))
                wing.addLine(to: CGPoint(x: 4.4, y: 19.6))
                wing.closeSubpath()
                context.stroke(wing.applying(t), with: .color(color), style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
                context.fill(wing.applying(t), with: .color(color.opacity(0.18)))

            case .deepseek:
                // DeepSeek 双波浪标志
                var wave1 = Path()
                wave1.move(to: CGPoint(x: 3.5, y: 11.5))
                wave1.addCurve(to: CGPoint(x: 20.5, y: 11.5), control1: CGPoint(x: 8.5, y: 5.5), control2: CGPoint(x: 15.5, y: 17.5))
                var wave2 = Path()
                wave2.move(to: CGPoint(x: 4.5, y: 16.5))
                wave2.addCurve(to: CGPoint(x: 19.5, y: 15.5), control1: CGPoint(x: 9.5, y: 12.5), control2: CGPoint(x: 14.5, y: 19.5))
                context.stroke(wave1.applying(t), with: .color(color), style: StrokeStyle(lineWidth: 2.1, lineCap: .round))
                context.stroke(wave2.applying(t), with: .color(color.opacity(0.7)), style: StrokeStyle(lineWidth: 1.9, lineCap: .round))

            case .workbuddy:
                // WorkBuddy 双层对话工作台标志
                let rect = Path(roundedRect: CGRect(x: 4.5, y: 5, width: 15, height: 12), cornerRadius: 3.5).applying(t)
                context.fill(rect, with: .color(color.opacity(0.16)))
                context.stroke(rect, with: .color(color), style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
                let dot1 = Path(ellipseIn: CGRect(x: 8.2, y: 9.8, width: 2.2, height: 2.2)).applying(t)
                let dot2 = Path(ellipseIn: CGRect(x: 13.6, y: 9.8, width: 2.2, height: 2.2)).applying(t)
                context.fill(dot1, with: .color(color))
                context.fill(dot2, with: .color(color))

            case .generic:
                let circle = Path(ellipseIn: CGRect(x: 5, y: 5, width: 14, height: 14)).applying(t)
                context.stroke(circle, with: .color(color), style: StrokeStyle(lineWidth: 1.8))
            }
        }
        .frame(width: size, height: size)
    }
}

struct AIVendorBadgeView: View {
    let brand: AIVendorBrand
    var size: CGFloat = 36

    var body: some View {
        AIVendorBrandIcon(brand: brand, size: size * 0.54)
            .frame(width: size, height: size)
            .background(brand.tintColor.opacity(0.10), in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .strokeBorder(brand.tintColor.opacity(0.18), lineWidth: 0.7)
            )
    }
}

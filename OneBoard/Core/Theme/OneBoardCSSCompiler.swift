import Foundation
import OneBoardCore

/// CSS 解析诊断信息。
public struct OneBoardCSSDiagnostic: Identifiable, Hashable, Sendable {
    public let id: String
    public let line: Int
    public let message: String

    public init(line: Int, message: String) {
        self.id = "\(line):\(message)"
        self.line = line
        self.message = message
    }
}

/// CSS 编译结果。
public struct OneBoardCSSParseResult: Sendable {
    public let theme: OneBoardThemeDefinition
    public let diagnostics: [OneBoardCSSDiagnostic]

    public init(theme: OneBoardThemeDefinition, diagnostics: [OneBoardCSSDiagnostic]) {
        self.theme = theme
        self.diagnostics = diagnostics
    }
}

/// OneBoard CSS 样式子集双向编译器（无外部依赖，纯 Swift）。
public enum OneBoardCSSCompiler {
    public static func serialize(_ theme: OneBoardThemeDefinition) -> String {
        var lines: [String] = []
        lines.append("/* OneBoard Theme CSS · \(theme.name) */")
        lines.append(":root {")
        lines.append("  --accent: \(theme.light.accent);")
        lines.append("  --on-accent: \(theme.light.onAccent);")
        lines.append("  --canvas: \(theme.light.canvas);")
        lines.append("  --surface: \(theme.light.surface);")
        lines.append("  --border: \(theme.light.border);")
        lines.append("  --hover: \(theme.light.hover);")
        lines.append("}")
        lines.append("")
        lines.append(":root[data-appearance=\"dark\"] {")
        lines.append("  --accent: \(theme.dark.accent);")
        lines.append("  --on-accent: \(theme.dark.onAccent);")
        lines.append("  --canvas: \(theme.dark.canvas);")
        lines.append("  --surface: \(theme.dark.surface);")
        lines.append("  --border: \(theme.dark.border);")
        lines.append("  --hover: \(theme.dark.hover);")
        lines.append("}")
        lines.append("")
        lines.append("window {")
        lines.append("  background-type: \(theme.background.kind.rawValue);")
        lines.append("  gradient-start: \(theme.background.lightGradientStartHex ?? "#EBF2FA");")
        lines.append("  gradient-end: \(theme.background.lightGradientEndHex ?? "#F5EEFA");")
        lines.append("  dark-gradient-start: \(theme.background.darkGradientStartHex ?? "#1A222E");")
        lines.append("  dark-gradient-end: \(theme.background.darkGradientEndHex ?? "#221D2E");")
        lines.append("  gradient-angle: \(Int(theme.background.gradientAngle.rounded()));")
        lines.append("  wallpaper-blur: \(Int(theme.background.wallpaperBlur.rounded()));")
        lines.append("  wallpaper-dim: \(String(format: "%.2f", theme.background.wallpaperDimOpacity));")
        lines.append("}")
        lines.append("")
        lines.append("sidebar {")
        lines.append("  position: \(theme.layout.sidebarPosition.rawValue);")
        lines.append("  width: \(Int(theme.layout.sidebarWidth.rounded()))px;")
        lines.append("  icon-shape: \(theme.style.iconShape.rawValue);")
        lines.append("  icon-tint: \(theme.style.iconTintMode.rawValue);")
        lines.append("}")
        lines.append("")
        lines.append("content {")
        lines.append("  layout: \(theme.layout.contentLayout.rawValue);")
        lines.append("  density: \(theme.style.density.rawValue);")
        lines.append("}")
        lines.append("")
        lines.append("card {")
        lines.append("  style: \(theme.style.cardStyle.rawValue);")
        lines.append("  radius: \(theme.style.cornerStyle.rawValue);")
        lines.append("}")
        lines.append("")
        lines.append("button {")
        lines.append("  style: \(theme.style.buttonStyle.rawValue);")
        lines.append("}")
        return lines.joined(separator: "\n")
    }

    public static func parse(_ css: String, onto base: OneBoardThemeDefinition) -> OneBoardCSSParseResult {
        var result = base
        var diagnostics: [OneBoardCSSDiagnostic] = []
        let cleaned = stripBlockComments(in: css)

        // 逐条扫描 `selector { declarations }` 规则块。
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            guard let openBrace = cleaned[index...].firstIndex(of: "{") else {
                let trailing = cleaned[index...].trimmingCharacters(in: .whitespacesAndNewlines)
                if !trailing.isEmpty {
                    diagnostics.append(OneBoardCSSDiagnostic(line: lineNumber(for: index, in: cleaned), message: L10n.tr("缺少 '{' 规则块起始符")))
                }
                break
            }
            let selectorRaw = cleaned[index..<openBrace].trimmingCharacters(in: .whitespacesAndNewlines)
            guard let closeBrace = cleaned[openBrace...].firstIndex(of: "}") else {
                diagnostics.append(OneBoardCSSDiagnostic(line: lineNumber(for: openBrace, in: cleaned), message: L10n.tr("缺少 '}' 规则块结束符")))
                break
            }

            let bodyStart = cleaned.index(after: openBrace)
            let body = String(cleaned[bodyStart..<closeBrace])
            let bodyStartLine = lineNumber(for: bodyStart, in: cleaned)
            let selector = selectorRaw.lowercased()

            let declarations = body.split(separator: ";", omittingEmptySubsequences: false)
            var currentLineOffset = 0
            for rawDecl in declarations {
                let declStr = String(rawDecl)
                let lineNum = bodyStartLine + currentLineOffset
                currentLineOffset += declStr.filter { $0 == "\n" }.count

                let trimmed = declStr.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                guard let colonIdx = trimmed.firstIndex(of: ":") else {
                    diagnostics.append(OneBoardCSSDiagnostic(line: lineNum, message: L10n.format("无效声明：%@", trimmed)))
                    continue
                }
                let prop = trimmed[..<colonIdx].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                var value = trimmed[trimmed.index(after: colonIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
                if value.hasSuffix("px") {
                    value = String(value.dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                }

                if let errorMsg = apply(selector: selector, property: prop, value: value, to: &result) {
                    diagnostics.append(OneBoardCSSDiagnostic(line: lineNum, message: errorMsg))
                }
            }

            index = cleaned.index(after: closeBrace)
        }

        // 同步旧版字段以便下游兼容
        result.style.surfaceMaterial = result.background.kind == .translucent ? .translucent : .solid
        result.style.sidebarIconStyle = result.style.iconTintMode == .monochrome ? .monochrome : .colorfulBadge

        return OneBoardCSSParseResult(theme: result, diagnostics: diagnostics)
    }

    private static func apply(
        selector: String,
        property: String,
        value: String,
        to theme: inout OneBoardThemeDefinition
    ) -> String? {
        if selector.contains(":root") && selector.contains("dark") {
            return applyPaletteProperty(property, value: value, to: &theme.dark)
        }
        if selector == ":root" || selector.contains(":root") {
            return applyPaletteProperty(property, value: value, to: &theme.light)
        }

        switch selector {
        case "window":
            switch property {
            case "background-type", "background":
                guard let kind = parseBackgroundKind(value) else {
                    return L10n.format("不支持的 background-type：%@", value)
                }
                theme.background.kind = kind
            case "gradient-start":
                guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }
                theme.background.lightGradientStartHex = normalizedHex(value)
            case "gradient-end":
                guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }
                theme.background.lightGradientEndHex = normalizedHex(value)
            case "dark-gradient-start":
                guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }
                theme.background.darkGradientStartHex = normalizedHex(value)
            case "dark-gradient-end":
                guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }
                theme.background.darkGradientEndHex = normalizedHex(value)
            case "gradient-angle":
                guard let angle = Double(value) else { return L10n.format("无效角度：%@", value) }
                theme.background.gradientAngle = angle
            case "wallpaper-blur":
                guard let blur = Double(value) else { return L10n.format("无效模糊值：%@", value) }
                theme.background.wallpaperBlur = min(40, max(0, blur))
            case "wallpaper-dim":
                guard let dim = Double(value) else { return L10n.format("无效蒙层透明度：%@", value) }
                theme.background.wallpaperDimOpacity = min(0.85, max(0, dim))
            default:
                return L10n.format("未知属性：%@", property)
            }
        case "sidebar":
            switch property {
            case "position":
                guard let pos = OneBoardSidebarPosition(rawValue: value.lowercased()) else {
                    return L10n.format("不支持的侧栏位置：%@", value)
                }
                theme.layout.sidebarPosition = pos
            case "width":
                guard let w = Double(value) else { return L10n.format("无效宽度：%@", value) }
                theme.layout.sidebarWidth = min(280, max(180, w))
            case "icon-shape":
                guard let shape = parseIconShape(value) else {
                    return L10n.format("不支持的 icon-shape：%@", value)
                }
                theme.style.iconShape = shape
            case "icon-tint":
                guard let tint = parseIconTint(value) else {
                    return L10n.format("不支持的 icon-tint：%@", value)
                }
                theme.style.iconTintMode = tint
            default:
                return L10n.format("未知属性：%@", property)
            }
        case "content":
            switch property {
            case "layout":
                guard let layout = parseContentLayout(value) else {
                    return L10n.format("不支持的 layout：%@", value)
                }
                theme.layout.contentLayout = layout
            case "density":
                guard let density = OneBoardInterfaceDensity(rawValue: value.lowercased()) else {
                    return L10n.format("不支持的 density：%@", value)
                }
                theme.style.density = density
            default:
                return L10n.format("未知属性：%@", property)
            }
        case "card":
            switch property {
            case "style":
                guard let card = OneBoardCardStyle(rawValue: value.lowercased()) else {
                    return L10n.format("不支持的 card style：%@", value)
                }
                theme.style.cardStyle = card
            case "radius":
                guard let radius = OneBoardCornerStyle(rawValue: value.lowercased()) else {
                    return L10n.format("不支持的 radius：%@", value)
                }
                theme.style.cornerStyle = radius
            default:
                return L10n.format("未知属性：%@", property)
            }
        case "button":
            switch property {
            case "style":
                guard let btn = OneBoardButtonStyle(rawValue: value.lowercased()) else {
                    return L10n.format("不支持的 button style：%@", value)
                }
                theme.style.buttonStyle = btn
            default:
                return L10n.format("未知属性：%@", property)
            }
        default:
            return L10n.format("未知选择器：%@", selector)
        }
        return nil
    }

    private static func applyPaletteProperty(
        _ property: String,
        value: String,
        to palette: inout OneBoardThemePaletteTokens
    ) -> String? {
        guard isValidHex(value) else {
            return L10n.format("无效十六进制颜色：%@", value)
        }
        let hex = normalizedHex(value)
        switch property {
        case "--accent": palette.accent = hex
        case "--on-accent": palette.onAccent = hex
        case "--canvas": palette.canvas = hex
        case "--surface": palette.surface = hex
        case "--border": palette.border = hex
        case "--hover": palette.hover = hex
        default:
            return L10n.format("未知颜色变量：%@", property)
        }
        return nil
    }

    private static func parseBackgroundKind(_ value: String) -> OneBoardBackgroundKind? {
        switch value.lowercased() {
        case "solid": return .solid
        case "gradient": return .gradient
        case "translucent", "glass": return .translucent
        case "wallpaper", "image": return .wallpaper
        default: return nil
        }
    }

    private static func parseIconShape(_ value: String) -> OneBoardIconShape? {
        switch value.lowercased() {
        case "roundedsquare", "rounded-square", "square": return .roundedSquare
        case "circle", "round": return .circle
        case "plainglyph", "plain-glyph", "plain": return .plainGlyph
        default: return nil
        }
    }

    private static func parseIconTint(_ value: String) -> OneBoardIconTintMode? {
        switch value.lowercased() {
        case "multicolor", "multi-color": return .multiColor
        case "themeaccent", "theme-accent", "accent": return .themeAccent
        case "monochrome", "mono": return .monochrome
        default: return nil
        }
    }

    private static func parseContentLayout(_ value: String) -> OneBoardContentLayout? {
        switch value.lowercased() {
        case "singlecolumn", "single-column", "single": return .singleColumn
        case "twocolumn", "two-column", "grid": return .twoColumn
        default: return nil
        }
    }

    private static func isValidHex(_ value: String) -> Bool {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6 || cleaned.count == 8 else { return false }
        return cleaned.allSatisfy { $0.isHexDigit }
    }

    private static func normalizedHex(_ value: String) -> String {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "").uppercased()
        return "#" + cleaned
    }

    private static func stripBlockComments(in css: String) -> String {
        var result = ""
        var i = css.startIndex
        while i < css.endIndex {
            if css[i...].hasPrefix("/*"),
               let endRange = css.range(of: "*/", range: css.index(i, offsetBy: 2)..<css.endIndex) {
                let commentSlice = css[i..<endRange.upperBound]
                // 保留换行数量，确保错误行号准确
                let newlines = commentSlice.filter { $0 == "\n" }.count
                result.append(String(repeating: "\n", count: newlines))
                i = endRange.upperBound
            } else {
                result.append(css[i])
                i = css.index(after: i)
            }
        }
        return result
    }

    private static func lineNumber(for index: String.Index, in text: String) -> Int {
        text[..<index].filter { $0 == "\n" }.count + 1
    }
}

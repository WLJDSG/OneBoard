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
        if let v = theme.light.textPrimary, !v.isEmpty { lines.append("  --text-primary: \(v);") }
        if let v = theme.light.textSecondary, !v.isEmpty { lines.append("  --text-secondary: \(v);") }
        if let v = theme.light.success, !v.isEmpty { lines.append("  --success: \(v);") }
        if let v = theme.light.warning, !v.isEmpty { lines.append("  --warning: \(v);") }
        if let v = theme.light.destructive, !v.isEmpty { lines.append("  --destructive: \(v);") }
        lines.append("}")
        lines.append("")
        lines.append(":root[data-appearance=\"dark\"] {")
        lines.append("  --accent: \(theme.dark.accent);")
        lines.append("  --on-accent: \(theme.dark.onAccent);")
        lines.append("  --canvas: \(theme.dark.canvas);")
        lines.append("  --surface: \(theme.dark.surface);")
        lines.append("  --border: \(theme.dark.border);")
        lines.append("  --hover: \(theme.dark.hover);")
        if let v = theme.dark.textPrimary, !v.isEmpty { lines.append("  --text-primary: \(v);") }
        if let v = theme.dark.textSecondary, !v.isEmpty { lines.append("  --text-secondary: \(v);") }
        if let v = theme.dark.success, !v.isEmpty { lines.append("  --success: \(v);") }
        if let v = theme.dark.warning, !v.isEmpty { lines.append("  --warning: \(v);") }
        if let v = theme.dark.destructive, !v.isEmpty { lines.append("  --destructive: \(v);") }
        lines.append("}")
        lines.append("")
        lines.append("window {")
        lines.append("  background-type: \(theme.background.kind.rawValue);")
        if theme.background.gradientMode != .linear {
            lines.append("  gradient-mode: \(theme.background.gradientMode.rawValue);")
        }
        lines.append("  gradient-start: \(theme.background.lightGradientStartHex ?? "#EBF2FA");")
        if let v = theme.background.lightGradientMidHex, !v.isEmpty { lines.append("  gradient-mid: \(v);") }
        if let v = theme.background.lightGradientExtraHex, !v.isEmpty { lines.append("  gradient-extra: \(v);") }
        lines.append("  gradient-end: \(theme.background.lightGradientEndHex ?? "#F5EEFA");")
        lines.append("  dark-gradient-start: \(theme.background.darkGradientStartHex ?? "#1A222E");")
        if let v = theme.background.darkGradientMidHex, !v.isEmpty { lines.append("  dark-gradient-mid: \(v);") }
        if let v = theme.background.darkGradientExtraHex, !v.isEmpty { lines.append("  dark-gradient-extra: \(v);") }
        lines.append("  dark-gradient-end: \(theme.background.darkGradientEndHex ?? "#221D2E");")
        lines.append("  gradient-angle: \(Int(theme.background.gradientAngle.rounded()));")
        if theme.background.wallpaperContentMode != .fill {
            lines.append("  wallpaper-mode: \(theme.background.wallpaperContentMode.rawValue);")
        }
        if abs(theme.background.wallpaperScale - 1.0) > 0.01 {
            lines.append("  wallpaper-scale: \(String(format: "%.2f", theme.background.wallpaperScale));")
        }
        if abs(theme.background.wallpaperOffsetX) > 0.005 {
            lines.append("  wallpaper-offset-x: \(String(format: "%.2f", theme.background.wallpaperOffsetX));")
        }
        if abs(theme.background.wallpaperOffsetY) > 0.005 {
            lines.append("  wallpaper-offset-y: \(String(format: "%.2f", theme.background.wallpaperOffsetY));")
        }
        if abs(theme.background.wallpaperBrightness) > 0.005 {
            lines.append("  wallpaper-brightness: \(String(format: "%.2f", theme.background.wallpaperBrightness));")
        }
        if abs(theme.background.wallpaperSaturation - 1.0) > 0.01 {
            lines.append("  wallpaper-saturation: \(String(format: "%.2f", theme.background.wallpaperSaturation));")
        }
        lines.append("  wallpaper-blur: \(Int(theme.background.wallpaperBlur.rounded()));")
        lines.append("  wallpaper-dim: \(String(format: "%.2f", theme.background.wallpaperDimOpacity));")
        if theme.background.patternKind != .none {
            lines.append("  pattern: \(theme.background.patternKind.rawValue);")
            lines.append("  pattern-opacity: \(String(format: "%.2f", theme.background.patternOpacity));")
            lines.append("  pattern-spacing: \(Int(theme.background.patternSpacing.rounded()))px;")
            if let v = theme.background.patternColorHex, !v.isEmpty { lines.append("  pattern-color: \(v);") }
        }
        if theme.background.mascotRelativePath != nil {
            lines.append("  mascot-placement: \(theme.background.mascotPlacement.rawValue);")
            lines.append("  mascot-size: \(Int(theme.background.mascotSize.rounded()))px;")
            lines.append("  mascot-opacity: \(String(format: "%.2f", theme.background.mascotOpacity));")
        }
        lines.append("}")
        lines.append("")
        lines.append("sidebar {")
        lines.append("  position: \(theme.layout.sidebarPosition.rawValue);")
        lines.append("  width: \(Int(theme.layout.sidebarWidth.rounded()))px;")
        lines.append("  icon-shape: \(theme.style.iconShape.rawValue);")
        lines.append("  icon-tint: \(theme.style.iconTintMode.rawValue);")
        if abs(theme.style.iconCornerRatio - 0.27) > 0.005 {
            lines.append("  icon-corner-ratio: \(String(format: "%.2f", theme.style.iconCornerRatio));")
        }
        if theme.style.iconShadowOpacity > 0.005 {
            lines.append("  icon-shadow: \(String(format: "%.2f", theme.style.iconShadowOpacity));")
        }
        if let r = theme.sidebar.cornerRadius { lines.append("  radius-px: \(Int(r.rounded()))px;") }
        if abs(theme.sidebar.outerMargin - 16.0) > 0.1 { lines.append("  margin: \(Int(theme.sidebar.outerMargin.rounded()))px;") }
        if abs(theme.sidebar.innerPadding - 14.0) > 0.1 { lines.append("  padding: \(Int(theme.sidebar.innerPadding.rounded()))px;") }
        if abs(theme.sidebar.borderWidth - 1.0) > 0.01 { lines.append("  border-width: \(String(format: "%.1f", theme.sidebar.borderWidth))px;") }
        if let v = theme.sidebar.lightBorderHex, !v.isEmpty { lines.append("  border-color: \(v);") }
        if abs(theme.sidebar.shadowOpacity - 0.18) > 0.005 { lines.append("  shadow-opacity: \(String(format: "%.2f", theme.sidebar.shadowOpacity));") }
        if abs(theme.sidebar.shadowRadius - 14.0) > 0.1 { lines.append("  shadow-radius: \(Int(theme.sidebar.shadowRadius.rounded()))px;") }
        if abs(theme.sidebar.itemCornerRadius - 12.0) > 0.1 { lines.append("  item-radius: \(Int(theme.sidebar.itemCornerRadius.rounded()))px;") }
        if abs(theme.sidebar.itemVerticalPadding - 8.0) > 0.1 { lines.append("  item-padding: \(Int(theme.sidebar.itemVerticalPadding.rounded()))px;") }
        if abs(theme.sidebar.itemSpacing - 2.0) > 0.1 { lines.append("  item-spacing: \(Int(theme.sidebar.itemSpacing.rounded()))px;") }
        if abs(theme.sidebar.itemIconSize - 22.0) > 0.1 { lines.append("  item-icon-size: \(Int(theme.sidebar.itemIconSize.rounded()))px;") }
        if abs(theme.sidebar.itemFontSize - 13.0) > 0.1 { lines.append("  item-font-size: \(String(format: "%.1f", theme.sidebar.itemFontSize))px;") }
        if let title = theme.sidebar.brandTitle, !title.isEmpty { lines.append("  brand-title: \(title);") }
        if !theme.sidebar.showBrandHeader { lines.append("  show-brand: false;") }
        if abs(theme.sidebar.brandIconSize - 42.0) > 0.1 { lines.append("  brand-icon-size: \(Int(theme.sidebar.brandIconSize.rounded()))px;") }
        if theme.sidebar.useIndependentStyle {
            lines.append("  independent: true;")
            if let bg = theme.sidebar.lightBackgroundHex { lines.append("  bg: \(bg);") }
            if let bgEnd = theme.sidebar.lightGradientEndHex { lines.append("  bg-end: \(bgEnd);") }
            lines.append("  opacity: \(String(format: "%.2f", theme.sidebar.opacity));")
            if theme.sidebar.blur > 0.01 { lines.append("  blur: \(Int(theme.sidebar.blur.rounded()))px;") }
            if let txt = theme.sidebar.lightTextHex { lines.append("  text: \(txt);") }
            lines.append("  active-style: \(theme.sidebar.activeItemStyle.rawValue);")
            if let act = theme.sidebar.lightActiveAccentHex { lines.append("  active-accent: \(act);") }
        }
        lines.append("}")
        if theme.sidebar.darkBackgroundHex != nil
            || theme.sidebar.darkGradientEndHex != nil
            || theme.sidebar.darkTextHex != nil
            || theme.sidebar.darkActiveAccentHex != nil
            || theme.sidebar.darkBorderHex != nil {
            lines.append("")
            lines.append("sidebar[data-appearance=\"dark\"] {")
            if let v = theme.sidebar.darkBackgroundHex, !v.isEmpty { lines.append("  bg: \(v);") }
            if let v = theme.sidebar.darkGradientEndHex, !v.isEmpty { lines.append("  bg-end: \(v);") }
            if let v = theme.sidebar.darkTextHex, !v.isEmpty { lines.append("  text: \(v);") }
            if let v = theme.sidebar.darkActiveAccentHex, !v.isEmpty { lines.append("  active-accent: \(v);") }
            if let v = theme.sidebar.darkBorderHex, !v.isEmpty { lines.append("  border-color: \(v);") }
            lines.append("}")
        }
        lines.append("")
        lines.append("content {")
        lines.append("  layout: \(theme.layout.contentLayout.rawValue);")
        lines.append("  density: \(theme.style.density.rawValue);")
        lines.append("}")
        lines.append("")
        lines.append("card {")
        lines.append("  style: \(theme.style.cardStyle.rawValue);")
        lines.append("  radius: \(theme.style.cornerStyle.rawValue);")
        if let radiusPx = theme.style.cardCornerRadius {
            lines.append("  radius-px: \(Int(radiusPx.rounded()))px;")
        }
        if abs(theme.style.cardBorderWidth - 1.0) > 0.01 {
            lines.append("  border-width: \(String(format: "%.1f", theme.style.cardBorderWidth))px;")
        }
        if let v = theme.style.cardBorderColorHex, !v.isEmpty {
            lines.append("  border-color: \(v);")
        }
        if let v = theme.style.cardGradientEndHex, !v.isEmpty {
            lines.append("  gradient-end: \(v);")
        }
        if abs(theme.style.cardOpacity - 1.0) > 0.01 {
            lines.append("  opacity: \(String(format: "%.2f", theme.style.cardOpacity));")
        }
        if theme.style.cardBlur > 0.01 {
            lines.append("  blur: \(Int(theme.style.cardBlur.rounded()))px;")
        }
        if theme.style.cardInnerHighlightOpacity > 0.005 {
            lines.append("  inner-highlight: \(String(format: "%.2f", theme.style.cardInnerHighlightOpacity));")
        }
        if abs(theme.style.cardShadowOpacity - 0.08) > 0.005 {
            lines.append("  shadow-opacity: \(String(format: "%.2f", theme.style.cardShadowOpacity));")
        }
        if abs(theme.style.cardShadowRadius - 12.0) > 0.1 {
            lines.append("  shadow-radius: \(Int(theme.style.cardShadowRadius.rounded()))px;")
        }
        if let shadowHex = theme.style.cardShadowHex, !shadowHex.isEmpty {
            lines.append("  shadow-color: \(shadowHex);")
        }
        if abs(theme.style.cardPaddingScale - 1.0) > 0.01 {
            lines.append("  padding-scale: \(String(format: "%.2f", theme.style.cardPaddingScale));")
        }
        if abs(theme.style.cardRowHorizontalPadding - 20.0) > 0.1 {
            lines.append("  row-padding-x: \(Int(theme.style.cardRowHorizontalPadding.rounded()))px;")
        }
        if abs(theme.style.cardRowVerticalPaddingScale - 1.0) > 0.01 {
            lines.append("  row-padding-y-scale: \(String(format: "%.2f", theme.style.cardRowVerticalPaddingScale));")
        }
        if abs(theme.style.cardDividerOpacity - 0.45) > 0.01 {
            lines.append("  divider-opacity: \(String(format: "%.2f", theme.style.cardDividerOpacity));")
        }
        if abs(theme.style.cardSpacingScale - 1.0) > 0.01 {
            lines.append("  spacing-scale: \(String(format: "%.2f", theme.style.cardSpacingScale));")
        }
        if let topAccent = theme.style.cardTopAccentHex, !topAccent.isEmpty {
            lines.append("  top-accent: \(topAccent);")
        }
        if abs(theme.style.cardTopAccentHeight - 3.0) > 0.1 {
            lines.append("  top-accent-height: \(String(format: "%.1f", theme.style.cardTopAccentHeight))px;")
        }
        if let badge = theme.style.cardCornerBadge, !badge.isEmpty {
            lines.append("  corner-badge: \(badge);")
        }
        lines.append("}")
        lines.append("")
        lines.append("button {")
        lines.append("  style: \(theme.style.buttonStyle.rawValue);")
        lines.append("  shape: \(theme.style.buttonShape.rawValue);")
        lines.append("  size: \(theme.style.buttonSize.rawValue);")
        if let r = theme.style.buttonCornerRadius { lines.append("  radius-px: \(Int(r.rounded()))px;") }
        if abs(theme.style.buttonBorderWidth - 1.0) > 0.01 { lines.append("  border-width: \(String(format: "%.1f", theme.style.buttonBorderWidth))px;") }
        if theme.style.buttonShadowOpacity > 0.005 { lines.append("  shadow-opacity: \(String(format: "%.2f", theme.style.buttonShadowOpacity));") }
        if theme.style.buttonFontWeightBold { lines.append("  bold: true;") }
        if abs(theme.style.buttonFontSizeOffset) > 0.05 { lines.append("  font-offset: \(String(format: "%.1f", theme.style.buttonFontSizeOffset));") }
        if let toggleHex = theme.style.toggleAccentHex, !toggleHex.isEmpty { lines.append("  toggle-accent: \(toggleHex);") }
        if abs(theme.style.toggleScale - 1.0) > 0.01 { lines.append("  toggle-scale: \(String(format: "%.2f", theme.style.toggleScale));") }
        if let secBg = theme.style.secondaryButtonBgHex, !secBg.isEmpty { lines.append("  secondary-bg: \(secBg);") }
        if let secBorder = theme.style.secondaryButtonBorderHex, !secBorder.isEmpty { lines.append("  secondary-border: \(secBorder);") }
        if let v = theme.style.dropdownBgHex, !v.isEmpty { lines.append("  dropdown-bg: \(v);") }
        if let v = theme.style.dropdownBorderHex, !v.isEmpty { lines.append("  dropdown-border: \(v);") }
        if let r = theme.style.dropdownCornerRadius { lines.append("  dropdown-radius: \(Int(r.rounded()))px;") }
        if let segAccent = theme.style.segmentedAccentHex, !segAccent.isEmpty { lines.append("  segmented-accent: \(segAccent);") }
        if let v = theme.style.segmentedTrackBgHex, !v.isEmpty { lines.append("  segmented-track: \(v);") }
        if let r = theme.style.segmentedCornerRadius { lines.append("  segmented-radius: \(Int(r.rounded()))px;") }
        if let v = theme.style.segmentedSelectedTextHex, !v.isEmpty { lines.append("  segmented-text: \(v);") }
        if let inputBg = theme.style.inputBgHex, !inputBg.isEmpty { lines.append("  input-bg: \(inputBg);") }
        if let v = theme.style.inputBorderHex, !v.isEmpty { lines.append("  input-border: \(v);") }
        if let inputFocus = theme.style.inputFocusBorderHex, !inputFocus.isEmpty { lines.append("  input-focus-border: \(inputFocus);") }
        if let r = theme.style.inputCornerRadius { lines.append("  input-radius: \(Int(r.rounded()))px;") }
        if abs(theme.style.inputHeight - 30.0) > 0.1 { lines.append("  input-height: \(Int(theme.style.inputHeight.rounded()))px;") }
        lines.append("}")
        lines.append("")
        lines.append("typography {")
        lines.append("  font-design: \(theme.style.fontDesign.rawValue);")
        if let family = theme.style.customFontFamily, !family.isEmpty {
            lines.append("  font-family: \(family);")
        }
        if theme.style.bodyFontWeight != .regular {
            lines.append("  body-weight: \(theme.style.bodyFontWeight.rawValue);")
        }
        if abs(theme.style.letterSpacing) > 0.01 {
            lines.append("  letter-spacing: \(String(format: "%.2f", theme.style.letterSpacing));")
        }
        if abs(theme.style.lineSpacing - 2.0) > 0.05 {
            lines.append("  line-spacing: \(String(format: "%.1f", theme.style.lineSpacing));")
        }
        if abs(theme.style.fontScale - 1.0) > 0.01 {
            lines.append("  font-scale: \(String(format: "%.2f", theme.style.fontScale));")
        }
        if abs(theme.style.pageTitleScale - 1.0) > 0.01 {
            lines.append("  title-scale: \(String(format: "%.2f", theme.style.pageTitleScale));")
        }
        if abs(theme.style.sectionHeaderScale - 1.0) > 0.01 {
            lines.append("  section-scale: \(String(format: "%.2f", theme.style.sectionHeaderScale));")
        }
        if abs(theme.style.captionScale - 1.0) > 0.01 {
            lines.append("  caption-scale: \(String(format: "%.2f", theme.style.captionScale));")
        }
        if theme.style.headingWeightBold {
            lines.append("  heading-bold: true;")
        }
        if let tp = theme.light.textPrimary, !tp.isEmpty {
            lines.append("  text-primary: \(tp);")
        }
        if let ts = theme.light.textSecondary, !ts.isEmpty {
            lines.append("  text-secondary: \(ts);")
        }
        lines.append("}")
        if theme.dark.textPrimary != nil || theme.dark.textSecondary != nil {
            lines.append("")
            lines.append("typography[data-appearance=\"dark\"] {")
            if let tp = theme.dark.textPrimary, !tp.isEmpty { lines.append("  text-primary: \(tp);") }
            if let ts = theme.dark.textSecondary, !ts.isEmpty { lines.append("  text-secondary: \(ts);") }
            lines.append("}")
        }

        // L2 同类组件覆写
        for role in theme.roleOverrides.keys.sorted() {
            guard let ov = theme.roleOverrides[role], !ov.isEmpty else { continue }
            lines.append("")
            lines.append("[data-role=\"\(role)\"] {")
            serializeOverrideProperties(ov, into: &lines)
            lines.append("}")
            if ov.hasDarkOverrides {
                lines.append("")
                lines.append("[data-role=\"\(role)\"][data-appearance=\"dark\"] {")
                serializeDarkOverrideProperties(ov, into: &lines)
                lines.append("}")
            }
        }

        // L3 页面/插件 + 组件角色覆写
        for pageID in theme.pageOverrides.keys.sorted() {
            guard let roleMap = theme.pageOverrides[pageID] else { continue }
            for role in roleMap.keys.sorted() {
                guard let ov = roleMap[role], !ov.isEmpty else { continue }
                lines.append("")
                lines.append("[data-page=\"\(pageID)\"][data-role=\"\(role)\"] {")
                serializeOverrideProperties(ov, into: &lines)
                lines.append("}")
                if ov.hasDarkOverrides {
                    lines.append("")
                    lines.append("[data-page=\"\(pageID)\"][data-role=\"\(role)\"][data-appearance=\"dark\"] {")
                    serializeDarkOverrideProperties(ov, into: &lines)
                    lines.append("}")
                }
            }
        }

        // 复用命名样式类
        for classID in theme.styleClasses.keys.sorted() {
            guard let sc = theme.styleClasses[classID] else { continue }
            lines.append("")
            lines.append(".ob-class-\(classID) {")
            lines.append("  name: \(sc.name);")
            serializeOverrideProperties(sc.override, into: &lines)
            lines.append("}")
            if sc.override.hasDarkOverrides {
                lines.append("")
                lines.append(".ob-class-\(classID)[data-appearance=\"dark\"] {")
                serializeDarkOverrideProperties(sc.override, into: &lines)
                lines.append("}")
            }
        }

        // L4 单元素局部覆写与样式类绑定
        let allElementIDs = Set(theme.elementOverrides.keys).union(theme.elementClassBindings.keys).sorted()
        for elementID in allElementIDs {
            let ov = theme.elementOverrides[elementID]
            let boundClass = theme.elementClassBindings[elementID]
            guard (ov != nil && !(ov?.isEmpty ?? true)) || (boundClass != nil && !(boundClass?.isEmpty ?? true)) else { continue }
            lines.append("")
            lines.append("[data-id=\"\(elementID)\"] {")
            if let boundClass, !boundClass.isEmpty {
                lines.append("  class: \(boundClass);")
            }
            if let ov, !ov.isEmpty {
                serializeOverrideProperties(ov, into: &lines)
            }
            lines.append("}")
            if let ov, ov.hasDarkOverrides {
                lines.append("")
                lines.append("[data-id=\"\(elementID)\"][data-appearance=\"dark\"] {")
                serializeDarkOverrideProperties(ov, into: &lines)
                lines.append("}")
            }
        }

        // 自由装饰贴纸图层
        for sticker in theme.stickers {
            lines.append("")
            lines.append("sticker[data-id=\"\(sticker.id)\"] {")
            lines.append("  name: \(sticker.name);")
            lines.append("  kind: \(sticker.kind.rawValue);")
            lines.append("  value: \(sticker.value);")
            lines.append("  x: \(String(format: "%.3f", sticker.xRatio));")
            lines.append("  y: \(String(format: "%.3f", sticker.yRatio));")
            lines.append("  width: \(Int(sticker.width.rounded()))px;")
            if abs(sticker.rotation) > 0.1 { lines.append("  rotation: \(String(format: "%.1f", sticker.rotation));") }
            lines.append("  opacity: \(String(format: "%.2f", sticker.opacity));")
            if sticker.flipHorizontal { lines.append("  flip-h: true;") }
            if sticker.flipVertical { lines.append("  flip-v: true;") }
            if let v = sticker.colorHex { lines.append("  color: \(v);") }
            if let v = sticker.backgroundHex { lines.append("  bg: \(v);") }
            if sticker.cornerRadius > 0.1 { lines.append("  radius-px: \(Int(sticker.cornerRadius.rounded()))px;") }
            if sticker.shadowRadius > 0.1 { lines.append("  shadow: \(Int(sticker.shadowRadius.rounded()))px;") }
            if let anchor = sticker.anchor, anchor != .ratio { lines.append("  anchor: \(anchor.rawValue);") }
            if let inset = sticker.safeInset { lines.append("  safe-inset: \(Int(inset.rounded()))px;") }
            lines.append("  layer: \(sticker.layer.rawValue);")
            if !sticker.isVisible { lines.append("  visible: false;") }
            if sticker.isLocked { lines.append("  locked: true;") }
            lines.append("}")
        }

        return lines.joined(separator: "\n")
    }

    public static func parse(_ css: String, onto base: OneBoardThemeDefinition) -> OneBoardCSSParseResult {
        var result = base
        var diagnostics: [OneBoardCSSDiagnostic] = []
        let cleaned = stripBlockComments(in: css)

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
            let selectorLower = selectorRaw.lowercased()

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
                if value.hasSuffix("px"), prop != "name", prop != "value", prop != "brand-title", prop != "corner-badge", prop != "font-family" {
                    value = String(value.dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                }

                if let errorMsg = apply(selectorRaw: selectorRaw, selectorLower: selectorLower, property: prop, value: value, to: &result) {
                    diagnostics.append(OneBoardCSSDiagnostic(line: lineNum, message: errorMsg))
                }
            }

            index = cleaned.index(after: closeBrace)
        }

        // 同步旧版字段以便下游兼容
        result.style.surfaceMaterial = result.background.kind == .translucent ? .translucent : .solid
        result.style.sidebarIconStyle = result.style.iconTintMode == .monochrome ? .monochrome : .colorfulBadge
        // 清理空覆写项
        result.elementOverrides = result.elementOverrides.filter { !$0.value.isEmpty }
        result.roleOverrides = result.roleOverrides.filter { !$0.value.isEmpty }
        result.pageOverrides = result.pageOverrides.compactMapValues { roleMap in
            let filtered = roleMap.filter { !$0.value.isEmpty }
            return filtered.isEmpty ? nil : filtered
        }
        result.elementClassBindings = result.elementClassBindings.filter { !$0.value.isEmpty }

        return OneBoardCSSParseResult(theme: result, diagnostics: diagnostics)
    }

    private static func extractAttribute(_ attrName: String, from selectorRaw: String) -> String? {
        guard let start = selectorRaw.range(of: "\(attrName)=", options: .caseInsensitive)?.upperBound else {
            return nil
        }
        let remainder = selectorRaw[start...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !remainder.isEmpty else { return nil }
        if remainder.hasPrefix("\"") || remainder.hasPrefix("'") {
            let quote = remainder.first!
            let innerStart = remainder.index(after: remainder.startIndex)
            guard let innerEnd = remainder[innerStart...].firstIndex(of: quote) else { return nil }
            let val = String(remainder[innerStart..<innerEnd])
            return val.isEmpty ? nil : val
        }
        let stop = remainder.firstIndex(where: { $0 == "]" || $0 == " " }) ?? remainder.endIndex
        let val = String(remainder[..<stop])
        return val.isEmpty ? nil : val
    }

    private static func extractDataID(from selectorRaw: String) -> String? {
        extractAttribute("data-id", from: selectorRaw)
    }

    private static func serializeOverrideProperties(_ ov: OneBoardElementStyleOverride, into lines: inout [String]) {
        if let v = ov.backgroundHex { lines.append("  bg: \(v);") }
        if let v = ov.backgroundEndHex { lines.append("  bg-end: \(v);") }
        if let v = ov.opacity { lines.append("  opacity: \(String(format: "%.2f", v));") }
        if let v = ov.blur { lines.append("  blur: \(Int(v.rounded()))px;") }
        if let v = ov.cornerRadius { lines.append("  radius-px: \(Int(v.rounded()))px;") }
        if let v = ov.borderColorHex { lines.append("  border-color: \(v);") }
        if let v = ov.borderWidth { lines.append("  border-width: \(String(format: "%.1f", v))px;") }
        if let v = ov.textColorHex { lines.append("  text: \(v);") }
        if let v = ov.fontScale { lines.append("  font-scale: \(String(format: "%.2f", v));") }
        if let v = ov.shadowOpacity { lines.append("  shadow-opacity: \(String(format: "%.2f", v));") }
        if let v = ov.shadowRadius { lines.append("  shadow-radius: \(Int(v.rounded()))px;") }
        if let v = ov.shadowColorHex { lines.append("  shadow-color: \(v);") }
        if let v = ov.paddingScale { lines.append("  padding-scale: \(String(format: "%.2f", v));") }
        if let v = ov.topAccentHex { lines.append("  top-accent: \(v);") }
        if let v = ov.cornerBadge { lines.append("  corner-badge: \(v);") }
        if let v = ov.accentHex { lines.append("  accent: \(v);") }
        if ov.isHidden { lines.append("  hidden: true;") }
    }

    private static func serializeDarkOverrideProperties(_ ov: OneBoardElementStyleOverride, into lines: inout [String]) {
        if let v = ov.darkBackgroundHex { lines.append("  bg: \(v);") }
        if let v = ov.darkBackgroundEndHex { lines.append("  bg-end: \(v);") }
        if let v = ov.darkBorderColorHex { lines.append("  border-color: \(v);") }
        if let v = ov.darkTextColorHex { lines.append("  text: \(v);") }
        if let v = ov.darkAccentHex { lines.append("  accent: \(v);") }
    }

    private static func apply(
        selectorRaw: String,
        selectorLower: String,
        property: String,
        value: String,
        to theme: inout OneBoardThemeDefinition
    ) -> String? {
        if selectorLower.hasPrefix("sticker["), let stickerID = extractDataID(from: selectorRaw) {
            return applyStickerProperty(stickerID: stickerID, property: property, value: value, to: &theme)
        }
        if selectorLower.hasPrefix(".ob-class-") {
            let isDark = selectorLower.contains("[data-appearance=\"dark\"]") || selectorLower.contains("[data-appearance='dark']")
            let rawAfter = String(selectorRaw.dropFirst(".ob-class-".count))
            let classID = rawAfter.split(separator: "[", maxSplits: 1).first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            guard !classID.isEmpty else { return L10n.format("未知选择器：%@", selectorRaw) }
            return applyStyleClassProperty(classID: classID, property: property, value: value, isDark: isDark, to: &theme)
        }
        if selectorLower.contains("[data-page="), selectorLower.contains("[data-role="),
           let pageID = extractAttribute("data-page", from: selectorRaw),
           let role = extractAttribute("data-role", from: selectorRaw) {
            let isDark = selectorLower.contains("[data-appearance=\"dark\"]") || selectorLower.contains("[data-appearance='dark']")
            return applyPageRoleOverrideProperty(pageID: pageID, role: role, property: property, value: value, isDark: isDark, to: &theme)
        }
        if selectorLower.hasPrefix("[data-role="), let role = extractAttribute("data-role", from: selectorRaw) {
            let isDark = selectorLower.contains("[data-appearance=\"dark\"]") || selectorLower.contains("[data-appearance='dark']")
            return applyRoleOverrideProperty(role: role, property: property, value: value, isDark: isDark, to: &theme)
        }
        if selectorLower.hasPrefix("[data-id="), let elementID = extractDataID(from: selectorRaw) {
            let isDark = selectorLower.contains("[data-appearance=\"dark\"]") || selectorLower.contains("[data-appearance='dark']")
            return applyElementOverrideProperty(elementID: elementID, property: property, value: value, isDark: isDark, to: &theme)
        }
        if selectorLower.contains(":root") && selectorLower.contains("dark") {
            return applyPaletteProperty(property, value: value, to: &theme.dark)
        }
        if selectorLower == ":root" || selectorLower.contains(":root") {
            return applyPaletteProperty(property, value: value, to: &theme.light)
        }
        if selectorLower.hasPrefix("sidebar") && selectorLower.contains("dark") {
            return applySidebarDarkProperty(property, value: value, to: &theme.sidebar)
        }
        if selectorLower.hasPrefix("typography") && selectorLower.contains("dark") {
            return applyTypographyDarkProperty(property, value: value, to: &theme.dark)
        }

        switch selectorLower {
        case "window":
            return applyWindowProperty(property, value: value, to: &theme.background)
        case "sidebar":
            return applySidebarProperty(property, value: value, to: &theme)
        case "content":
            switch property {
            case "layout":
                guard let layout = parseContentLayout(value) else { return L10n.format("不支持的 layout：%@", value) }
                theme.layout.contentLayout = layout
            case "density":
                guard let density = OneBoardInterfaceDensity(rawValue: value.lowercased()) else { return L10n.format("不支持的 density：%@", value) }
                theme.style.density = density
            default:
                return L10n.format("未知属性：%@", property)
            }
        case "card":
            return applyCardProperty(property, value: value, to: &theme.style)
        case "button":
            return applyButtonProperty(property, value: value, to: &theme.style)
        case "typography":
            return applyTypographyProperty(property, value: value, to: &theme)
        default:
            return L10n.format("未知选择器：%@", selectorRaw)
        }
        return nil
    }

    private static func applyWindowProperty(_ property: String, value: String, to bg: inout OneBoardBackgroundConfig) -> String? {
        switch property {
        case "background-type", "background":
            guard let kind = parseBackgroundKind(value) else { return L10n.format("不支持的 background-type：%@", value) }
            bg.kind = kind
        case "gradient-mode":
            guard let mode = OneBoardGradientMode(rawValue: value.lowercased()) else { return L10n.format("不支持的 gradient-mode：%@", value) }
            bg.gradientMode = mode
        case "gradient-start":
            guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }
            bg.lightGradientStartHex = normalizedHex(value)
        case "gradient-mid":
            if value.lowercased() == "none" { bg.lightGradientMidHex = nil }
            else { guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }; bg.lightGradientMidHex = normalizedHex(value) }
        case "gradient-extra":
            if value.lowercased() == "none" { bg.lightGradientExtraHex = nil }
            else { guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }; bg.lightGradientExtraHex = normalizedHex(value) }
        case "gradient-end":
            guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }
            bg.lightGradientEndHex = normalizedHex(value)
        case "dark-gradient-start":
            guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }
            bg.darkGradientStartHex = normalizedHex(value)
        case "dark-gradient-mid":
            if value.lowercased() == "none" { bg.darkGradientMidHex = nil }
            else { guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }; bg.darkGradientMidHex = normalizedHex(value) }
        case "dark-gradient-extra":
            if value.lowercased() == "none" { bg.darkGradientExtraHex = nil }
            else { guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }; bg.darkGradientExtraHex = normalizedHex(value) }
        case "dark-gradient-end":
            guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }
            bg.darkGradientEndHex = normalizedHex(value)
        case "gradient-angle":
            guard let angle = Double(value) else { return L10n.format("无效角度：%@", value) }
            bg.gradientAngle = angle
        case "wallpaper-mode":
            guard let m = OneBoardWallpaperContentMode(rawValue: value.lowercased()) else { return L10n.format("不支持的 wallpaper-mode：%@", value) }
            bg.wallpaperContentMode = m
        case "wallpaper-scale":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            bg.wallpaperScale = min(2.5, max(0.5, v))
        case "wallpaper-offset-x":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            bg.wallpaperOffsetX = min(0.5, max(-0.5, v))
        case "wallpaper-offset-y":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            bg.wallpaperOffsetY = min(0.5, max(-0.5, v))
        case "wallpaper-brightness":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            bg.wallpaperBrightness = min(0.4, max(-0.4, v))
        case "wallpaper-saturation":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            bg.wallpaperSaturation = min(2.0, max(0.0, v))
        case "wallpaper-blur":
            guard let blur = Double(value) else { return L10n.format("无效模糊值：%@", value) }
            bg.wallpaperBlur = min(40, max(0, blur))
        case "wallpaper-dim":
            guard let dim = Double(value) else { return L10n.format("无效蒙层透明度：%@", value) }
            bg.wallpaperDimOpacity = min(0.85, max(0, dim))
        case "pattern":
            guard let p = OneBoardBackgroundPattern(rawValue: value.lowercased()) else { return L10n.format("不支持的 pattern：%@", value) }
            bg.patternKind = p
        case "pattern-opacity":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            bg.patternOpacity = min(0.45, max(0.0, v))
        case "pattern-spacing":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            bg.patternSpacing = min(48.0, max(8.0, v))
        case "pattern-color":
            if value.lowercased() == "none" { bg.patternColorHex = nil }
            else { guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }; bg.patternColorHex = normalizedHex(value) }
        case "mascot-placement":
            guard let p = OneBoardMascotPlacement(rawValue: value) else { return L10n.format("不支持的 mascot-placement：%@", value) }
            bg.mascotPlacement = p
        case "mascot-size":
            guard let sz = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            bg.mascotSize = min(280, max(60, sz))
        case "mascot-opacity":
            guard let op = Double(value) else { return L10n.format("无效数值：%@", value) }
            bg.mascotOpacity = min(1.0, max(0.1, op))
        default:
            return L10n.format("未知属性：%@", property)
        }
        return nil
    }

    private static func applySidebarProperty(_ property: String, value: String, to theme: inout OneBoardThemeDefinition) -> String? {
        switch property {
        case "position":
            guard let pos = OneBoardSidebarPosition(rawValue: value.lowercased()) else { return L10n.format("不支持的侧栏位置：%@", value) }
            theme.layout.sidebarPosition = pos
        case "width":
            guard let w = parseNumeric(value) else { return L10n.format("无效宽度：%@", value) }
            theme.layout.sidebarWidth = min(280, max(180, w))
        case "icon-shape":
            guard let shape = parseIconShape(value) else { return L10n.format("不支持的 icon-shape：%@", value) }
            theme.style.iconShape = shape
        case "icon-tint":
            guard let tint = parseIconTint(value) else { return L10n.format("不支持的 icon-tint：%@", value) }
            theme.style.iconTintMode = tint
        case "icon-corner-ratio":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            theme.style.iconCornerRatio = min(0.5, max(0.0, v))
        case "icon-shadow":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            theme.style.iconShadowOpacity = min(0.4, max(0.0, v))
        case "radius-px":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            theme.sidebar.cornerRadius = min(28.0, max(0.0, v))
        case "margin":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            theme.sidebar.outerMargin = min(28.0, max(0.0, v))
        case "padding":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            theme.sidebar.innerPadding = min(24.0, max(6.0, v))
        case "border-width":
            guard let v = parseNumeric(value) else { return L10n.format("border-width 数值无效：%@", value) }
            theme.sidebar.borderWidth = min(2.5, max(0.0, v))
        case "border-color":
            if value.lowercased() == "none" { theme.sidebar.lightBorderHex = nil }
            else { guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }; theme.sidebar.lightBorderHex = normalizedHex(value) }
        case "shadow-opacity":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            theme.sidebar.shadowOpacity = min(0.45, max(0.0, v))
        case "shadow-radius":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            theme.sidebar.shadowRadius = min(28.0, max(0.0, v))
        case "item-radius":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            theme.sidebar.itemCornerRadius = min(20.0, max(4.0, v))
        case "item-padding":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            theme.sidebar.itemVerticalPadding = min(14.0, max(4.0, v))
        case "item-spacing":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            theme.sidebar.itemSpacing = min(12.0, max(0.0, v))
        case "item-icon-size":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            theme.sidebar.itemIconSize = min(28.0, max(16.0, v))
        case "item-font-size":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            theme.sidebar.itemFontSize = min(16.0, max(11.0, v))
        case "brand-title":
            theme.sidebar.brandTitle = (value.lowercased() == "none" || value.isEmpty) ? nil : value
        case "show-brand":
            guard let b = parseBool(value) else { return L10n.format("无效布尔值：%@", value) }
            theme.sidebar.showBrandHeader = b
        case "brand-icon-size":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            theme.sidebar.brandIconSize = min(56.0, max(28.0, v))
        case "independent":
            guard let b = parseBool(value) else { return L10n.format("无效布尔值：%@", value) }
            theme.sidebar.useIndependentStyle = b
        case "bg":
            guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }
            theme.sidebar.lightBackgroundHex = normalizedHex(value)
        case "bg-end":
            guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }
            theme.sidebar.lightGradientEndHex = normalizedHex(value)
        case "opacity":
            guard let op = Double(value) else { return L10n.format("opacity 数值无效：%@", value) }
            theme.sidebar.opacity = min(1.0, max(0.2, op))
        case "blur":
            guard let blur = parseNumeric(value) else { return L10n.format("blur 数值无效：%@", value) }
            theme.sidebar.blur = min(24.0, max(0.0, blur))
        case "text":
            guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }
            theme.sidebar.lightTextHex = normalizedHex(value)
        case "active-style":
            guard let activeStyle = OneBoardSidebarActiveStyle(rawValue: value) else { return L10n.format("不支持的 active-style：%@", value) }
            theme.sidebar.activeItemStyle = activeStyle
        case "active-accent":
            guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }
            theme.sidebar.lightActiveAccentHex = normalizedHex(value)
        default:
            return L10n.format("未知属性：%@", property)
        }
        return nil
    }

    private static func applySidebarDarkProperty(_ property: String, value: String, to sidebar: inout OneBoardSidebarThemeTokens) -> String? {
        switch property {
        case "bg":
            if value.lowercased() == "none" { sidebar.darkBackgroundHex = nil }
            else { guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }; sidebar.darkBackgroundHex = normalizedHex(value) }
        case "bg-end":
            if value.lowercased() == "none" { sidebar.darkGradientEndHex = nil }
            else { guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }; sidebar.darkGradientEndHex = normalizedHex(value) }
        case "text":
            if value.lowercased() == "none" { sidebar.darkTextHex = nil }
            else { guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }; sidebar.darkTextHex = normalizedHex(value) }
        case "active-accent":
            if value.lowercased() == "none" { sidebar.darkActiveAccentHex = nil }
            else { guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }; sidebar.darkActiveAccentHex = normalizedHex(value) }
        case "border-color":
            if value.lowercased() == "none" { sidebar.darkBorderHex = nil }
            else { guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }; sidebar.darkBorderHex = normalizedHex(value) }
        default:
            return L10n.format("未知属性：%@", property)
        }
        return nil
    }

    private static func applyCardProperty(_ property: String, value: String, to style: inout OneBoardThemeStyleTokens) -> String? {
        switch property {
        case "style":
            guard let card = OneBoardCardStyle(rawValue: value.lowercased()) else { return L10n.format("不支持的 card style：%@", value) }
            style.cardStyle = card
        case "radius":
            guard let radius = OneBoardCornerStyle(rawValue: value.lowercased()) else { return L10n.format("不支持的 radius：%@", value) }
            style.cornerStyle = radius
        case "radius-px":
            guard let r = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            style.cardCornerRadius = min(28.0, max(0.0, r))
        case "border-width":
            guard let w = parseNumeric(value) else { return L10n.format("border-width 数值无效：%@", value) }
            style.cardBorderWidth = min(3.0, max(0.0, w))
        case "border-color":
            if value.lowercased() == "none" { style.cardBorderColorHex = nil }
            else { guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }; style.cardBorderColorHex = normalizedHex(value) }
        case "gradient-end":
            if value.lowercased() == "none" { style.cardGradientEndHex = nil }
            else { guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }; style.cardGradientEndHex = normalizedHex(value) }
        case "opacity":
            guard let op = Double(value) else { return L10n.format("opacity 数值无效：%@", value) }
            style.cardOpacity = min(1.0, max(0.2, op))
        case "blur":
            guard let blur = parseNumeric(value) else { return L10n.format("blur 数值无效：%@", value) }
            style.cardBlur = min(24.0, max(0.0, blur))
        case "inner-highlight":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            style.cardInnerHighlightOpacity = min(0.6, max(0.0, v))
        case "shadow-opacity":
            guard let op = Double(value) else { return L10n.format("无效数值：%@", value) }
            style.cardShadowOpacity = min(0.45, max(0.0, op))
        case "shadow-radius":
            guard let r = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            style.cardShadowRadius = min(28.0, max(0.0, r))
        case "shadow-color":
            if value.lowercased() == "none" { style.cardShadowHex = nil }
            else { guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }; style.cardShadowHex = normalizedHex(value) }
        case "padding-scale":
            guard let s = Double(value) else { return L10n.format("无效数值：%@", value) }
            style.cardPaddingScale = min(1.35, max(0.75, s))
        case "row-padding-x":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            style.cardRowHorizontalPadding = min(32.0, max(10.0, v))
        case "row-padding-y-scale":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            style.cardRowVerticalPaddingScale = min(1.6, max(0.6, v))
        case "divider-opacity":
            guard let op = Double(value) else { return L10n.format("无效数值：%@", value) }
            style.cardDividerOpacity = min(1.0, max(0.0, op))
        case "spacing-scale":
            guard let s = Double(value) else { return L10n.format("无效数值：%@", value) }
            style.cardSpacingScale = min(1.5, max(0.6, s))
        case "top-accent":
            style.cardTopAccentHex = (value.lowercased() == "none" || value.isEmpty) ? nil : value
        case "top-accent-height":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            style.cardTopAccentHeight = min(8.0, max(2.0, v))
        case "corner-badge":
            style.cardCornerBadge = (value.lowercased() == "none" || value.isEmpty) ? nil : value
        default:
            return L10n.format("未知属性：%@", property)
        }
        return nil
    }

    private static func applyButtonProperty(_ property: String, value: String, to style: inout OneBoardThemeStyleTokens) -> String? {
        switch property {
        case "style":
            guard let btn = OneBoardButtonStyle(rawValue: value.lowercased()) else { return L10n.format("不支持的 button style：%@", value) }
            style.buttonStyle = btn
        case "shape":
            guard let shape = OneBoardButtonShape(rawValue: value.lowercased()) else { return L10n.format("不支持的 button shape：%@", value) }
            style.buttonShape = shape
        case "size":
            guard let size = OneBoardButtonSize(rawValue: value.lowercased()) else { return L10n.format("不支持的 button size：%@", value) }
            style.buttonSize = size
        case "radius-px":
            guard let r = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            style.buttonCornerRadius = min(24.0, max(0.0, r))
        case "border-width":
            guard let w = parseNumeric(value) else { return L10n.format("border-width 数值无效：%@", value) }
            style.buttonBorderWidth = min(2.5, max(0.0, w))
        case "shadow-opacity":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            style.buttonShadowOpacity = min(0.35, max(0.0, v))
        case "bold":
            guard let b = parseBool(value) else { return L10n.format("无效布尔值：%@", value) }
            style.buttonFontWeightBold = b
        case "font-offset":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            style.buttonFontSizeOffset = min(4.0, max(-2.0, v))
        case "toggle-accent":
            return setOptionalHex(value, on: &style.toggleAccentHex)
        case "toggle-scale":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            style.toggleScale = min(1.2, max(0.8, v))
        case "secondary-bg":
            return setOptionalHex(value, on: &style.secondaryButtonBgHex)
        case "secondary-border":
            return setOptionalHex(value, on: &style.secondaryButtonBorderHex)
        case "dropdown-bg":
            return setOptionalHex(value, on: &style.dropdownBgHex)
        case "dropdown-border":
            return setOptionalHex(value, on: &style.dropdownBorderHex)
        case "dropdown-radius":
            guard let r = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            style.dropdownCornerRadius = min(20.0, max(0.0, r))
        case "segmented-accent":
            return setOptionalHex(value, on: &style.segmentedAccentHex)
        case "segmented-track":
            return setOptionalHex(value, on: &style.segmentedTrackBgHex)
        case "segmented-radius":
            guard let r = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            style.segmentedCornerRadius = min(20.0, max(0.0, r))
        case "segmented-text":
            return setOptionalHex(value, on: &style.segmentedSelectedTextHex)
        case "input-bg":
            return setOptionalHex(value, on: &style.inputBgHex)
        case "input-border":
            return setOptionalHex(value, on: &style.inputBorderHex)
        case "input-focus-border":
            return setOptionalHex(value, on: &style.inputFocusBorderHex)
        case "input-radius":
            guard let r = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            style.inputCornerRadius = min(20.0, max(0.0, r))
        case "input-height":
            guard let h = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            style.inputHeight = min(38.0, max(24.0, h))
        default:
            return L10n.format("未知属性：%@", property)
        }
        return nil
    }

    private static func applyTypographyProperty(_ property: String, value: String, to theme: inout OneBoardThemeDefinition) -> String? {
        switch property {
        case "font-design":
            guard let design = OneBoardFontDesign(rawValue: value.lowercased()) else { return L10n.format("不支持的 font-design：%@", value) }
            theme.style.fontDesign = design
        case "font-family":
            theme.style.customFontFamily = (value.lowercased() == "none" || value.isEmpty) ? nil : value
        case "body-weight":
            guard let w = OneBoardFontWeightOption(rawValue: value.lowercased()) else { return L10n.format("不支持的 body-weight：%@", value) }
            theme.style.bodyFontWeight = w
        case "letter-spacing":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            theme.style.letterSpacing = min(2.5, max(-0.5, v))
        case "line-spacing":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            theme.style.lineSpacing = min(10.0, max(0.0, v))
        case "font-scale":
            guard let s = Double(value) else { return L10n.format("无效数值：%@", value) }
            theme.style.fontScale = min(1.15, max(0.90, s))
        case "title-scale":
            guard let s = Double(value) else { return L10n.format("无效数值：%@", value) }
            theme.style.pageTitleScale = min(1.30, max(0.85, s))
        case "section-scale":
            guard let s = Double(value) else { return L10n.format("无效数值：%@", value) }
            theme.style.sectionHeaderScale = min(1.30, max(0.85, s))
        case "caption-scale":
            guard let s = Double(value) else { return L10n.format("无效数值：%@", value) }
            theme.style.captionScale = min(1.25, max(0.85, s))
        case "heading-bold":
            guard let b = parseBool(value) else { return L10n.format("无效布尔值：%@", value) }
            theme.style.headingWeightBold = b
        case "text-primary":
            return setOptionalHex(value, on: &theme.light.textPrimary)
        case "text-secondary":
            return setOptionalHex(value, on: &theme.light.textSecondary)
        default:
            return L10n.format("未知属性：%@", property)
        }
        return nil
    }

    private static func applyTypographyDarkProperty(_ property: String, value: String, to palette: inout OneBoardThemePaletteTokens) -> String? {
        switch property {
        case "text-primary":
            return setOptionalHex(value, on: &palette.textPrimary)
        case "text-secondary":
            return setOptionalHex(value, on: &palette.textSecondary)
        default:
            return L10n.format("未知属性：%@", property)
        }
    }

    private static func applyOverrideProperty(_ property: String, value: String, isDark: Bool = false, to ov: inout OneBoardElementStyleOverride) -> String? {
        if isDark {
            switch property {
            case "bg": if let err = setOptionalHex(value, on: &ov.darkBackgroundHex) { return err }
            case "bg-end": if let err = setOptionalHex(value, on: &ov.darkBackgroundEndHex) { return err }
            case "border-color": if let err = setOptionalHex(value, on: &ov.darkBorderColorHex) { return err }
            case "text": if let err = setOptionalHex(value, on: &ov.darkTextColorHex) { return err }
            case "accent": if let err = setOptionalHex(value, on: &ov.darkAccentHex) { return err }
            default:
                return L10n.format("暗色覆写不支持属性：%@", property)
            }
            return nil
        }
        switch property {
        case "bg": if let err = setOptionalHex(value, on: &ov.backgroundHex) { return err }
        case "bg-end": if let err = setOptionalHex(value, on: &ov.backgroundEndHex) { return err }
        case "opacity":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            ov.opacity = min(1.0, max(0.1, v))
        case "blur":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            ov.blur = min(24.0, max(0.0, v))
        case "radius-px":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            ov.cornerRadius = min(32.0, max(0.0, v))
        case "border-color": if let err = setOptionalHex(value, on: &ov.borderColorHex) { return err }
        case "border-width":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            ov.borderWidth = min(3.0, max(0.0, v))
        case "text": if let err = setOptionalHex(value, on: &ov.textColorHex) { return err }
        case "font-scale":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            ov.fontScale = min(1.5, max(0.75, v))
        case "shadow-opacity":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            ov.shadowOpacity = min(0.45, max(0.0, v))
        case "shadow-radius":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            ov.shadowRadius = min(28.0, max(0.0, v))
        case "shadow-color": if let err = setOptionalHex(value, on: &ov.shadowColorHex) { return err }
        case "padding-scale":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            ov.paddingScale = min(1.6, max(0.6, v))
        case "top-accent": ov.topAccentHex = (value.lowercased() == "none" || value.isEmpty) ? nil : value
        case "corner-badge": ov.cornerBadge = (value.lowercased() == "none" || value.isEmpty) ? nil : value
        case "accent": if let err = setOptionalHex(value, on: &ov.accentHex) { return err }
        case "hidden":
            guard let b = parseBool(value) else { return L10n.format("无效布尔值：%@", value) }
            ov.isHidden = b
        default:
            return L10n.format("未知属性：%@", property)
        }
        return nil
    }

    private static func applyElementOverrideProperty(elementID: String, property: String, value: String, isDark: Bool = false, to theme: inout OneBoardThemeDefinition) -> String? {
        if property == "class" {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.lowercased() == "none" {
                theme.elementClassBindings.removeValue(forKey: elementID)
            } else {
                theme.elementClassBindings[elementID] = trimmed
            }
            return nil
        }
        var ov = theme.elementOverrides[elementID] ?? OneBoardElementStyleOverride()
        if let err = applyOverrideProperty(property, value: value, isDark: isDark, to: &ov) {
            return err
        }
        theme.elementOverrides[elementID] = ov
        return nil
    }

    private static func applyRoleOverrideProperty(role: String, property: String, value: String, isDark: Bool = false, to theme: inout OneBoardThemeDefinition) -> String? {
        var ov = theme.roleOverrides[role] ?? OneBoardElementStyleOverride()
        if let err = applyOverrideProperty(property, value: value, isDark: isDark, to: &ov) {
            return err
        }
        theme.roleOverrides[role] = ov
        return nil
    }

    private static func applyPageRoleOverrideProperty(pageID: String, role: String, property: String, value: String, isDark: Bool = false, to theme: inout OneBoardThemeDefinition) -> String? {
        var pageMap = theme.pageOverrides[pageID] ?? [:]
        var ov = pageMap[role] ?? OneBoardElementStyleOverride()
        if let err = applyOverrideProperty(property, value: value, isDark: isDark, to: &ov) {
            return err
        }
        pageMap[role] = ov
        theme.pageOverrides[pageID] = pageMap
        return nil
    }

    private static func applyStyleClassProperty(classID: String, property: String, value: String, isDark: Bool = false, to theme: inout OneBoardThemeDefinition) -> String? {
        var sc = theme.styleClasses[classID] ?? OneBoardThemeStyleClass(id: classID, name: classID)
        if property == "name" {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { sc.name = trimmed }
            theme.styleClasses[classID] = sc
            return nil
        }
        if let err = applyOverrideProperty(property, value: value, isDark: isDark, to: &sc.override) {
            return err
        }
        theme.styleClasses[classID] = sc
        return nil
    }

    private static func applyStickerProperty(stickerID: String, property: String, value: String, to theme: inout OneBoardThemeDefinition) -> String? {
        let idx: Int
        if let existing = theme.stickers.firstIndex(where: { $0.id == stickerID }) {
            idx = existing
        } else {
            theme.stickers.append(OneBoardCanvasSticker(id: stickerID, name: stickerID, kind: .emoji, value: "✨"))
            idx = theme.stickers.count - 1
        }
        switch property {
        case "name": theme.stickers[idx].name = value
        case "kind":
            guard let k = OneBoardCanvasSticker.Kind(rawValue: value) else { return L10n.format("不支持的 sticker kind：%@", value) }
            theme.stickers[idx].kind = k
        case "value": theme.stickers[idx].value = value
        case "x":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            theme.stickers[idx].xRatio = min(1.0, max(0.0, v))
        case "y":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            theme.stickers[idx].yRatio = min(1.0, max(0.0, v))
        case "width":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            theme.stickers[idx].width = min(360.0, max(24.0, v))
        case "rotation":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            theme.stickers[idx].rotation = min(180.0, max(-180.0, v))
        case "opacity":
            guard let v = Double(value) else { return L10n.format("无效数值：%@", value) }
            theme.stickers[idx].opacity = min(1.0, max(0.05, v))
        case "flip-h":
            guard let b = parseBool(value) else { return L10n.format("无效布尔值：%@", value) }
            theme.stickers[idx].flipHorizontal = b
        case "flip-v":
            guard let b = parseBool(value) else { return L10n.format("无效布尔值：%@", value) }
            theme.stickers[idx].flipVertical = b
        case "color": if let err = setOptionalHex(value, on: &theme.stickers[idx].colorHex) { return err }
        case "bg": if let err = setOptionalHex(value, on: &theme.stickers[idx].backgroundHex) { return err }
        case "anchor":
            guard let a = OneBoardCanvasSticker.Anchor(rawValue: value) else { return L10n.format("不支持的 sticker anchor：%@", value) }
            theme.stickers[idx].anchor = a
        case "safe-inset":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            theme.stickers[idx].safeInset = min(200.0, max(0.0, v))
        case "radius-px":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            theme.stickers[idx].cornerRadius = min(40.0, max(0.0, v))
        case "shadow":
            guard let v = parseNumeric(value) else { return L10n.format("无效数值：%@", value) }
            theme.stickers[idx].shadowRadius = min(24.0, max(0.0, v))
        case "layer":
            guard let l = OneBoardCanvasSticker.Layer(rawValue: value) else { return L10n.format("不支持的 sticker layer：%@", value) }
            theme.stickers[idx].layer = l
        case "visible":
            guard let b = parseBool(value) else { return L10n.format("无效布尔值：%@", value) }
            theme.stickers[idx].isVisible = b
        case "locked":
            guard let b = parseBool(value) else { return L10n.format("无效布尔值：%@", value) }
            theme.stickers[idx].isLocked = b
        default:
            return L10n.format("未知属性：%@", property)
        }
        return nil
    }

    private static func applyPaletteProperty(
        _ property: String,
        value: String,
        to palette: inout OneBoardThemePaletteTokens
    ) -> String? {
        switch property {
        case "--text-primary": return setOptionalHex(value, on: &palette.textPrimary)
        case "--text-secondary": return setOptionalHex(value, on: &palette.textSecondary)
        case "--success": return setOptionalHex(value, on: &palette.success)
        case "--warning": return setOptionalHex(value, on: &palette.warning)
        case "--destructive": return setOptionalHex(value, on: &palette.destructive)
        default: break
        }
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

    private static func setOptionalHex(_ value: String, on target: inout String?) -> String? {
        if value.lowercased() == "none" || value.isEmpty {
            target = nil
            return nil
        }
        guard isValidHex(value) else { return L10n.format("无效颜色值：%@", value) }
        target = normalizedHex(value)
        return nil
    }

    private static func parseNumeric(_ value: String) -> Double? {
        Double(value.replacingOccurrences(of: "px", with: "", options: .caseInsensitive).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func parseBool(_ value: String) -> Bool? {
        switch value.lowercased() {
        case "true", "1", "yes", "bold": return true
        case "false", "0", "no", "semibold", "normal": return false
        default: return nil
        }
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

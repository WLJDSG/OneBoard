import Foundation
import Testing
@testable import OneBoardDesignSystem

@Suite("主题 CSS 双向编译器")
struct ThemeCSSCompilerTests {
    @Test("序列化与反序列化完整主题（含布局、卡片、按钮、渐变与壁纸）")
    func serializeAndParseRoundTrip() {
        var base = OneBoardThemePresets.defaultNeutral
        base.layout.sidebarPosition = .right
        base.layout.sidebarWidth = 240
        base.layout.contentLayout = .twoColumn
        base.style.cardStyle = .glass
        base.style.buttonStyle = .pill
        base.style.iconShape = .circle
        base.style.iconTintMode = .themeAccent
        base.style.cardBorderWidth = 1.5
        base.style.cardOpacity = 0.85
        base.style.cardBlur = 12
        base.style.buttonShape = .soft
        base.style.buttonSize = .large
        base.style.cardTopAccentHex = "#E63946"
        base.style.cardCornerBadge = "🔔"
        base.style.cardPaddingScale = 1.15
        base.style.cardCornerRadius = 18
        base.style.cardShadowOpacity = 0.16
        base.style.cardShadowRadius = 20
        base.style.cardShadowHex = "#0077B6"
        base.style.fontDesign = .rounded
        base.style.fontScale = 1.05
        base.style.toggleAccentHex = "#F25C66"
        base.style.cardDividerOpacity = 0.25
        base.style.cardSpacingScale = 1.25
        base.style.secondaryButtonBgHex = "#EAECEF"
        base.style.secondaryButtonBorderHex = "#D0D7DE"
        base.style.segmentedAccentHex = "#0EA5E9"
        base.style.inputBgHex = "#F8FAFC"
        base.style.inputFocusBorderHex = "#2563EB"
        base.style.pageTitleScale = 1.15
        base.style.sectionHeaderScale = 1.10
        base.style.captionScale = 0.95
        base.style.headingWeightBold = true
        base.sidebar.useIndependentStyle = true
        base.sidebar.lightBackgroundHex = "#009FE8"
        base.sidebar.lightTextHex = "#FFFFFF"
        base.sidebar.activeItemStyle = .accentSolid
        base.sidebar.lightActiveAccentHex = "#FFD23F"
        base.background.kind = .gradient
        base.background.gradientAngle = 90
        base.background.wallpaperBlur = 22
        base.background.wallpaperDimOpacity = 0.35

        let css = OneBoardCSSCompiler.serialize(base)
        #expect(css.contains("position: right;"))
        #expect(css.contains("independent: true;"))
        #expect(css.contains("active-style: accentSolid;"))
        #expect(css.contains("layout: twoColumn;"))
        #expect(css.contains("style: glass;"))
        #expect(css.contains("radius-px: 18px;"))
        #expect(css.contains("border-width: 1.5px;"))
        #expect(css.contains("opacity: 0.85;"))
        #expect(css.contains("blur: 12px;"))
        #expect(css.contains("shadow-color: #0077B6;"))
        #expect(css.contains("font-design: rounded;"))
        #expect(css.contains("toggle-accent: #F25C66;"))
        #expect(css.contains("divider-opacity: 0.25;"))
        #expect(css.contains("spacing-scale: 1.25;"))
        #expect(css.contains("secondary-bg: #EAECEF;"))
        #expect(css.contains("segmented-accent: #0EA5E9;"))
        #expect(css.contains("title-scale: 1.15;"))
        #expect(css.contains("heading-bold: true;"))

        let parsed = OneBoardCSSCompiler.parse(css, onto: OneBoardThemePresets.defaultNeutral)
        #expect(parsed.diagnostics.isEmpty)
        #expect(parsed.theme.layout.sidebarPosition == .right)
        #expect(parsed.theme.layout.sidebarWidth == 240)
        #expect(parsed.theme.sidebar.useIndependentStyle == true)
        #expect(parsed.theme.sidebar.lightBackgroundHex == "#009FE8")
        #expect(parsed.theme.sidebar.activeItemStyle == .accentSolid)
        #expect(parsed.theme.style.cardCornerRadius == 18)
        #expect(parsed.theme.style.cardShadowHex == "#0077B6")
        #expect(parsed.theme.style.fontDesign == .rounded)
        #expect(parsed.theme.style.toggleAccentHex == "#F25C66")
        #expect(parsed.theme.style.cardDividerOpacity == 0.25)
        #expect(parsed.theme.style.cardSpacingScale == 1.25)
        #expect(parsed.theme.style.secondaryButtonBgHex == "#EAECEF")
        #expect(parsed.theme.style.secondaryButtonBorderHex == "#D0D7DE")
        #expect(parsed.theme.style.segmentedAccentHex == "#0EA5E9")
        #expect(parsed.theme.style.inputBgHex == "#F8FAFC")
        #expect(parsed.theme.style.inputFocusBorderHex == "#2563EB")
        #expect(parsed.theme.style.pageTitleScale == 1.15)
        #expect(parsed.theme.style.sectionHeaderScale == 1.10)
        #expect(parsed.theme.style.captionScale == 0.95)
        #expect(parsed.theme.style.headingWeightBold == true)
        #expect(parsed.theme.layout.contentLayout == .twoColumn)
        #expect(parsed.theme.style.cardStyle == .glass)
        #expect(parsed.theme.style.buttonStyle == .pill)
        #expect(parsed.theme.style.buttonShape == .soft)
        #expect(parsed.theme.style.buttonSize == .large)
        #expect(parsed.theme.style.iconShape == .circle)
        #expect(parsed.theme.style.iconTintMode == .themeAccent)
        #expect(parsed.theme.style.cardBorderWidth == 1.5)
        #expect(parsed.theme.style.cardOpacity == 0.85)
        #expect(parsed.theme.style.cardBlur == 12)
        #expect(parsed.theme.style.cardTopAccentHex == "#E63946")
        #expect(parsed.theme.style.cardCornerBadge == "🔔")
        #expect(parsed.theme.background.kind == .gradient)
        #expect(parsed.theme.background.gradientAngle == 90)
    }

    @Test("CSS 别名兼容与行级语法诊断")
    func aliasesAndDiagnostics() {
        let css = """
        /* 自定义测试样式 */
        :root {
          --accent: #10A37F;
          --canvas: #INVALID;
        }
        sidebar {
          position: top;
          icon-shape: plain;
          icon-tint: mono;
        }
        content {
          layout: two-column;
        }
        unknownSelector {
          foo: bar;
        }
        """
        let result = OneBoardCSSCompiler.parse(css, onto: OneBoardThemePresets.defaultNeutral)
        #expect(result.theme.light.accent == "#10A37F")
        #expect(result.theme.layout.sidebarPosition == .top)
        #expect(result.theme.layout.contentLayout == .twoColumn)
        #expect(result.theme.style.iconShape == .plainGlyph)
        #expect(result.theme.style.iconTintMode == .monochrome)
        #expect(result.diagnostics.count == 2)
    }

    @Test("深度自定义令牌、深色覆写、单元素 [data-id] 与自由贴纸往返编译")
    func deepTokensOverridesAndStickersRoundTrip() {
        var theme = OneBoardThemePresets.defaultNeutral
        theme.light.success = "#16A34A"
        theme.dark.warning = "#F59E0B"
        theme.dark.textPrimary = "#F8FAFC"
        theme.background.kind = .gradient
        theme.background.gradientMode = .radial
        theme.background.lightGradientMidHex = "#DCEBFF"
        theme.background.lightGradientExtraHex = "#F0E2FB"
        theme.background.patternKind = .dots
        theme.background.patternOpacity = 0.12
        theme.background.patternSpacing = 18
        theme.sidebar.useIndependentStyle = true
        theme.sidebar.cornerRadius = 18
        theme.sidebar.outerMargin = 12
        theme.sidebar.itemCornerRadius = 10
        theme.sidebar.itemIconSize = 20
        theme.sidebar.itemFontSize = 12.5
        theme.sidebar.brandTitle = "Studio"
        theme.sidebar.showBrandHeader = false
        theme.sidebar.darkBackgroundHex = "#0F172A"
        theme.sidebar.darkBorderHex = "#334155"
        theme.style.customFontFamily = "Menlo"
        theme.style.bodyFontWeight = .medium
        theme.style.letterSpacing = 0.4
        theme.style.lineSpacing = 4.0
        theme.style.cardBorderColorHex = "#3B82F6"
        theme.style.cardGradientEndHex = "#EEF2FF"
        theme.style.cardTopAccentHeight = 4.0
        theme.style.cardInnerHighlightOpacity = 0.16
        theme.style.cardRowHorizontalPadding = 24
        theme.style.cardRowVerticalPaddingScale = 1.2
        theme.style.buttonCornerRadius = 10
        theme.style.buttonBorderWidth = 1.5
        theme.style.buttonShadowOpacity = 0.14
        theme.style.buttonFontWeightBold = true
        theme.style.buttonFontSizeOffset = 1.0
        theme.style.dropdownBgHex = "#F1F5F9"
        theme.style.dropdownCornerRadius = 9
        theme.style.segmentedTrackBgHex = "#E2E8F0"
        theme.style.segmentedSelectedTextHex = "#0F172A"
        theme.style.inputCornerRadius = 10
        theme.style.inputHeight = 34
        theme.style.toggleScale = 1.1
        theme.style.iconCornerRatio = 0.35
        theme.style.iconShadowOpacity = 0.18
        theme.elementOverrides["card:appearance:0"] = OneBoardElementStyleOverride(
            backgroundHex: "#1E293B",
            cornerRadius: 20,
            textColorHex: "#FFFFFF",
            topAccentHex: "#38BDF8",
            cornerBadge: "HOT",
            isHidden: false
        )
        theme.stickers.append(
            OneBoardCanvasSticker(
                id: "stk-1",
                name: "Corner Tag",
                kind: .text,
                value: "ONEBOARD",
                xRatio: 0.72,
                yRatio: 0.85,
                width: 140,
                rotation: -12.5,
                opacity: 0.9,
                flipHorizontal: true,
                colorHex: "#FFFFFF",
                backgroundHex: "#009FE8",
                cornerRadius: 8,
                shadowRadius: 6,
                layer: .aboveContent,
                isVisible: true,
                isLocked: true
            )
        )

        let css = OneBoardCSSCompiler.serialize(theme)
        let parsed = OneBoardCSSCompiler.parse(css, onto: OneBoardThemePresets.defaultNeutral)
        #expect(parsed.diagnostics.isEmpty)
        #expect(parsed.theme.light.success == "#16A34A")
        #expect(parsed.theme.dark.warning == "#F59E0B")
        #expect(parsed.theme.dark.textPrimary == "#F8FAFC")
        #expect(parsed.theme.background.gradientMode == .radial)
        #expect(parsed.theme.background.lightGradientMidHex == "#DCEBFF")
        #expect(parsed.theme.background.patternKind == .dots)
        #expect(parsed.theme.sidebar.brandTitle == "Studio")
        #expect(parsed.theme.sidebar.showBrandHeader == false)
        #expect(parsed.theme.sidebar.darkBackgroundHex == "#0F172A")
        #expect(parsed.theme.style.customFontFamily == "Menlo")
        #expect(parsed.theme.style.bodyFontWeight == .medium)
        #expect(parsed.theme.style.buttonCornerRadius == 10)
        #expect(parsed.theme.style.dropdownCornerRadius == 9)
        #expect(parsed.theme.style.inputHeight == 34)
        #expect(parsed.theme.elementOverrides["card:appearance:0"]?.backgroundHex == "#1E293B")
        #expect(parsed.theme.elementOverrides["card:appearance:0"]?.cornerBadge == "HOT")
        #expect(parsed.theme.stickers.count == 1)
        #expect(parsed.theme.stickers[0].id == "stk-1")
        #expect(parsed.theme.stickers[0].rotation == -12.5)
        #expect(parsed.theme.stickers[0].flipHorizontal == true)
        #expect(parsed.theme.stickers[0].isLocked == true)
    }

    @Test("4 级作用域与命名样式类 CSS 双向编译往返一致")
    func cascadeAndStyleClassCSSRoundTrip() {
        var theme = OneBoardThemePresets.defaultNeutral
        theme.roleOverrides["settingsCard"] = OneBoardElementStyleOverride(cornerRadius: 16, borderWidth: 1.5)
        theme.pageOverrides["appearance"] = [
            "themeSwatchCard": OneBoardElementStyleOverride(backgroundHex: "#1E293B", cornerRadius: 12)
        ]
        theme.styleClasses["featured"] = OneBoardThemeStyleClass(
            id: "featured",
            name: "Featured Card",
            override: OneBoardElementStyleOverride(topAccentHex: "#38BDF8", cornerBadge: "PRO")
        )
        theme.elementClassBindings["card:appearance:0"] = "featured"

        let css = OneBoardCSSCompiler.serialize(theme)
        #expect(css.contains("[data-role=\"settingsCard\"]"))
        #expect(css.contains("[data-page=\"appearance\"][data-role=\"themeSwatchCard\"]"))
        #expect(css.contains(".ob-class-featured"))
        #expect(css.contains("class: featured;"))

        let parsed = OneBoardCSSCompiler.parse(css, onto: OneBoardThemePresets.defaultNeutral)
        #expect(parsed.diagnostics.isEmpty)
        #expect(parsed.theme.roleOverrides["settingsCard"]?.cornerRadius == 16)
        #expect(parsed.theme.pageOverrides["appearance"]?["themeSwatchCard"]?.backgroundHex == "#1E293B")
        #expect(parsed.theme.styleClasses["featured"]?.name == "Featured Card")
        #expect(parsed.theme.styleClasses["featured"]?.override.cornerBadge == "PRO")
        #expect(parsed.theme.elementClassBindings["card:appearance:0"] == "featured")
    }

    @Test("暗色覆写 [data-appearance=\"dark\"] 与贴纸 anchor/safe-inset 双向往返")
    func darkOverridesAndStickerAnchorCSSRoundTrip() {
        var theme = OneBoardThemePresets.defaultNeutral
        theme.pageOverrides["menuPopover"] = [
            "subCard": OneBoardElementStyleOverride(
                backgroundHex: "#FFFFFFD8",
                borderColorHex: "#009FE828",
                darkBackgroundHex: "#132538D8",
                darkBorderColorHex: "#38BDF82E"
            )
        ]
        theme.stickers.append(
            OneBoardCanvasSticker(
                id: "stk-corner",
                name: "角标贴纸",
                kind: .emoji,
                value: "🔔",
                layer: .behindContent,
                anchor: .topRight,
                safeInset: 64
            )
        )

        let css = OneBoardCSSCompiler.serialize(theme)
        #expect(css.contains("[data-page=\"menuPopover\"][data-role=\"subCard\"][data-appearance=\"dark\"]"))
        #expect(css.contains("anchor: topRight;"))
        #expect(css.contains("safe-inset: 64px;"))

        let parsed = OneBoardCSSCompiler.parse(css, onto: OneBoardThemePresets.defaultNeutral)
        #expect(parsed.diagnostics.isEmpty)
        let ov = parsed.theme.pageOverrides["menuPopover"]?["subCard"]
        #expect(ov?.backgroundHex == "#FFFFFFD8")
        #expect(ov?.darkBackgroundHex == "#132538D8")
        #expect(ov?.darkBorderColorHex == "#38BDF82E")
        let stk = parsed.theme.stickers.first(where: { $0.id == "stk-corner" })
        #expect(stk?.anchor == .topRight)
        #expect(stk?.safeInset == 64)
    }
}

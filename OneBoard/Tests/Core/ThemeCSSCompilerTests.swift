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
}

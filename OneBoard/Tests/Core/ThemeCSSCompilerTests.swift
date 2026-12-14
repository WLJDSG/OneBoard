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
        base.background.kind = .gradient
        base.background.gradientAngle = 90
        base.background.wallpaperBlur = 22
        base.background.wallpaperDimOpacity = 0.35

        let css = OneBoardCSSCompiler.serialize(base)
        #expect(css.contains("position: right;"))
        #expect(css.contains("layout: twoColumn;"))
        #expect(css.contains("style: glass;"))
        #expect(css.contains("style: pill;"))

        let parsed = OneBoardCSSCompiler.parse(css, onto: OneBoardThemePresets.defaultNeutral)
        #expect(parsed.diagnostics.isEmpty)
        #expect(parsed.theme.layout.sidebarPosition == .right)
        #expect(parsed.theme.layout.sidebarWidth == 240)
        #expect(parsed.theme.layout.contentLayout == .twoColumn)
        #expect(parsed.theme.style.cardStyle == .glass)
        #expect(parsed.theme.style.buttonStyle == .pill)
        #expect(parsed.theme.style.iconShape == .circle)
        #expect(parsed.theme.style.iconTintMode == .themeAccent)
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

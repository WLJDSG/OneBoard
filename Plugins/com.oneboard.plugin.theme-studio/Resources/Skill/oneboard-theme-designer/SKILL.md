---
name: oneboard-theme-designer
description: >-
  Design, refine, validate, and install OneBoard custom themes (theme.json v2,
  style.css, wallpapers, stickers, and 44 sidebar/menubar/popover icons) via
  OneBoard MCP or local theme directory. Use when the user asks to create,
  restyle, or polish a OneBoard skin/theme.
---

# OneBoard Theme Designer

Use this skill whenever the user asks to create, restyle, refine, or troubleshoot a custom OneBoard theme (`theme.json` v2 + `style.css` + `assets/` + `icons/`).

## Workflow

1. **Inspect current state first**
   - Prefer OneBoard MCP tools when available: call `oneboard_theme_schema` (to get exact `iconTargets`, `roles`, `pages`, font list, and guardrails) and `oneboard_theme_get` (to read the active or target theme's `theme.json`, `style.css`, `revision`, and existing assets).
   - If MCP is unavailable, inspect `~/Library/Application Support/OneBoard/Themes/` directly.
   - See [references/mcp-workflow.md](./references/mcp-workflow.md) for the exact call loop.

2. **Design a coherent light + dark visual direction**
   - Define both `light` and `dark` palette tokens (`accent`, `onAccent`, `canvas`, `surface`, `border`, `hover`, `textPrimary`, `textSecondary`, `success`, `warning`, `destructive`).
   - Pick font strategy (`fontDesign`, `customFontFamily`, `bodyFontWeight`, `letterSpacing`, `lineSpacing`, and title/section/caption scales).
   - Choose card border refinement (Apple-style `0.8px` tinted hairline, `cardInnerHighlightOpacity` around `0.28–0.32`, soft colored shadow).

3. **Follow visual & safety guardrails**
   - Read [references/css-syntax-and-pitfalls.md](./references/css-syntax-and-pitfalls.md) before editing overrides or stickers.
   - Never put opaque light/dark hex colors in shared `roleOverrides`/`pageOverrides`/`styleClasses` unless you also provide `darkBackgroundHex` / `darkBorderColorHex` / `darkTextColorHex` / `darkAccentHex` (or use translucent 8-digit RGBA).
   - Place decorative stickers on `layer: "behindContent"` by default and use corner `anchor` + `safeInset` to prevent overlapping top toolbars or bottom controls.
   - Keep `pageHeaderBar` transparent over wallpaper backgrounds instead of drawing an awkward rectangular header bar.
   - Keep all asset/icon paths strictly relative (`assets/...`, `icons/...`) inside the theme folder—no symlinks, leading `/`, `..`, or `\`.

4. **Generate & bind assets**
   - Wallpapers: `1920×1200` light & dark variants (`assets/wallpaper-light.png`, `assets/wallpaper-dark.png`).
   - Icons: `128×128` RGBA PNGs covering sidebar pages, `app.brand`, `app.menubar`, `app.menubar.calendar`, `app.menubar.macStatus`, `app.menubar.network`, and `menuTool.*` (see [references/theme-schema-v2.md](./references/theme-schema-v2.md)).
   - Stickers: `512×512` transparent RGBA PNGs.
   - When drawing with CoreGraphics, wrap overlapping translucent shapes in `beginTransparencyLayer` / `endTransparencyLayer`, and visually inspect generated PNGs before binding.
   - With MCP, import assets via `oneboard_theme_import_asset`.

5. **Preview & validate**
   - With MCP, apply edits to the non-persistent draft via `oneboard_theme_draft_patch` so the user can see live results in both light and dark modes.
   - Always run [scripts/validate_theme.py](./scripts/validate_theme.py) (and `oneboard_theme_validate` when MCP is available) and resolve all errors and warnings about missing assets, invalid hexes, opaque shared overrides, or `aboveContent` stickers.

6. **Save & apply**
   - Keep `theme.json` and `style.css` synchronized.
   - Persist via `oneboard_theme_save` (with `expectedRevision`) or write safely to a custom theme folder (never overwrite built-in themes).

## References
- Schema v2, 4-level cascade, dual-mode overrides, anchors, and 44 `iconTargets`: [references/theme-schema-v2.md](./references/theme-schema-v2.md)
- CSS syntax, dual-mode colors, anti-overlap rules, and CoreGraphics tips: [references/css-syntax-and-pitfalls.md](./references/css-syntax-and-pitfalls.md)
- End-to-end OneBoard MCP workflow: [references/mcp-workflow.md](./references/mcp-workflow.md)

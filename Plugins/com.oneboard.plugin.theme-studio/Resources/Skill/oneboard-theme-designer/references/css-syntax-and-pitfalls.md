# CSS Syntax & Theme Pitfalls

## Dual-Mode Color Safety

- Always use 8-digit RGBA hex (`#RRGGBBAA`) for translucent tints in shared overrides, **or** pair solid/high-alpha light overrides with `[data-appearance="dark"]` companion rules.
- Example:
```css
[data-page="menuPopover"][data-role="subCard"] {
  bg: #FFFFFFD8;
  radius-px: 14px;
  border-color: #009FE828;
  border-width: 0.8px;
}

[data-page="menuPopover"][data-role="subCard"][data-appearance="dark"] {
  bg: #132538D8;
  border-color: #38BDF82E;
}
```
- Never write an opaque `#FFFFFF` or `#000000` into a shared `roleOverrides` / `pageOverrides` / `styleClasses` block without a dark counterpart.

## Sticker & Mascot Anti-Overlap

- Default decorative stickers to `layer: "behindContent"`.
- Avoid putting `aboveContent` stickers near interactive controls (top-right segmented pickers, bottom-right toggles).
- For corner stickers, set `anchor: topRight` (or `bottomRight` / `topLeft` / `bottomLeft`) and `safe-inset: 64px` so they stay clear when the window resizes.
- Keep bottom-right mascots around `140–160px` with `mascot-opacity: 0.90–0.96`; OneBoard automatically adds bottom scroll padding for `bottomLeft` / `bottomRight` mascots.

## Page Header Bar Over Wallpapers

- Avoid giving `[data-role="pageHeaderBar"]` a solid or tinted rectangular background on top of wallpapers—it creates a visible gray/blue bar seam. Keep it transparent so content flows cleanly onto the wallpaper.

## Apple-Style Delicate Borders

- Preferred recipe for soft, non-muddy cards:
  - `border-width: 0.8px`
  - `border-color`: low-alpha theme hue (e.g. `#009FE822` or `#38BDF828`)
  - `inner-highlight: 0.28–0.32`
  - `shadow-opacity: 0.08–0.12`, `shadow-radius: 16–20px`, `shadow-color`: deep theme hue (avoid harsh pure black shadows)

## Path Security (`containedFile`)

- Every image path (`customIcons.*.value`, `stickers[].value`, `background.*RelativePath`) must be a clean relative path (`icons/foo.png`, `assets/bar.png`) pointing to a regular non-symlink file inside the theme directory.
- Reject leading `/`, `..`, `\`, and symlinks.

## CoreGraphics Asset Tips

- When drawing multi-puff clouds or overlapping translucent shapes, wrap them in `ctx.beginTransparencyLayer(auxiliaryInfo: nil)` / `ctx.endTransparencyLayer()` so alpha doesn't double-darken at overlaps.
- For crescent moons, draw the full disk and cut out using `.clear` blend mode inside a transparency layer.
- Always visually inspect generated PNGs before wiring them into `theme.json`.

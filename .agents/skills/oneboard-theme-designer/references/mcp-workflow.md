# OneBoard Theme MCP Workflow

Use this closed-loop workflow when modifying OneBoard themes via MCP:

1. **Discover schema & targets**
   - Call `oneboard_theme_schema` → retrieve `schemaVersion`, all 44 `iconTargets`, `roles`, `pages`, installed `sampleFonts`, and guardrails.
2. **Read existing theme**
   - Call `oneboard_theme_catalog` → list installed themes and active `revision`.
   - Call `oneboard_theme_get` (optional `themeID`) → fetch `themeJSON`, `styleCSS`, `assets[]`, `icons[]`, and `isDraft`.
3. **Import generated images (if any)**
   - Call `oneboard_theme_import_asset` with:
     - `sourcePath`: absolute path to local `.png`/`.jpg`/`.jpeg`/`.webp`/`.tiff` (≤ 8MB, regular non-symlink file)
     - `kind`: `"wallpaper"` | `"darkWallpaper"` | `"mascot"` | `"sticker"` | `"icon"`
     - `targetID`: required when `kind == "icon"` (e.g. `"app.menubar.calendar"`)
4. **Live preview draft**
   - Call `oneboard_theme_draft_patch` with `css` and/or `themeJSON` (optional `baseThemeID`).
   - Returns `{ previewing, themeID, revision, diagnostics }`.
   - Pass `{ cancel: true }` to revert the preview cleanly.
5. **Validate before saving**
   - Call `oneboard_theme_validate` on the `.json` or `.css` file, and run `scripts/validate_theme.py <theme-dir>`.
6. **Persist & apply**
   - Call `oneboard_theme_save` with `expectedRevision`, optional `name`, `createCopy`, and `apply: true`.
   - Built-in themes are never overwritten; saving a draft based on a built-in creates a new `custom.*` copy.
   - To switch to another already-installed theme, call `oneboard_theme_apply` with `themeID` and `expectedRevision`.

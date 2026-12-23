# OneBoard Theme Schema v2 & Icon Targets

## Top-Level Structure (`theme.json`)

```json
{
  "schemaVersion": 2,
  "id": "custom.my-theme",
  "name": "我的主题",
  "author": "Author",
  "summary": "简短介绍",
  "isBuiltin": false,
  "light": { "accent": "#009FE8", "onAccent": "#FFFFFF", "canvas": "#EDF7FE", "surface": "#FFFFFF", "border": "#009FE81C", "hover": "#009FE814", "textPrimary": "#0F2438", "textSecondary": "#4D6B85", "success": "#10B981", "warning": "#F59E0B", "destructive": "#E5484D" },
  "dark": { "accent": "#38BDF8", "onAccent": "#051A2B", "canvas": "#0B1826", "surface": "#132538", "border": "#38BDF822", "hover": "#38BDF81C", "textPrimary": "#F0F8FF", "textSecondary": "#94B8D4", "success": "#34D399", "warning": "#FFD23F", "destructive": "#FB7185" },
  "style": { },
  "background": { },
  "layout": { "contentLayout": "singleColumn", "sidebarPosition": "left", "sidebarWidth": 228 },
  "sidebar": { },
  "customIcons": { },
  "stickers": [ ],
  "roleOverrides": { },
  "pageOverrides": { },
  "styleClasses": { },
  "elementClassBindings": { },
  "elementOverrides": { }
}
```

## 4-Level Cascade Priority

Lowest to highest:
1. `roleOverrides[role]` (`L2`)
2. `pageOverrides[pageID][role]` (`L3`) — supports `"*"` wildcard role inside a page
3. `styleClasses[elementClassBindings[elementID]].override` (reusable class)
4. `elementOverrides[elementID]` (`L4`)

### Dual Light/Dark Override Fields

`OneBoardElementStyleOverride` supports light/shared fields plus optional dark counterparts:
- `backgroundHex` / `darkBackgroundHex`
- `backgroundEndHex` / `darkBackgroundEndHex`
- `borderColorHex` / `darkBorderColorHex`
- `textColorHex` / `darkTextColorHex`
- `accentHex` / `darkAccentHex`

Other fields: `opacity`, `blur`, `cornerRadius`, `borderWidth`, `fontScale`, `shadowOpacity`, `shadowRadius`, `shadowColorHex`, `paddingScale`, `topAccentHex`, `cornerBadge`, `isHidden`.

## Stickers (`stickers[]`)

Fields: `id`, `name`, `kind` (`image` | `emoji` | `sfSymbol` | `text`), `value`, `xRatio`, `yRatio`, `width`, `rotation`, `opacity`, `flipHorizontal`, `flipVertical`, `cornerRadius`, `shadowRadius`, `layer` (`behindContent` | `aboveContent`), `isLocked`, `isVisible`, and optional:
- `anchor`: `"ratio"` (default) | `"topLeft"` | `"topRight"` | `"bottomLeft"` | `"bottomRight"`
- `safeInset`: `Double` (e.g. `64` keeps top-right stickers clear of segmented toolbars during window resize)

## Complete 44 `customIcons` Target IDs

Each entry is `{ "kind": "image" | "sfSymbol" | "emoji", "value": "...", "colorHex"?: "#..." }`.

### Brand & Menu Bar (5)
- `app.brand`
- `app.menubar`
- `app.menubar.calendar`
- `app.menubar.macStatus`
- `app.menubar.network`

### Menu Bar Popover & Tool Windows (13)
- `menuTool.capture`
- `menuTool.tools`
- `menuTool.clipboard`
- `menuTool.todo`
- `menuTool.files`
- `menuTool.apps`
- `menuTool.newFile`
- `menuTool.history`
- `menuTool.search`
- `menuTool.launchpad`
- `menuTool.gateway`
- `menuTool.more`
- `menuTool.settings`

### Settings Sidebar Pages (26)
- `about`, `aiAccounts`, `aiModels`, `appManager`, `appSettings`, `appearance`, `authorization`, `files`, `gateway`, `general`, `history`, `hotkeys`, `iCloud`, `intelligence`, `launcher`, `macStatus`, `menuLayout`, `mouseScrolling`, `plugins`, `schedule`, `screenshotHistory`, `storage`, `translation`
- Plugin-scoped IDs:
  - `plugin:com.oneboard.plugin.remote-desktop:remoteDesktop`
  - `plugin:com.oneboard.plugin.screen-memory:screenMemory`
  - `plugin:com.oneboard.plugin.theme-studio:appearance`

# 下一代智能演进页面设计 · SwiftUI 可运行原型

对应 [下一代智能与效率能力演进方案](../下一代智能与效率能力演进方案.md)。直接编译仓库真实主题组件（`SettingsDesign.swift` / `FeaturePanelDesign.swift`）的原生 macOS 交互原型，用于确认 4 大核心模块的界面布局与交互细节。

## 运行交互式原生窗口

在仓库根目录执行：

```bash
bash docs/方案设计/下一代智能演进页面/run-preview.sh
```

需要 macOS 15+ 与 Swift 工具链。编译产物与缓存位于 `.build-work/nextgen-design/`，不替换已安装 OneBoard 或改动 `build/OneBoard.dmg`。

## 源码与子目录

| 路径 | 用途 |
| --- | --- |
| [Sources/](Sources/README.md) | 复用仓库真实主题组件的 SwiftUI 原型源码与独立渲染宿主 |
| [预览/](预览/README.md) | 由同一份 SwiftUI 源码原生渲染的高清 PNG 效果图 |
| [run-preview.sh](run-preview.sh) | 编译并运行交互原型或离屏渲染 PNG 的脚本 |

## 原生渲染预览

### 1. 端口急救箱与 L1 离线隐私脱敏

![端口急救箱与离线脱敏](预览/01-端口急救箱与离线脱敏.png)

### 2. 带标注的操作步骤自动生成

![操作步骤自动生成](预览/02-操作步骤自动生成.png)

### 3. 屏幕时光机与混合语义检索

![屏幕时光机与语义搜索](预览/03-屏幕时光机与语义搜索.png)

### 4. 本地 / 云端智能切换与电脑空闲自动分析

![智能分析与空闲调度](预览/04-智能分析与空闲调度.png)

[返回方案设计](../README.md)

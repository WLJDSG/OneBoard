# UI 组件库与图标库参考

本页列出可参考的外部资源，项目实际可用的组件见[组件选择](../../.agents/skills/oneboard-ui-style/SKILL.md#组件选择)。引入依赖遵循[项目约定](../../AGENTS.md#默认规则)。

来源：`https://apdvuwu7s1.feishu.cn/wiki/KRV3wfgMIiZawCkdD2pcxlmZnCy`（及其同级图标库/前端组件页面）

> 注意：OneBoard 为原生 macOS SwiftUI / AppKit 应用，React/Tailwind 组件库无法直接 `npm install` 引入，但可复用其**设计语言、交互动效规范**与**矢量 SVG 图标资源**（导出为 Asset Catalog / SwiftUI `Path`）。

## 一、UI 组件库（`Vibe coding组件库分享`）

1. **BoardUI**（`https://www.boardui.com/`）
   - 定位：面向 Agent 产品与数据密集型仪表盘的 React 设计系统（72 个组件与区块、17 种图表卡片、8 套模板）。
   - 亮点组件：Agent 额度限额卡（Agent limits）、Agent 进度指示（Agent progress）、数据表格、侧边栏、输入附件栏。
   - 对 OneBoard 的启发：供应商总览卡片与多账号额度视图可借鉴其紧凑型数据密度与状态徽章排版。

2. **Libraries.dev**（`https://libraries.dev/image`）
   - 定位：动效与交互实验库（含 `img-fx` WebGL 像素溶解加载器）。
   - 亮点方向：输入框动效、图片加载动效、语音输入动效、Agent Loading 动效。
   - 对 OneBoard 的启发：AI 工具箱 / 翻译 / 解释报错等异步请求等待态，可借鉴更具层次感的加载动效。

3. **HeroUI（原 NextUI）**（`https://heroui.com/`）
   - 定位：基于 React Aria + Tailwind CSS v4 的组件库，苹果味十足（果味交互与毛玻璃圆角）。
   - 对 OneBoard 的启发：与 macOS 原生 SwiftUI `.ultraThickMaterial`、胶囊标签、柔和描边风格高度契合。

4. **Watermelon UI**（`https://ui.watermelon.sh/animated-components/category/dialog`）
   - 定位：风格鲜明（接近多邻国）、带微交互动效的免费组件与弹窗集合。
   - 对 OneBoard 的启发：轻提示 Toast、弹窗确认与状态切换徽章可参考其微动效节奏。

5. **beUI**（`https://beui.dev/components/agents/message-bubble`）
   - 定位：专为 AI Agent 全流程打造的组件库。
   - 亮点组件：Message Bubble、Prompt Input、Approval Card、File Diff、Tool Result、Agent Activity、Agent Loading States。
   - 对 OneBoard 的启发：若后续扩展内置 AI 对话/Agent 面板，可直接参考其工具调用与活动状态卡片结构。

6. **shadcn/ui**（同级页面 `https://ui.shadcn.com/`）
   - 定位：开放源码的 Tailwind/React 基础组件规范，适合快速原型与 Web 预览（如生成交互式 HTML 效果图）。

## 二、图标库（含飞书整理与开源精选）

1. **Lobe Icons**（`https://github.com/lobehub/lobe-icons` / `https://lobehub.com/icons`，MIT）— AI 厂商与模型专用图标库，覆盖 OpenAI、Anthropic/Claude、Google/Gemini、DeepSeek 等单色/彩色/头像版本，适合直接替换或补全 OneBoard 的 AI 厂商矢量图标。
2. **Phosphor Icons**（`https://phosphoricons.com/`，MIT）— 含 Thin/Light/Regular/Bold/Fill/Duotone 六种字重，双色（Duotone）风格非常适合 macOS 设置侧边栏与功能卡片。
3. **Lucide**（`https://lucide.dev/`，ISC）— 2,000+ 极简统一 24×24 线条图标，适合通用工具栏与操作按钮。
4. **Tabler Icons**（`https://tabler.io/icons`，MIT）— 6,500+ 2px 统一描边 SVG 图标，覆盖面极广。
5. **Hugeicons**（`https://hugeicons.com/icons`）— 风格现代圆润，适合替换侧边栏与供应商卡片中的部分通用 SF Symbols。
6. **Remix Icon**（`https://remixicon.com/`）— 开源中性矢量图标库，线条/填充双风格齐全。
7. **Koboyo Icons**（`https://koboyo.com/icons`）— 现代感较强的线性/双色图标，适合 AI 与效率工具模块。
8. **OreoUI Doodle Icons**（`https://oreoui.com/doodle-icons`）— 手绘涂鸦风，适合空状态插画或趣味引导。
9. **Pixelarticons**（`https://pixelarticons.com/`）— 24×24 像素风（5,570 个，1,036 免费），适合特定复古/极客主题。

## 三、SwiftUI / macOS 原生组件与动效参考

1. **Pow**（`https://github.com/EmergeTools/Pow`，MIT）— 专为 SwiftUI 打造的微交互、粒子、弹出与状态切换动效库，支持 macOS。
2. **SwiftUIX**（`https://github.com/SwiftUIX/SwiftUIX`，MIT）— 补齐 SwiftUI 在 macOS/AppKit 下的缺失组件与布局工具。

[返回技术规范](README.md) · [文档导航](../README.md)

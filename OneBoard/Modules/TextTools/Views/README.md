# TextTools · Views

工具箱主窗口、输入编辑器、参数分组与结果阅读器，以及密码和 JWT 专用控件。

- [TextToolsView.swift](TextToolsView.swift) — 主界面布局：工具切换、带图片附件的输入区、参数栏、结果区、AI 供应商选择和来源/放大操作。
- [ToolTextEditor.swift](ToolTextEditor.swift) — 原生 NSTextView 封装，保留光标、撤销、应用内粘贴与图片拖放。
- [ToolResultView.swift](ToolResultView.swift) — 可折叠 JSON 文档与阅读视图、纯文本结果容器和独立结果窗口控制器。
- [ToolMarkdownView.swift](ToolMarkdownView.swift) — 按块解析标题、代码、引用、分隔线和表格；不加载远程图片或执行 HTML。
- [ToolParameterSection.swift](ToolParameterSection.swift) — 统一标题、说明与间距的参数分组容器。
- [CryptoOptionsView.swift](CryptoOptionsView.swift) — 编码/加密/哈希/签名分类与算法方向切换，密钥、IV、输出格式和密钥记录入口。
- [CryptoKeyRecordsView.swift](CryptoKeyRecordsView.swift) — 已保存密钥记录列表，可选用或删除。
- [JWTOptionsView.swift](JWTOptionsView.swift) — JWT 模式切换、签名/验签算法选择，以及密钥格式和密钥输入。
- [SecretKeyField.swift](SecretKeyField.swift) — 固定边界的原生密钥输入框，处理显隐切换与编辑结束，避免共享 field editor 残留。
- [DeveloperToolsWorkbenchView.swift](DeveloperToolsWorkbenchView.swift) — 模块六新增 6 项本地开发工具（Diff、正则、Cron、UUID/ULID、二维码生成与扫码）的专属 SwiftUI 工作区。

[返回 TextTools](../README.md) · [工程结构](../../README.md)

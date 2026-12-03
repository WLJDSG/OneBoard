# Tests · TextTools
文本与密码工具箱回归：编码/哈希/对称与公钥运算、JWT、密钥库、JSON/时间戳/模板、结果视图与工具箱交互。
## 文件
- [CryptoEditorLifecycleTests.swift](CryptoEditorLifecycleTests.swift) — 长密钥编辑器跨分类切换不越界，显示/移除密钥时分离活动编辑器。
- [CryptoInteractionTests.swift](CryptoInteractionTests.swift) — MD5 变体与解码输入、Hex 大小写、算法归属唯一、加解密保留格式、工具栏高度稳定、不发布中间空结果。
- [CryptoKeyFormatTests.swift](CryptoKeyFormatTests.swift) — 包裹 DER 密钥加解密/RSA/SM2 签名，PEM 内部保留、畸形 DER 失败。
- [CryptoKeyLayoutTests.swift](CryptoKeyLayoutTests.swift) — 切换算法不改变工具窗口尺寸，长 HMAC 密钥不撑大参数区。
- [CryptoKeyStoreTests.swift](CryptoKeyStoreTests.swift) — 保留/重命名/删除隔离、关闭记录保留旧记录、对称/RSA/SM2 密钥重载往返、保存失败保留密钥、公钥不可解密。
- [JWTServiceTests.swift](JWTServiceTests.swift) — HS256 验证/未验证/过期/算法不匹配、RSA/ES256 与 CryptoKit 互通、none/畸形拒绝、密钥格式与生成校验。
- [TextToolImageTests.swift](TextToolImageTests.swift) — 四种协议含真实图片负载、拒绝非法/超大图、仅图片请求与切换失效、原生拖放归一化。
- [TextToolServiceTests.swift](TextToolServiceTests.swift) — JSON 大数/转义/键序、时间戳/时区、编码、AES/SM4/AEAD/RSA/SM2/HMAC 向量、IP 枚举与模板收藏（含 ClipboardTemplateTests）。
- [TextToolsFollowupTests.swift](TextToolsFollowupTests.swift) — 重新绑定含旧别名、浏览器选区优先、空选区回退、截图快捷键绕过复制与权限、导入先预览后请求、同键唯一。
- [TextToolsInteractionTests.swift](TextToolsInteractionTests.swift) — 切换工具保留草稿/结果、关闭重开记住栏目、挂起保留、快捷键读取与自动运行、空选区/缺权限、本机粘贴恢复选区。
- [TextToolsPresentationTests.swift](TextToolsPresentationTests.swift) — 每个工具有直接快捷键、Markdown 标题/代码/列表与表格、未闭合代码围栏、公网 IP 解码失败。
- [TextToolsRenderTests.swift](TextToolsRenderTests.swift) — 设置 ONEBOARD_TOOLS_RENDER 时按需渲染工具箱页面。
- [TextToolsViewModelTests.swift](TextToolsViewModelTests.swift) — AI 命令复用四种协议体、生成密钥保留至显式应用、编辑输入/切走回来拒绝旧响应、提示词与供应商不翻译。
- [ToolResultViewTests.swift](ToolResultViewTests.swift) — JSON 嵌套折叠不影响大数/引号花括号、全部折叠与空容器、大结果窗口保留快照并支持全屏。
- [DeveloperToolboxServicesTests.swift](DeveloperToolboxServicesTests.swift) — 文本 Diff、正则捕获与替换、Cron 5/6 段解析、UUID v7/ULID 时间戳反解及二维码生成扫码闭环单元测试。
[返回 Tests](../../README.md)

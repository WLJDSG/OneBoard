# Codex 登录账号接入

## 使用

工具箱、翻译及 OCR 默认配置共用 AI 选择器，分为“API 配置”和“Codex 登录账号”。展开已登录账号加载官方模型列表，选择模型后，该次请求绑定账号 UUID、工作区和模型。账号行展示工作区及带时间的已有额度快照；额度详情和刷新沿用账号管理。没有配置时显示灰色提示，失效登录在该账号下提示刷新状态或重新授权。

这是实验接入，目前只开放通过本机协议与工具边界验证的 Codex CLI 0.153.4。其他版本明确提示不兼容，不自动安装、不切换用户正在使用的客户端、不回退私有 HTTP 接口。Codex 用量不写入 API Key 的本地 Token 统计，也不自动换号重试。

## 调用边界

使用 [Codex App Server 官方公开协议](https://learn.chatgpt.com/docs/app-server)中的 `chatgptAuthTokens` 模式，初始化声明实验能力。当前官网明确面向管理用户登录生命周期的宿主；本机生成的 schema 仍有内部专用注释。实现依据公开文档的字段，并经过实际账号请求验证，而非将 OAuth token 当 API Key 发往供应商端点。

- 每次模型查询/文本请求创建独立 App Server、随机私有目录和 `CODEX_HOME`。不连接桌面 socket，不改桌面 auth/config，不退出用户 Codex。
- 原件保留在 SQLite。传递前验证工作区、邮箱（有值时）和有效期；当前客户端缓存只在工作区匹配时读取最新副本，不写回。仅 access token 通过私有 stdin 管道交给 App Server；不传 refresh token，不写凭据日志。
- 过期或服务端请求续期时停止当前会话，提示在账号管理刷新状态/重新授权，不并发轮换活跃客户端凭据。
- 处理使用临时 thread、空环境/工作区、无动态工具，禁用执行、网页搜索、子代理、图像生成与本机技能载入。模型不自动回退。启动返回的隔离约束不符合预期即拒绝发送文本。
- 当前运行时仍注册 `request_user_input` 和 `skills` 名称，不能宣称工具列表为空。所有反向请求和非文本 item 都终止处理；仅接收当前 thread/turn 的最终助手文本，忽略过程说明和其他会话。
- 账号/输入切换、取消、窗口关闭和账号删除停止旧任务；超时、断连、异常退出均有错误状态。App 退出取消子进程；管道关闭后清理临时目录。不可恢复地强杀宿主时依赖管道 EOF 结束子进程，未宣称进程强杀场景已完全验收。

## 检查

无凭据协议与请求边界：

```bash
python3 script/probe_codex_app_server.py --codex /Applications/ChatGPT.app/Contents/Resources/codex
```

程序只向本地模拟 Responses 服务发送固定文本，输出检查布尔值、工具名称和协议说明。退出码 0 表示本地检查通过，2 表示未满足兼容条件，1 表示探测失败；不能代替真实账号验收。

显式真实账号验收（会访问官方服务并发送一条固定短翻译）：

```bash
ONEBOARD_CODEX_LIVE_TEST=1 swift test --package-path OneBoard --disable-sandbox --filter CodexTextBridgeTests.testLiveConfiguredAccountsWhenRequested
```

正常测试跳过这项，不读取真实账号。2026-09-08 本机 3 个账号的模型目录及其中 1 个账号的短翻译已通过；详细测试、安装包和桌面验收记录见当日开发日志。真实额度耗尽、令牌续期、断网、强杀和图片模型兼容性仍需要相应环境验收。

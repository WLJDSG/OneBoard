# Antigravity 修复、供应商总览补全与 WorkBuddy 接入

日期：2026-11-29。工作区为 OneBoard/main，开工时已有大量未提交工作，本轮为增量修改，未提交或推送。本条记录限定本轮改动，不表示整个应用已重新验收。

> 本轮由 Antigravity 会话（cascade `e0edad1b-…`）执行。执行轨迹显示 20:51:08 所有步骤已标记完成（含打包、覆盖安装与重启），随后在生成最终总结时触发 429 `QUOTA_EXHAUSTED`（额度耗尽），故最终总结当时未产出。本日志依据实施计划与执行轨迹补记。

## 正式应用改动

- **Antigravity 账号存储 / 刷新 / 切换**：`AntigravityCLIService` 不再在隔离 HOME 删除 `Library/Keychains` 软链，登录时临时链接系统钥匙串以消除弹窗；登录后读取 `antigravity-oauth-token` 存入 SQLite 凭据库并迁移旧 `antigravity-accounts/<UUID>` 凭据。`GeminiAccountService` 参考 Codex 重写切换流程（校验凭据 → 退出等待进程 → 原子写入目标凭据 → 清第三方模型 → 按需重启）；额度刷新改走 SQLite 凭据 + HTTP，不再后台拉起 `agy` CLI，杜绝启动时自动打开 Google 授权页。设置页移除「导入本机 Antigravity」与行内「切换」按钮。
- **Agent 客户端提示精简**：`AIModelSettingsView` 移除两条蓝色长驻 banner，新增切换成功自动消失 Toast（`showSwitchToast`，约 2 秒），失败仍保留错误提示。
- **供应商总览补全**：`AIAccountsHubView` 新增 `.workbuddy` 平台，计数纳入 WorkBuddy 与自定义 API；卡片改自适应高度，遍历展示各厂商全部已保存账号；新增自定义 API 卡片与 WorkBuddy 卡片。
- **WorkBuddy 供应商与 Agent 客户端**：新增 `OneBoard/Modules/WorkBuddyAccounts/`（模型 / SQLite 凭据库 / 应用生命周期 / 账号服务 / ViewModel / 设置页），以登录凭证（Token / 浏览器授权）添加账号；`WorkBuddyCheckinService` 对接 `/billing/meter/checkin-activity-status` 与 `/billing/meter/daily-checkin`，支持每日自动签到领取 100 积分、连续天数与今日已签状态。`AIClient` 新增 `.workbuddy`，`AIModelConfigurationWriter` 新增 `applyWorkBuddy` / `removeWorkBuddyModel` 原子维护 `~/.workbuddy/models.json`。
- **额度圆环化**：`AIQuotaUnifiedComponents` 新增 `AIUnifiedQuotaRingView`，Codex / Google / 总览 / Agent 客户端额度统一改圆环。按 AGENTS.md 先出交互式效果图（`ui_preview.html`、`icon_component_upgrade_preview.html`、`ui_preview_updated.html`）并经用户确认后改源码。
- **图标与组件升级**：`AIVendorBrandIcon` 新增 `OfficialAppIconCache`，用 `NSWorkspace.icon(forFile:)` 读取本机 Antigravity / WorkBuddy 官方原版图标并缓存，未安装回退矢量；按示例图优化卡片 padding / 间距与 email+badges 同行排版（AntigravityOfficialAccountCard、codexOfficialCard、AIProviderSettingsCard header、AIUnifiedQuotaBarRow / RingTile / MetricsStrip）。

## 验证与交付

- `swift build`（Release）通过，仅既有无关警告。`swift test --package-path OneBoard --filter "GeminiAccountTests|AIModelSwitcherViewModelTests|AIModelAntigravityWriterTests|WorkBuddyAccountTests"`：**34 项通过、0 失败**。
- 标准 Release 打包：`script/package_app.sh` 完成 App 构建、资源核对、签名、dmgbuild 生成与 Finder 布局 / 源码归档校验；`hdiutil verify build/OneBoard.dmg` checksum **VALID**。
- 安装包：`build/OneBoard.dmg`，SHA-256 `17d3c5816f1b2836ec7e67abf1f68a30df20306c7c8a200678a8be3c158b378a`（85,905,532 字节，20:50）。覆盖安装 `/Applications/OneBoard.app` 后 `codesign --verify --deep --strict` 为 `valid on disk` 且满足 Designated Requirement，Team ID `2P7R7KYFWG` 沿用原开发证书，已重新启动（版本 1.0.1）。
- 本日志在打包后补记，未混称已包含在该 DMG 的源码归档中。

## 未完成验收

- 计划中的 Manual Verification 未执行：真实 macOS 图形会话中的账号真实切换、无 Keychain 弹窗 / 无自动打开 Google 授权页、Toast 显示、总览多账号与自定义 API / WorkBuddy 卡片、WorkBuddy 登录凭证添加与 `models.json` 写入、每日自动签到领取 100 积分、官方图标与间距视觉确认，均需用户实机确认。构建、单测、签名与镜像校验不能替代真实鼠标、窗口与账号流程验收。

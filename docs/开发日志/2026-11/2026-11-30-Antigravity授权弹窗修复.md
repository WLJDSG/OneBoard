# Antigravity 自动刷新授权弹窗修复

## 背景

打开 OneBoard 设置页、尤其是 Google/Antigravity 账号页时，会偶发弹出 Google Antigravity 授权页。用户没有点击登录，弹窗属于自动额度刷新的副作用。

## 根因

- `GeminiAccountSettingsView.onAppear` 和 Gemini 的 15 分钟后台循环都会刷新账号额度。
- 对 `agyHomePath != nil` 的账号，`GeminiAccountViewModel.refreshAccountStatus` 调用 `AntigravityCLIService.fetchUsage`。
- 其中一个 Antigravity 账号有隔离目录，但没有 `keychain-token` / `antigravity-oauth-token`。`fetchUsage` 在无凭据时仍启动 `agy --print /usage`。
- `agy` 在无登录态时会先打开 Google 账号选择页，再输出 `Authentication required.`；应用随后终止进程，但浏览器已经打开。
- 因此不是用户点击登录，而是自动额度刷新在无凭据账号上触发了 CLI 登录流程。

## 修改

- `AntigravityCLIService.fetchUsage` 启动进程前预检账号独立 token、OAuth token 或共享当前凭据；缺失直接抛 `authenticationRequired`，不创建 `Process`。
- 额度查询子进程保留 `BROWSER=/usr/bin/true`，并创建仅对该子进程可见的 PATH shim 拦截 `open` / `xdg-open`；认证提示同时检查 stdout 与 stderr，出现即终止。
- 只有显式用户操作（`loginAntigravityCLI`、`reloginAccount`、`addAccountWithAntigravityCLI`）允许打开浏览器。
- 错误文案改为「请点击该账号的“重新登录”完成授权；自动刷新不会打开浏览器」。
- 文档补充边界：自动额度刷新只读已有登录态，禁止启动浏览器/OAuth。

## 验证

- `swift build --disable-sandbox` 通过。
- Gemini / Antigravity 定向测试 27 项通过：凭证预检、无凭据不启动进程、stdout/stderr 认证提示检测、既有登录/刷新/额度解析回归。
- 在真实设置页打开「供应商 → Google」后，无 token 账号没有再产生新的 `agy` 进程或 `cli.log`；只有带 token 的账号执行额度查询，Google 授权页未再弹出。
- 已重新打包并替换 `/Applications/OneBoard.app`；安装包二进制包含浏览器隔离逻辑，启动后仅保留 OneBoard、日历、Mac 状态三个原有状态项。
- 最终安装后无 token 账号的 `cli.log` 时间保持不变，未出现新的登录/授权进程。

## 仍未完成

- 15 分钟后台周期建议继续观察一次；设置页刷新与后台循环共用同一预检。

## 边界

- 不改变登录入口：用户显式点击「重新登录」仍会打开浏览器授权。
- 不清理账号、token 或用户配置；缺失 token 的账号只标记为需重新登录。

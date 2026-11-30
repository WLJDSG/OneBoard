# Antigravity 切换账号凭据修复

## 背景

在「Agent 客户端 → Antigravity」点击第二个账号的「切换账号」后，卡片马上变成「使用中」，但实际 `agy` 仍以第一个账号的钥匙串登录态运行。再次刷新时额度仍来自旧账号，切换等于只改了界面高亮。

## 根因

- 两个隔离账号中只有第一个存在 `.gemini/antigravity-cli/keychain-token`；第二个账号是早期版本添加的，没有独立 token 文件。
- `GeminiAccountService.switchAntigravityAccount` 调用了 `activateAccountToken`，但忽略返回值。没有 token 时钥匙串不会被覆写，函数仍继续执行并写入 `store.activeAccountID`。
- 视图只监听 `activeAccountID`，所以界面显示「使用中」，实际登录态没有变化；错误也没有回传给用户。
- 「切换账号」标签本身只是 `Text`，点击依赖整张卡片的 `onTapGesture`，缺少明确的按钮语义。

## 修改

- 切换前校验目标隔离账号的独立 AGY token；旧账号缺少文件时，按邮箱尝试从当前共享钥匙串回填，避免把 A 的 token 写到 B 名下。
- 仍无凭据时抛出 `authenticationRequired`，不再静默更新 `activeAccountID`；有凭据但钥匙串覆写失败时同样中止，并在关闭 Antigravity 后失败时负责重新拉起。
- 只有凭据校验、钥匙串覆写和桌面 token 写入都完成后，才更新活动账号。
- `GeminiAccountViewModel.switchAccount` 捕获缺少凭据错误后，先执行一次显式重新登录，成功后再重试切换；取消登录则保留原账号并返回「重新登录未完成，账号未切换」。
- 将「切换账号」改为真实 `Button`，保留原胶囊样式并增加「切换到 %@」提示与切换中禁用。
- 从共享组件拆出 `AccountAuthBannerView`，Agent 客户端页在补登录期间显示授权链接、复制按钮、授权码输入与取消；此前只有 Gemini 账号页有输入框，从 Agent 页触发的登录没有地方粘贴授权码，CLI 等满 60 秒后必然超时。
- 新增 `AntigravityOAuthCodeAutoFill`：登录期间轮询前台受支持浏览器的辅助功能树，仅在窗口标题包含 Antigravity 时按下授权回调页的“复制到剪贴板”，读取授权码后立即还原用户原剪贴板并提交给 CLI；找不到按钮或读取失败时保留手动粘贴。
- 补充中英文文案与模块/专题/使用指南边界说明。

## 验证

- `swift build --disable-sandbox` 通过。
- `GeminiAccountTests` 20 项通过，新增：缺少凭据时抛错且不改变原活动账号；有独立 token 时完成激活。
- `AntigravityKeychainTokenTests` 9 项通过，新增：共享钥匙串邮箱匹配时才回填账号 token，邮箱不匹配不写入。
- 真实设置页复现：修复前点击第二个账号后 `active_gemini_account_id` 变化，但系统钥匙串仍为第一个账号邮箱。
- 修复后在 Agent 客户端页触发补登录会显示统一授权条；在 60 秒内粘贴浏览器授权码即可完成登录并继续切换。
- 用真实 Chrome 与 Safari 授权回调页验证：辅助功能树可读取“复制到剪贴板”按钮，按下后剪贴板得到测试授权码并自动还原原内容；Chrome 前台端到端提交后 CLI 返回 `invalid_grant`（测试码无效），登录失败后原钥匙串自动恢复；前台切回 OneBoard 时自动抓取停止，保留手动粘贴。
- 打包、安装包校验与替换 `/Applications/OneBoard.app` 按标准发布流程执行。

## 边界

- 不清理、不重建用户账号与 token；缺少凭据的旧账号只补一次登录，不删除原额度快照。
- 不改变自动刷新策略：后台刷新仍只读登录态，不会打开浏览器。

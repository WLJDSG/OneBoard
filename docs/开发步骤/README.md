# 开发流程

## 开始与实现

1. 确认目录、分支及已有改动，按 [AGENTS.md](../../AGENTS.md) 读取相关专题约束。
2. 从[模块导航](../../OneBoard/Modules/README.md)定位代码；修复先明确复现条件和影响范围，再做最小修改。
3. 只更新受影响的产品说明、模块职责或专题规则。过程、测试数量和验收结果写入当月[开发日志](../开发日志/README.md)。

## 验证代码

默认按影响范围验证，不在每次代码改动后运行全量测试：

- 小范围修复只运行直接相关的测试和必要的编译检查；修复应补充能复现症状的回归。
- 涉及公共基础逻辑、跨模块行为，或定向测试发现异常时，按实际影响扩大验证范围；需要全量测试时简要说明原因。
- 同一份代码已通过的检查不重复运行；后续有改动时只重跑受影响的检查。不得仅因准备交付或打包再跑一遍全量测试。
- 测试日志保存到文件，默认只读取失败信息和最终汇总；只有定位具体问题时才展开相关日志，减少等待、无效输出和 token 消耗。
- 构建与测试默认使用 `nice -n 10` 降优先级并限制并行核数（`-j 4`），避免打满 CPU；禁止同时在多个会话对同一仓库并发执行 `swift build`、`swift test` 或 `package_app.sh`。
- 纯文档调整只检查差异、链接和规则一致性，不运行测试、编译或打包。

测试需要密码库且尚未准备好时，在仓库根目录运行 `bash script/build_crypto_library.sh`。SwiftPM 命令在 `OneBoard/` 内执行，定向验证示例：

```bash
cd OneBoard
nice -n 10 swift test -j 4 --disable-sandbox --filter ScreenshotSelectionTests
```

将示例中的测试类替换为本次受影响的测试。必要时运行 `nice -n 10 swift build -j 4 --disable-sandbox`；需要全量测试时运行 `nice -n 10 swift test -j 4 --disable-sandbox`。标准打包脚本已包含 Release 构建，准备打包时无需预先重复执行同一构建；单独验证 Release 时使用 `nice -n 10 swift build -c release -j 4 --disable-sandbox`。

日常编译验证走默认 debug（按文件增量，改一个 OneBoardKit 文件约 10 秒）；Release 走整模块 WMO，改单文件约 100~165 秒，只在出包和性能、内存、并发时序相关验收时使用，不能用 debug 结果代替。需要在本机看到界面时用 `bash script/dev_app.sh`（debug 增量编译 + 复用上次 app 骨架，改一行约 17 秒），加 `--install` 会覆盖 `/Applications/OneBoard.app`，交付前必须重新 `script/package_app.sh`；刚跑过打包的第一次 `dev_app.sh` 会重编一遍 debug（约 70 秒），属配置切换的正常代价。打包脚本的扩展编译、缓存位置与 DMG 校验开关见[构建提速清单](../../.planning/2026-12-04-build-speedup/plan.md)。

修改 Rust 代理时，在仓库根目录补充：

```bash
cargo check --locked --manifest-path OneBoard/Modules/AIModels/ProxyRuntime/Cargo.toml
```

报告实际运行的验证范围：定向通过只说明相关测试通过，不冒充全量通过；退出码为零但没有对应测试汇总时不能宣称测试全部通过。环境失败、产品失败和跳过分别记录。

## 桌面验收与交付

- 涉及窗口、权限、悬停、拖放、鼠标或首次打开时，使用真实 macOS 图形会话验证；渲染、构建和签名不能替代交互验收。
- 打包使用[标准发布流程](../打包与修复流程/README.md)，保留原开发证书，最终输出 `build/OneBoard.dmg`。
- 不得将上次安装包描述为本轮重新构建。
- 最终说明完成内容、验证依据和仍未完成的验收；未授权不提交或推送。

这里不维护已完成阶段列表。历史进度以日志和 Git 为准。

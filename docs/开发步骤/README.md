# 开发流程

## 开始与实现

1. 确认目录、分支及已有改动，按 [AGENTS.md](../../AGENTS.md) 读取相关专题约束。
2. 从[模块导航](../../OneBoard/Modules/README.md)定位代码；修复先明确复现条件和影响范围，再做最小修改。
3. 只更新受影响的产品说明、模块职责或专题规则。过程、测试数量和验收结果写入当月[开发日志](../开发日志/README.md)。

## 验证代码

从仓库根目录准备密码库，然后进入 SwiftPM 根目录：

```bash
bash script/build_crypto_library.sh
cd OneBoard
swift test --disable-sandbox
swift build -c release --disable-sandbox
```

修复应包含能复现症状的回归；涉及代理时，在仓库根目录补充：

```bash
cargo check --locked --manifest-path OneBoard/Modules/AIModels/ProxyRuntime/Cargo.toml
```

定向测试通过不能代替全量结果；进程退出码为零但没有完整测试汇总时不能宣称全部通过。环境失败、产品失败和跳过分别记录。

## 桌面验收与交付

- 涉及窗口、权限、悬停、拖放、鼠标或首次打开时，使用真实 macOS 图形会话验证；渲染、构建和签名不能替代交互验收。
- 打包使用[标准发布流程](../打包与修复流程/README.md)，保留原开发证书，最终输出 `build/OneBoard.dmg`。
- 纯文档调整检查链接、规则完整性与差异，不必重复编译或重打包；不得将上次安装包描述为本轮重新构建。
- 最终说明完成内容、验证依据和仍未完成的验收；未授权不提交或推送。

这里不维护已完成阶段列表。历史进度以日志和 Git 为准。

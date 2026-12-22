# oneboard-contracts

OneBoard 跨平台共享契约 Crate，定义统一错误码、插件三级加载模型、13 项权限风险分级、v2 向后兼容清单校验、去重基础原语、自动化动作与 MCP 消息和配置规则。

## 目录与文件

- `Cargo.toml` 声明 Crate 元数据、`serde` 和 `serde_json`、用于核对客户端配置的 `saphyr-parser` 和 `toml_edit`。
- `src/`：契约模型、校验规则与单元测试源码。

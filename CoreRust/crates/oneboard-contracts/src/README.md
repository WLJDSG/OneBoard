# oneboard-contracts/src

`oneboard-contracts` 源码目录。

## 文件

- [mcp_config.rs](mcp_config.rs) 检查四款客户端的配置格式与归属，生成限定范围的可逆改动。

- [mcp.rs](mcp.rs) 验证单帧 MCP 请求，过滤客户端自报身份和未知方法，保留请求 ID 的类型。

- `lib.rs`：跨平台 DTO、`ErrorCode`、`PluginTier`、`PluginManifestV2` 校验器与 FNV-1a 哈希/文本归一化原语及单元测试。
- [automation.rs](automation.rs) 定义首批五个自动化动作的输入、输出、权限范围与错误码，包含规范化和长度边界测试。

# com.oneboard.plugin.text-tools · 文本与密码工具

从 OneBoard 抽离的文本与密码工具箱原生 `.bundle` 插件，提供 AI 文本处理、JSON、时间戳、编码、密码运算（静态链接 OpenSSL）、JWT 与本机 IP 查询。

- `manifest.json`：v2 插件清单（`kind: nativeBundle`，`entry: TextTools.bundle`）。
- `Info.plist`：`NSPrincipalClass = OneBoardTextToolsPluginEntry`。
- `build.sh`：编译 `CryptoBridge.c` 并静态链接 `libcrypto.a` 生成 `TextTools.bundle`。
- `CryptoBridge/`：OpenSSL C 桥接层。
- [Sources](Sources/README.md) — 插件源码与 SQLite 密钥库。
- [Tests](Tests/README.md) — 单元测试。

[返回 Plugins](../README.md)
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |

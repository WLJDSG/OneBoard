# TextTools · 文本与密码工具箱

提供 AI 文本处理、JSON、时间戳、编码、密码运算、JWT、本机 IP 与结果阅读。

## 阅读入口

- [TextToolsViewModel.swift](ViewModels/TextToolsViewModel.swift)
- [TextToolService.swift](Services/TextToolService.swift)

## 代码归属

草稿按工具独立保留在内存；生成密钥记录由 CryptoKeyStore 管理，底层密码接口经 CryptoBridge。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[账号模型与工具](../../../docs/工程约束/账号模型与工具.md)。

目录按 `Models`、`Services`、`ViewModels`、`Views` 分层；密码与网络执行放 Services，编辑器及结果展示放 Views。

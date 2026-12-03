# TextTools · Services

执行文本工具的实际运算：JSON/时间戳转换、加解密、JWT、密钥记录和网络地址查询。

- [TextToolService.swift](TextToolService.swift) — 工具目录与 AI 提示词、输入校验、JSON 格式化、时间戳换算、密钥/IV 生成和加解密分发；含 `CryptoOperation` 与本机地址枚举。
- [CryptoWorkbenchService.swift](CryptoWorkbenchService.swift) — 编码格式、摘要/HMAC/AES/SM4/RSA 等操作的统一执行与输出编码。
- [OpenSSLCrypto.swift](OpenSSLCrypto.swift) — 通过 CryptoBridge 静态链接的 OpenSSL 执行国密、RSA 与 EVP 运算，不启动 shell、不落盘密钥。
- [JWTService.swift](JWTService.swift) — JWT 生成、解码与签名验证，覆盖 HS/RS/PS/ES 算法。
- [CryptoKeyStore.swift](CryptoKeyStore.swift) — GRDB `crypto_keys` 表、密钥记录增删与保留条数限制。
- [PublicIPService.swift](PublicIPService.swift) — 请求 `ipwho.is` 并解析公网 IP、ASN 与地区信息，带超时和错误映射。
- [DeveloperToolboxServices.swift](DeveloperToolboxServices.swift) — 纯本地高频开发工具引擎：文本 Diff 对比、正则实时测试、Cron 5/6 段解析与触发时间计算、UUID v4/v7 与 ULID 生成反解、CoreImage 二维码生成与 Vision 条码识别。

[返回 TextTools](../README.md) · [工程结构](../../README.md)

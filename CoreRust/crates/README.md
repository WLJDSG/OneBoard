# CoreRust/crates

进程内轻量共享领域内核与 FFI 导出层，供 macOS（Swift）与 Windows（C# `.NET 10`）共用。

## 子目录

- `oneboard-contracts/`：跨平台统一 DTO、错误码、插件三级加载枚举、权限风险分级与 v2 清单校验规则。
- `oneboard-text-core/`：JSON 保精度格式化/压缩、离线隐私脱敏、CSV/TSV/KV 洗表、Base64/Hex/SHA/HMAC、JWT 解码与单遍模板渲染。
- `oneboard-data-core/`：严格有界缓存（容量/字节/TTL）、剪贴板指纹去重、命令/剪贴板模糊搜索评分与统一 SQLite WAL 迁移基线。
- `oneboard-sync-core/`：AES-256-GCM + PBKDF2 加密 `.obbackup` 容器、WebDAV 三路增量同步与冲突解决、断点续传分片状态机。
- [oneboard-remote/](oneboard-remote/)：远程桌面的会话授权、路径选择、坐标转换、共享中继预算及跨端接口。
- `oneboard-ffi/`：C-ABI 导出动态/静态库，包含 `csbindgen` C# P/Invoke 生成与 C 头文件。
- `oneboard-weather/`：Open-Meteo 城市与七天预报解析、日期分组、气象代码和单位换算。

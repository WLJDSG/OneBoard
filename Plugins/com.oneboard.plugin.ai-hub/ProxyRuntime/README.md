# ProxyRuntime · 模型请求代理

Rust 子进程，负责模型请求代理和用量事件输出，由同插件的 [AIProxyRuntime.swift](../Sources/AIModels/Services/AIProxyRuntime.swift) 启停。

- [src/main.rs](src/main.rs)：进程入口、代理启动和事件处理。
- [Cargo.toml](Cargo.toml)：依赖与可执行产物声明。
- [Cargo.lock](Cargo.lock)：锁定依赖，必须随源码提交。
- `target/`：Cargo 本地构建缓存和产物，不提交。

使用 Cargo 独立构建，SwiftPM 不编译本目录。仓库根目录的构建脚本调用 Cargo，并将二进制放入 App。凭据由宿主在内存中传入，退出随宿主清理。

在仓库根目录执行：

```bash
cargo build --release --locked --manifest-path OneBoard/Modules/AIModels/ProxyRuntime/Cargo.toml
```

[返回模型模块](../README.md)

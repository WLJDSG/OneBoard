# ProxyRuntime · 模型请求代理

Rust 子进程，负责模型请求代理和用量事件输出，由同插件的 [AIProxyRuntime.swift](../Sources/AIModels/Services/AIProxyRuntime.swift) 启停。

- [src/main.rs](src/main.rs)：进程入口、代理启动和事件处理。
- [Cargo.toml](Cargo.toml)：依赖与可执行产物声明。
- `Cargo.lock`：官网渠道使用的依赖锁，必须随源码提交。缺失时需从可信版本恢复，禁止绕过 --locked。
- `target/`：Cargo 本地构建缓存和产物，不提交。

使用 Cargo 独立构建，SwiftPM 不编译本目录。官网渠道由插件 build.sh 调用 Cargo 并将二进制放入插件，商店实验构建不装配该进程。凭据由宿主在内存中传入，退出随宿主清理。

在仓库根目录执行：

```bash
nice -n 10 cargo build -j 4 --release --locked --manifest-path Plugins/com.oneboard.plugin.ai-hub/ProxyRuntime/Cargo.toml
```

[返回模型模块](../README.md)

# Updates · Services

提供远程版本查询与本地安装包校验替换能力。

## 文件
- [GitHubReleaseClient.swift](GitHubReleaseClient.swift) — 优先拉取静态 `releases.json` 清单并回退 GitHub Releases API，支持 ETag 缓存与跨版本增量日志计算。
- [AppUpdateInstaller.swift](AppUpdateInstaller.swift) — 下载 DMG、校验 SHA-256 与代码签名并原地替换重启。

[返回模块](../README.md)

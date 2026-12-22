# 屏幕记忆

- [manifest.json](manifest.json) 声明独立安装标识、屏幕录制和辅助功能权限、回想设置页。
- [build.sh](build.sh) 构建可独立安装的签名引擎。入口在 [ScreenMemoryPluginEntry.swift](../com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/ScreenMemoryPluginEntry.swift)，与知识库共用 SwiftPM 工程和模型目录。

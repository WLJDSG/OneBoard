# FinderSync · Finder 扩展

在 Finder 中提供菜单并向所属主应用发送文件操作请求。

## 阅读入口

- [FinderSyncController.swift](FinderSyncController.swift)
- [Info.plist](Info.plist)

## 归属边界

通过打包脚本独立构建扩展，不编入 OneBoardKit；实际文件操作由主应用执行，扩展保持上下文和请求边界。

[返回工程结构](../README.md)

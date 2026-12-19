# Helpers

本目录提供插件按需启动的独立进程入口。

- [FileImageWorker.swift](FileImageWorker.swift) 处理文件图片识别和屏幕记忆文字识别，通过与插件相连的本地套接字收发单张图片或原尺寸屏幕帧及识别文本，空闲时退出。

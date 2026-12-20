# 远程桌面引擎

独立进程负责显示器共享和会话管理。移动端复用协议与网络适配。

- [Info.plist](Info.plist) 声明进程身份、本地网络、共享、辅助功能和下载目录使用说明。
- [Desktop/](Desktop/) 提供 Mac 连接窗口、授权表单和菜单栏停止入口。
- [Shared/](Shared/) 接入共享内核、设备身份、信令、WebRTC、输入与文件传送。
- [Mac/](Mac/) 实现被控 Mac 的显示器采集、文稿操作与待命管理。
- [Cloud/](Cloud/) 提供 CloudKit、个人 Worker 邮箱和中继协调。
- [Provision/](Provision/) 负责个人服务的授权、部署与撤销。

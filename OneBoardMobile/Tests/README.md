# 移动主控测试

本目录使用 XCTest 验证移动主控逻辑及本机 WebRTC 回环，无需摄像头、录屏或外部中继。

- [MobilePairingTests.swift](MobilePairingTests.swift) 验证配对码格式、扫码版本和快捷键顺序。
- [MobileDiscoveryTests.swift](MobileDiscoveryTests.swift) 验证已配对 Mac 的延迟发现、精确匹配、超时回退、取消和返回前台重试。
- [MobileViewportTests.swift](MobileViewportTests.swift) 验证 1080p 默认值、保存和恢复画质偏好、无画面拒绝输入、黑边、多指手势与 1 至 8 倍缩放、偏心与移动锚点、旋转时的平移边界、远端点击坐标以及控制权切换时旧触点失效。
- [MobileMediaTests.swift](MobileMediaTests.swift) 检查手机与 Mac 的 H.264 等级协商、Metal 刷新配置、Rust 静态链接、授权前断开、TLS 早于媒体就绪结束、合成视频帧解码和事件与文件数据通道，两个端点均位于同一测试进程。

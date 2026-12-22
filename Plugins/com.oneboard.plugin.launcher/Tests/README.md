# 启动台手势测试

- `DesktopPinchTests.swift` 检查手势归属、取消、重复结束和桌面窗口快照，不向系统发送手势。

从仓库根目录执行

```sh
mkdir -p .build-work
nice -n 10 xcrun swiftc -j 4 Plugins/com.oneboard.plugin.launcher/{Sources/DesktopPinch,Tests/DesktopPinchTests}.swift -o .build-work/DesktopPinchTests
.build-work/DesktopPinchTests
```

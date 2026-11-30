# SystemStatus · Mac 状态

采集并展示网络、CPU、内存、磁盘、电池及进程信息。

## 阅读入口

- [MacStatusModel.swift](MacStatusModel.swift)
- [MacStatusAppUsageSampler.swift](MacStatusAppUsageSampler.swift)：有截止时间与输出上限的单次进程流量查询，取消后完成自身子进程清理。
- [MacStatusView.swift](MacStatusView.swift)

## 代码归属

缺失指标不伪造；状态项由 App_minimal 持有，开关与浮窗由宿主协调。设备电量轮询在应用启动后即运行，不依赖 Mac 状态浮窗首次打开；直连设备短暂断连时保留最后已知快照 2 小时，超过 5 分钟标记为缓存值并停止低电量提醒。

快速指标与应用流量分开采样；每个模型最多保留一个流量查询，停止或重开后的旧结果不回写，也不建立新的用量基线。
CPU 与内存查询共用当次获取的 host port，采样结束释放该引用。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[菜单栏与状态面板](../../../docs/工程约束/菜单栏与状态面板.md)。

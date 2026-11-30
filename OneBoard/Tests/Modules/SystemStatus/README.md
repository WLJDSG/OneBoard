# Tests · SystemStatus

Mac 状态模块回归：磁盘/电池/蓝牙设备采样、进程用量采集、菜单栏指示宽度与采样生命周期。

## 文件
- [DeviceBatteryTests.swift](DeviceBatteryTests.swift) — 蓝牙 JSON 解析 AirPods 分项与外设、iCloud 标准/精简快捷指令 JSON、合并直连/iCloud 去重排序、直连设备短暂断连保留 2 小时、超过 5 分钟标记缓存、低电量仅提醒一次。
- [MacStatusAppUsageSamplerTests.swift](MacStatusAppUsageSamplerTests.swift) — 成功输出与缓冲排空、空成功区别于启动失败、超时只杀自有进程、取消等待清理、已取消不启动、超限/非法输出/非零退出视为不可用。
- [MacStatusHostPortLifetimeTests.swift](MacStatusHostPortLifetimeTests.swift) — 真实采样后释放 host port 引用。
- [MacStatusIndicatorWidthTests.swift](MacStatusIndicatorWidthTests.swift) — 网络画布不随数字/单位改变尺寸；菜单栏图标统一 18pt 模板画布。
- [MacStatusSamplingLifecycleTests.swift](MacStatusSamplingLifecycleTests.swift) — 待处理生产不阻塞快速采样、停止不发布迟到结果、重启保留槽位并拒绝旧基线、重复启动不新建、用量自首个成功基线累计、不可用 provider 不阻塞。
- [MacStatusSustainedSamplingTests.swift](MacStatusSustainedSamplingTests.swift) — 真实 provider 连续 65 次观测并排空。
- [MacStatusTests.swift](MacStatusTests.swift) — 磁盘十进制单位、可用容量含可回收空间、无效估算回退剩余空间、实时采样返回真实容量与历史。

[返回 Tests](../../README.md)

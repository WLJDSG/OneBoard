# Tests · NetworkCapture

网络抓包模块回归：请求/响应表格与 JSON 视口、脱敏、HAR/curl 导入重放、证书授权与大数据性能。

## 文件
- [CaptureDraftStatusTests.swift](CaptureDraftStatusTests.swift) — 未执行 curl 草稿为中性状态并保留标记；草稿分类与证据不虚构网络失败；待处理失败与 HTTP 状态区分。
- [CaptureOverviewSourceTests.swift](CaptureOverviewSourceTests.swift) — 导入 curl/HAR 草稿的来源标记往返；响应状态不作为草稿来源证据；显式重放来源独立。
- [NetworkCaptureTests.swift](NetworkCaptureTests.swift) — 请求选择/表头视口与首轮滚轮、JSON 无障碍不预建屏外视图、大 body 独立滚动、嵌套 JSON/URL/表头脱敏、HAR 二进制/重复表头、curl 遮蔽密钥、证书安装范围、流持久化与事件合并基准。

[返回 Tests](../../README.md)

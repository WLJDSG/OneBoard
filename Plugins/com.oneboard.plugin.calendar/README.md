# com.oneboard.plugin.calendar · 日历

从 OneBoard 抽离的日历原生 `.bundle` 插件，提供菜单栏日历、农历与节假日、倒数日与系统日历同步。

「休」和「班」使用[年度放假快照](../../calendar-holidays/README.md)。打开面板时异步读取当年、次年和月格所跨年份，每年最多每 24 小时发起一次 HTTPS 检查。校验后将快照和 ETag 原子写入应用支持目录 `OneBoard/Calendar/Holidays/cn/v1/`。本地与内置快照取较新版本，缺少年份时沿用 LunarSwift。停用日历取消同步。农历、节气和普通节日照常计算。

日历右侧点击「选择城市」，按国家或地区、省州和城市添加常用地点。点击地名即可切换，右键可移除，更多菜单可查看数据来源、关闭天气并保留地点。最多保存 32 个常用地点，重开面板后恢复上次选择。月历显示所选城市当地 7 天预报，点击天气卡片可展开逐小时详情。逐小时预报支持左右滑动，点击箭头可跳转六小时。右栏的城市、天气、统计、日程和待办一起上下滚动，切换日期或打开选城面板时回到顶部。

点击定位箭头启用自动定位。可在「设置 → 授权 → 定位服务」管理权限。打开日历和预报到期时按需请求单次定位，关闭面板或手动选城后停止。插件在本机匹配最近的收录城市，距城市中心超过 80 公里或无法定位时可手动选城。自动定位结果不写入常用地点。

首次选城或定位时在线获取 [GeoNames 城市与一级行政区](https://download.geonames.org/export/dump/)（cities15000、admin1CodesASCII），主要覆盖人口超过 1.5 万的城市和行政中心。单份索引最多 6 MB，7 天后按需更新，更新失败时使用 90 天以内的缓存。切换已保存的城市无需下载目录。天气来自 [Open-Meteo](https://open-meteo.com/)，请求使用城市坐标。数据依据 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 使用。免费天气接口用于[非商业用途](https://open-meteo.com/en/terms)。内存中保留最近查看的 8 个城市的预报，30 分钟或城市当地午夜到期。

- `manifest.json`：v2 插件清单（`kind: nativeBundle`，`entry: Calendar.bundle`）。
- `Info.plist`：`NSPrincipalClass = OneBoardCalendarPluginEntry`。
- `weather-cargo.sh` 使用 SHA-256 校验的 Rust 官方工具链构建天气库，首次构建需联网，缓存于仓库的 `.build-work/rust-macos/`。执行 `bash weather-cargo.sh test` 可用同一工具链运行共享天气测试。
- `build.sh`：编译共享天气库及内嵌 `LunarSwift` 模块并签名 `Calendar.bundle`。
- `Vendor/LunarSwift/`：保留上游 LICENSE 的 `LunarSwift` 纯 Swift 源码。
- [Sources](Sources/README.md) — 插件源码与菜单栏日历自托管入口。
- [Tests](Tests/README.md) — 单元测试。

[返回 Plugins](../README.md)
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |

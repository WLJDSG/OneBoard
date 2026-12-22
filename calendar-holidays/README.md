# 日历年度数据

[cn](cn/README.md) 存放中国大陆放假安排，按公历年更新。日历插件 1.0.9 起读取公开仓库 `main` 分支的静态文件，数据变更可单独提交，插件市场和宿主无须重新发版。

## 年度核对与纠错

1. 以国务院办公厅原文为准，按放假区间逐日录入，包含区间内周末，补班只录公告列出的日期。跨年区间分别更新两个公历年文件，保留各自其余安排。未公布的日期不推算。
2. 维护者在变更中列出公告链接、每段首末日期、补班日和汇总数量。由项目维护者逐条复核后，具有仓库合并权限的人再合入主线。CI 校验格式、版本和变更，不替代公告核对，不自动发布。
3. 从仓库根目录运行 `bash Plugins/com.oneboard.plugin.calendar/weather-cargo.sh test`。设置 `HOLIDAY_BASE` 为上版 JSON 所在目录可核对 revision。用 `python3 script/tests/test_calendar_holidays.py` 做隔离月格验收。
4. 发布后核对 [2027 静态文件](https://raw.githubusercontent.com/WLJDSG/OneBoard/main/calendar-holidays/cn/v1/2027.json) 对应年度的响应、版本及日期。纠错时恢复正确内容并提高 revision，已下载的客户端拒收同版或低版。按年最多每 24 小时检查一次。断网沿用本地有效快照。

随插件首次内置的 2027 数据依据[国办发明电〔2026〕10 号](https://chinajob.mohrss.gov.cn/h5/c/2026-11-09/635850.shtml)核对。放假 29 天，补班 5 天。休表示公告列入放假区间，班表示指定补班，空白表示无调休角标。

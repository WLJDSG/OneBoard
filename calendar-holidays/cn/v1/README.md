# 年度快照 v1

`YYYY.json` 是对应年份的完整快照，例如 [2027.json](2027.json)。文件名与 year 一致，schemaVersion 为 1，calendar 为 CN，revision 从 1 开始逐次增加，sources 列出公告 HTTPS 链接。days 以本地公历 YYYY-MM-DD 唯一标识日期，值包含 type（dayOff 或 makeupWorkday）与 name（节日名称）。删除记录表示撤销该日期的调休角标。

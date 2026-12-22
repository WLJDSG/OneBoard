# oneboard-weather

共享日历天气数据解析与归一化，平台负责 HTTPS 传输和视图。

- `Cargo.toml` 定义 Rust 库与静态链接目标。
- `lib.rs` 解析 Open-Meteo 城市结果、当地日期和逐小时预报，包含 C 接口及单元测试。
- `places.rs` 按国家、一级行政区查询城市，以球面距离在本机匹配 80 公里内最近的收录地点。
- `index.rs` 校验并解压在线 [GeoNames 数据](https://download.geonames.org/export/dump/)（cities15000.zip、admin1CodesASCII.txt），按人口排序并生成本机索引。
- `regions-zh.tsv` 为中国一级行政区提供中文显示名称，基于 [GeoNames](https://www.geonames.org/) 中文别名整理，遵循 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)。可选地区由在线目录决定。
- `holidays.rs` 为日历插件和 CI 提供年度放假快照校验、重复日期检测、版本差异核对和 C 接口。

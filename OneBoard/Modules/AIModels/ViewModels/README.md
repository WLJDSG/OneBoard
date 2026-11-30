# AIModels · ViewModels

持有模型设置页的供应商列表与切换/导入/联动状态，并协调额度与模型目录刷新。

## 文件

[AIModelSwitcherViewModel.swift](AIModelSwitcherViewModel.swift) 编排供应商增删改、排序、切换、外部导入与官方账号联动；[AIUsageViewModel.swift](AIUsageViewModel.swift) 维护额度快照、本地 token 统计与快速模型列表。两者只调用 Services，不直接读写客户端配置文件。

[返回 AIModels](../README.md) · [工程结构](../../../README.md)

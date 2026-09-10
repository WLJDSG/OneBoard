# 产品需求入口

[项目 README](../../README.md) 维护当前功能、使用方式和适用限制，本页只说明需求归属，不重复功能介绍或历史开发清单。

| 功能域 | 实现模块 | 需求边界 |
| --- | --- | --- |
| 截图、OCR、翻译 | Screenshot | 分屏捕获、标注、手动长截图与独立翻译会话 |
| 剪贴板、文件暂存 | Clipboard、FileStaging | 历史、收藏、模板、预览与文件拖放 |
| 日历、待办、状态 | Calendar、Todo、SystemStatus | 共用任务快照，独立状态项与浮窗生命周期 |
| 菜单栏、滚轮 | MenuBarOrganizer、MouseScrolling | 系统增强开关及原生交互 |
| 账号与模型 | AIModels、CodexAccounts | 供应商配置、工作区身份、代理、额度与用量 |
| 工具箱 | TextTools | 独立草稿、本地运算及显式 AI 请求 |
| 网络与备份 | Gateway、CloudSync | 受控网络变更、目录授权与配置恢复 |

新需求明确触发方式、用户可见结果、失败/取消行为、数据是否持久化及验收条件。具体功能不变量维护在[专题约束](../工程约束/README.md)，代码入口见[模块导航](../../OneBoard/Modules/README.md)。

已完成事项和测试数量只写[开发日志](../开发日志/README.md)，不以历史完成标记代替当前验收。

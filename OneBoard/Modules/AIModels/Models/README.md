# AIModels · Models

定义供应商配置、模型选型与额度展示所需的类型，供服务层和界面共用。

## 文件

- [AIConfiguredModelSelection.swift](AIConfiguredModelSelection.swift) — 内置翻译/OCR/文本助手的选型标识及可用性、摘要解析。
- [AIProviderPreset.swift](AIProviderPreset.swift) — 内置供应商连接模板（地址、协议、额度接口）与匹配规则。
- [AIProviderProfile.swift](AIProviderProfile.swift) — 供应商配置、客户端/协议/额度枚举及校验。
- [AIProviderQuotaPresentation.swift](AIProviderQuotaPresentation.swift) — 供应商卡片与总览使用的额度文案和告警状态。
- [ConfiguredAISelectionService.swift](ConfiguredAISelectionService.swift) — 按选型执行翻译/补全，兼容旧 UUID 并桥接 Codex 文本调用。

[返回 AIModels](../README.md) · [工程结构](../../../README.md)

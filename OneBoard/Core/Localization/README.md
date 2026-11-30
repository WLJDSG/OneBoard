# Core · Localization

维护界面文案的中英对照与占位符翻译。

[L10n.swift](L10n.swift) 读取 `appLanguage`，用 `tr`/`format` 翻译应用文案，格式拼接不把用户文本当作格式字符串；它不翻译用户内容、密钥、模型 ID 或持久化标识。[English.swift](English.swift) 保存英文字典。新增文案先写中文键，再补英文；产品名与系统术语保持原样。

字典缺失时回退中文键，避免界面出现空白文案。

[返回 Core](../README.md) · [工程结构](../../README.md)

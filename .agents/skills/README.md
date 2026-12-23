# 技能集合

存放 OneBoard 仓库自有的 agent 技能，每个子目录通过 `SKILL.md` 定义适用场景。

## 技能

- [oneboard-code-hygiene/](oneboard-code-hygiene/README.md)：工程卫生、后台能耗、本地化与代码质量巡检。
- [oneboard-live-regression/](oneboard-live-regression/README.md)：卡顿、滚动、抓包或窗口交互缺陷的真实场景回归。
- [oneboard-theme-designer/](oneboard-theme-designer/README.md)：OneBoard 自定义主题、图标、壁纸与 CSS 覆写设计及校验（与主题工坊插件内置 Skill 保持单一真源）。
- [oneboard-ui-style/](oneboard-ui-style/README.md)：宿主、插件与原型的界面样式、组件选择和视觉验收。
- [product-demo-pilot/](product-demo-pilot/README.md)：宣传视频或功能演示的小样制作与验收。

技能入口均为各目录内的 `SKILL.md`，执行配置在 `agents/openai.yaml`，参考资料按需放在 `references/`。

[返回仓库根](../../README.md)

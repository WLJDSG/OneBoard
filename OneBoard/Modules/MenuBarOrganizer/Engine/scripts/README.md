# MenuBarOrganizer · Engine/scripts（上游脚本）

Thaw 2.0.1 的覆盖率、代码生成与发布辅助脚本，随引擎 vendored，供上游 CI 使用。

- [coverage-report.py](coverage-report.py) — 按 SonarCloud 的包含/排除规则统计 xcresult 覆盖率。
- [normalize-coverage.py](normalize-coverage.py) — 把 coverage.xml 的绝对路径改为仓库相对路径。
- [generate-credits.py](generate-credits.py) — 从 Crowdin Top Members CSV 生成 CREDITS.md。
- [generate-swiftlint-inputs.sh](generate-swiftlint-inputs.sh) — 从 Git 跟踪的 Swift 文件生成 SwiftLint 输入清单。
- [release.sh](release.sh) — 选择远端 tag 并 dispatch 上游 release 工作流。
- [swiftlint-inputs.xcfilelist](swiftlint-inputs.xcfilelist) — 上述脚本生成的 SwiftLint 输入清单。

OneBoard 构建引擎走 [`script/build_thaw_engine.sh`](../../../../../script/build_thaw_engine.sh)，不执行这些上游发布脚本。

[返回引擎](../README.md) · [工程结构](../../../../README.md)

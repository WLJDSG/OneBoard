# oneboard-ffi/src

`oneboard-ffi` C-ABI 导出实现源码目录。

## 文件

- `lib.rs`：导出版本号、清单 JSON 校验、字节哈希与堆字符串释放等 `extern "C"` 函数及单测。
- [automation.rs](automation.rs) 对接共享自动化契约、规范化参数摘要、返回值校验、JSON 格式化、MCP 帧校验、主体摘要与四款客户端的配置变更计划。

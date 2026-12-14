# OneBoard.Runtime/Ipc

宿主与独立高负载引擎子进程之间的通信与零拷贝通道模块。

## 文件

- `NamedPipeIpcChannel.cs`：基于 Windows Named Pipe 的 4 字节长度前缀帧收发通道（控制信令与 JSON-RPC，硬上限 4 MB）。
- `SharedMemoryChannel.cs`：基于 `MemoryMappedFile` 的 `SharedMemoryLease` 零拷贝租约句柄，用于 4K/8K 截图与大块二进制传递。

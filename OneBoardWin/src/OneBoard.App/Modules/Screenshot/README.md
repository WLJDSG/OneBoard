# Modules/Screenshot

Windows 截图与离线 OCR 模块（严格 Per-Monitor V2 物理像素坐标）。

## 文件

- `ScreenshotCaptureService.cs`：负责截图二进制落盘至 `BlobStorage`（严格不入内存缓存）、调用 RapidOCR / WinRT OCR 抽象接口与释放句柄。
- `WindowsScreenCapturer.cs`：基于 Win32 GDI `GetDC`/`BitBlt(SRCCOPY | CAPTUREBLT)` 的真实多屏物理像素区域截屏与 PNG 编码实现。

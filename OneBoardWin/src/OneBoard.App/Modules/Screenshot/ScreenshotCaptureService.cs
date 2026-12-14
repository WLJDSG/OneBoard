using OneBoard.Data.Storage;
using OneBoard.Runtime.EventBus;
using OneBoard.Runtime.Ipc;

namespace OneBoard.App.Modules.Screenshot;

public enum AnnotationToolKind
{
    Rectangle,
    Arrow,
    Mosaic
}

public sealed record PhysicalPixelRect(int X, int Y, int Width, int Height)
{
    public static PhysicalPixelRect FromPoints(int x1, int y1, int x2, int y2)
    {
        var left = Math.Min(x1, x2);
        var top = Math.Min(y1, y2);
        var width = Math.Abs(x2 - x1);
        var height = Math.Abs(y2 - y1);
        return new PhysicalPixelRect(left, top, width, height);
    }

    public bool IsEmpty => Width <= 0 || Height <= 0;
}

public sealed record ScreenshotAnnotation(
    AnnotationToolKind Kind,
    PhysicalPixelRect Bounds,
    string StrokeHex = "#EF4444",
    double StrokeThickness = 2.5);

/// <summary>
/// 区域截图与轻量标注核心服务（`hot` 热键常驻，浮窗关闭即销毁位图）：
/// 支持物理像素选区归一化、撤销/重做标注栈、零拷贝共享内存租约（供 OCR 引擎读取）与大对象落盘。
/// </summary>
public sealed class ScreenshotCaptureService
{
    private readonly BlobStorage _blobs;
    private readonly DomainEventBus _eventBus;
    private readonly Stack<ScreenshotAnnotation> _undoStack = new();
    private readonly Stack<ScreenshotAnnotation> _redoStack = new();

    public ScreenshotCaptureService(BlobStorage blobs, DomainEventBus eventBus)
    {
        _blobs = blobs;
        _eventBus = eventBus;
    }

    public IReadOnlyList<ScreenshotAnnotation> CurrentAnnotations => _undoStack.Reverse().ToArray();

    public void AddAnnotation(ScreenshotAnnotation annotation)
    {
        if (annotation.Bounds.IsEmpty)
        {
            return;
        }

        _undoStack.Push(annotation);
        _redoStack.Clear();
    }

    public bool Undo()
    {
        if (_undoStack.Count == 0)
        {
            return false;
        }

        _redoStack.Push(_undoStack.Pop());
        return true;
    }

    public bool Redo()
    {
        if (_redoStack.Count == 0)
        {
            return false;
        }

        _undoStack.Push(_redoStack.Pop());
        return true;
    }

    public void ResetSession()
    {
        _undoStack.Clear();
        _redoStack.Clear();
    }

    /// <summary>将截图原图直接落盘至内容寻址 BlobStorage 并广播 ScreenshotCaptured 事件。</summary>
    public async Task<BlobDescriptor> SaveCaptureBlobAsync(
        ReadOnlyMemory<byte> encodedImageBytes,
        PhysicalPixelRect bounds,
        CancellationToken cancellationToken = default)
    {
        var descriptor = await _blobs.PutAsync(encodedImageBytes, cancellationToken);
        _eventBus.Publish(new DomainEvent(
            DomainEventKind.ScreenshotCaptured,
            "com.oneboard.plugin.screenshot",
            DateTimeOffset.UtcNow,
            new Dictionary<string, string>
            {
                ["blobSha256"] = descriptor.Sha256,
                ["width"] = bounds.Width.ToString(),
                ["height"] = bounds.Height.ToString()
            }));
        return descriptor;
    }

    /// <summary>创建供独立 OCR 引擎零拷贝读取的共享内存租约（调用方负责 Dispose 释放）。</summary>
    public static SharedMemoryLease CreateOcrZeroCopyLease(ReadOnlySpan<byte> imageBytes) =>
        SharedMemoryLease.CreateAndWrite(imageBytes, "OneBoard.Screenshot.Ocr");
}

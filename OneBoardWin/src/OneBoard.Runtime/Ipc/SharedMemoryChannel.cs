using System.IO.MemoryMappedFiles;

namespace OneBoard.Runtime.Ipc;

/// <summary>
/// 共享内存零拷贝租约句柄：用于宿主与 OCR / 标注 / ScreenMemory 独立引擎之间传递 4K/8K 截图与大块二进制，
/// 严禁多级字节拷贝或 Base64 编码中转；Dispose 即刻释放映射视图与内核句柄。
/// </summary>
public sealed class SharedMemoryLease : IDisposable
{
    private readonly MemoryMappedFile _mmf;
    private bool _disposed;

    public string MapName { get; }
    public long ByteLength { get; }
    public DateTimeOffset CreatedAtUtc { get; }

    private SharedMemoryLease(string mapName, long byteLength, MemoryMappedFile mmf)
    {
        MapName = mapName;
        ByteLength = byteLength;
        CreatedAtUtc = DateTimeOffset.UtcNow;
        _mmf = mmf;
    }

    public static SharedMemoryLease CreateAndWrite(ReadOnlySpan<byte> payload, string? prefix = null)
    {
        if (payload.Length <= 0)
        {
            throw new ArgumentOutOfRangeException(nameof(payload), "Shared memory payload must be non-empty.");
        }

        var mapName = $"Local\\{prefix ?? "OneBoard.Shm"}.{Guid.NewGuid():N}";
        var mmf = MemoryMappedFile.CreateNew(mapName, payload.Length, MemoryMappedFileAccess.ReadWrite);
        try
        {
            using var accessor = mmf.CreateViewAccessor(0, payload.Length, MemoryMappedFileAccess.Write);
            unsafe
            {
                byte* basePtr = null;
                accessor.SafeMemoryMappedViewHandle.AcquirePointer(ref basePtr);
                try
                {
                    payload.CopyTo(new Span<byte>(basePtr, payload.Length));
                }
                finally
                {
                    accessor.SafeMemoryMappedViewHandle.ReleasePointer();
                }
            }

            return new SharedMemoryLease(mapName, payload.Length, mmf);
        }
        catch
        {
            mmf.Dispose();
            throw;
        }
    }

    public static byte[] ReadFromExisting(string mapName, int byteLength)
    {
        if (byteLength <= 0)
        {
            throw new ArgumentOutOfRangeException(nameof(byteLength));
        }

        using var mmf = MemoryMappedFile.OpenExisting(mapName, MemoryMappedFileRights.Read);
        using var accessor = mmf.CreateViewAccessor(0, byteLength, MemoryMappedFileAccess.Read);
        var buffer = new byte[byteLength];
        unsafe
        {
            byte* basePtr = null;
            accessor.SafeMemoryMappedViewHandle.AcquirePointer(ref basePtr);
            try
            {
                new ReadOnlySpan<byte>(basePtr, byteLength).CopyTo(buffer);
            }
            finally
            {
                accessor.SafeMemoryMappedViewHandle.ReleasePointer();
            }
        }

        return buffer;
    }

    public void Dispose()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;
        _mmf.Dispose();
    }
}

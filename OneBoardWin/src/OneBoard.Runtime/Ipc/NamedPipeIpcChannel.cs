using System.IO.Pipes;
using System.Text;
using System.Text.Json;

namespace OneBoard.Runtime.Ipc;

public sealed record IpcEnvelope(string Method, string? CorrelationId, JsonElement? Payload);

/// <summary>
/// Windows 本地 Named Pipes 轻量控制信令通道（与 macOS UDS 对齐），用于宿主与独立引擎进程通信。
/// 采用行分隔 UTF-8 JSON 帧，大块图像/二进制严禁经此通道传输，须走 SharedMemoryLease。
/// </summary>
public static class NamedPipeIpcChannel
{
    public const int MaxControlMessageBytes = 64 * 1024;

    public static string BuildPipeName(string engineName, int hostPid) =>
        $"OneBoard.{engineName}.{hostPid}";

    public static async Task SendLineAsync(
        PipeStream stream,
        IpcEnvelope envelope,
        CancellationToken cancellationToken = default)
    {
        var json = JsonSerializer.Serialize(envelope);
        var bytes = Encoding.UTF8.GetBytes(json + "\n");
        if (bytes.Length > MaxControlMessageBytes)
        {
            throw new InvalidOperationException(
                $"IPC control message ({bytes.Length} bytes) exceeds {MaxControlMessageBytes} bytes limit; use SharedMemoryLease for large payloads.");
        }

        await stream.WriteAsync(bytes, cancellationToken);
        await stream.FlushAsync(cancellationToken);
    }

    public static async Task<IpcEnvelope?> ReadLineAsync(
        PipeStream stream,
        CancellationToken cancellationToken = default)
    {
        using var reader = new StreamReader(stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: false, bufferSize: 4096, leaveOpen: true);
        var line = await reader.ReadLineAsync(cancellationToken);
        if (string.IsNullOrWhiteSpace(line))
        {
            return null;
        }

        return JsonSerializer.Deserialize<IpcEnvelope>(line);
    }
}

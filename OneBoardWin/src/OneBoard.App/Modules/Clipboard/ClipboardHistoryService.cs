using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Windows.Interop;
using OneBoard.Data.Database;
using OneBoard.Data.Search;
using OneBoard.Data.Storage;
using OneBoard.NativeBridge;
using OneBoard.Runtime.EventBus;

namespace OneBoard.App.Modules.Clipboard;

public sealed record ClipboardItemRecord(
    string Id,
    string Kind,
    long Fingerprint,
    string PreviewText,
    string? BlobSha256,
    long ByteSize,
    string? SourceApp,
    bool Pinned,
    long CreatedAtMs,
    long UpdatedAtMs);

/// <summary>
/// 剪贴板历史核心服务（`hot` 级轻量监听）：
/// - Win32 `AddClipboardFormatListener` 事件驱动（0 轮询、0 定时器唤醒）；
/// - CRLF/LF 归一化去重指纹（优先经 CoreRust FFI 计算，单测无 DLL 时自动回退至同源 FNV/SHA256）；
/// - 超过 256 KB 的文本或二进制自动落盘 BlobStorage，仅在 SQLite 保留摘要与 SHA-256 句柄；
/// - 写入统一 SQLite WAL 与 FTS5，触发 `ClipboardChanged` 领域事件。
/// </summary>
public sealed class ClipboardHistoryService : IDisposable
{
    private const int WmClipboardUpdate = 0x031D;
    private const int PreviewMaxChars = 512;

    private readonly SqliteConnectionManager _db;
    private readonly BlobStorage _blobs;
    private readonly FullTextSearchService _search;
    private readonly DomainEventBus _eventBus;
    private HwndSource? _listenerWindow;
    private bool _disposed;

    public ClipboardHistoryService(
        SqliteConnectionManager db,
        BlobStorage blobs,
        FullTextSearchService search,
        DomainEventBus eventBus)
    {
        _db = db;
        _blobs = blobs;
        _search = search;
        _eventBus = eventBus;
    }

    /// <summary>启动 Win32 事件驱动剪贴板监听（需在 WPF UI 线程调用）。</summary>
    public bool StartSystemListener(Func<string?> readCurrentClipboardText)
    {
        if (!OperatingSystem.IsWindows() || _listenerWindow is not null)
        {
            return false;
        }

        var parameters = new HwndSourceParameters("OneBoard.ClipboardListener")
        {
            Width = 0,
            Height = 0,
            WindowStyle = 0
        };
        _listenerWindow = new HwndSource(parameters);
        _listenerWindow.AddHook((nint hwnd, int msg, nint wParam, nint lParam, ref bool handled) =>
        {
            if (msg == WmClipboardUpdate)
            {
                var text = readCurrentClipboardText();
                if (!string.IsNullOrEmpty(text))
                {
                    _ = RecordTextAsync(text, sourceApp: null);
                }
            }

            return nint.Zero;
        });

        return AddClipboardFormatListener(_listenerWindow.Handle);
    }

    public async Task<ClipboardItemRecord> RecordTextAsync(
        string text,
        string? sourceApp = null,
        CancellationToken cancellationToken = default)
    {
        var normalized = NormalizeLineEndings(text);
        var utf8Bytes = Encoding.UTF8.GetBytes(normalized);
        var fingerprint = unchecked((long)ComputeFingerprint(utf8Bytes));
        var nowMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();

        string? blobSha = null;
        string preview = normalized.Length > PreviewMaxChars
            ? normalized[..PreviewMaxChars]
            : normalized;

        if (BlobStorage.ShouldOffloadToBlob(utf8Bytes.Length))
        {
            var desc = await _blobs.PutAsync(utf8Bytes, cancellationToken);
            blobSha = desc.Sha256;
        }

        string itemId = Guid.NewGuid().ToString("N");
        long createdAtMs = nowMs;

        await _db.ExecuteWriteAsync(async (conn, tx, ct) =>
        {
            await using (var find = conn.CreateCommand())
            {
                find.Transaction = tx;
                find.CommandText = "SELECT id, created_at_ms FROM clipboard_items WHERE fingerprint = $fp LIMIT 1;";
                find.Parameters.AddWithValue("$fp", fingerprint);
                await using var reader = await find.ExecuteReaderAsync(ct);
                if (await reader.ReadAsync(ct))
                {
                    itemId = reader.GetString(0);
                    createdAtMs = reader.GetInt64(1);
                }
            }

            await using (var upsert = conn.CreateCommand())
            {
                upsert.Transaction = tx;
                upsert.CommandText = """
                    INSERT INTO clipboard_items(
                        id, kind, fingerprint, preview_text, blob_sha256, byte_size, source_app, pinned, created_at_ms, updated_at_ms)
                    VALUES (
                        $id, 'text', $fp, $preview, $blob, $size, $app, 0, $created, $updated)
                    ON CONFLICT(id) DO UPDATE SET
                        preview_text = excluded.preview_text,
                        blob_sha256 = excluded.blob_sha256,
                        byte_size = excluded.byte_size,
                        source_app = COALESCE(excluded.source_app, clipboard_items.source_app),
                        updated_at_ms = excluded.updated_at_ms;
                    """;
                upsert.Parameters.AddWithValue("$id", itemId);
                upsert.Parameters.AddWithValue("$fp", fingerprint);
                upsert.Parameters.AddWithValue("$preview", preview);
                upsert.Parameters.AddWithValue("$blob", (object?)blobSha ?? DBNull.Value);
                upsert.Parameters.AddWithValue("$size", utf8Bytes.Length);
                upsert.Parameters.AddWithValue("$app", (object?)sourceApp ?? DBNull.Value);
                upsert.Parameters.AddWithValue("$created", createdAtMs);
                upsert.Parameters.AddWithValue("$updated", nowMs);
                await upsert.ExecuteNonQueryAsync(ct);
            }
        }, cancellationToken);

        await _search.UpsertDocumentAsync(itemId, preview, sourceApp, cancellationToken);

        _eventBus.Publish(new DomainEvent(
            DomainEventKind.ClipboardChanged,
            "com.oneboard.plugin.clipboard",
            DateTimeOffset.UtcNow,
            new Dictionary<string, string>
            {
                ["itemId"] = itemId,
                ["byteSize"] = utf8Bytes.Length.ToString()
            }));

        return new ClipboardItemRecord(
            itemId,
            "text",
            fingerprint,
            preview,
            blobSha,
            utf8Bytes.Length,
            sourceApp,
            false,
            createdAtMs,
            nowMs);
    }

    public async Task<IReadOnlyList<ClipboardItemRecord>> GetRecentAsync(
        int limit = 50,
        CancellationToken cancellationToken = default)
    {
        var bounded = Math.Clamp(limit, 1, 200);
        return await _db.ExecuteReadAsync<IReadOnlyList<ClipboardItemRecord>>(async (conn, ct) =>
        {
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = """
                SELECT id, kind, fingerprint, preview_text, blob_sha256, byte_size, source_app, pinned, created_at_ms, updated_at_ms
                FROM clipboard_items
                ORDER BY pinned DESC, updated_at_ms DESC
                LIMIT $limit;
                """;
            cmd.Parameters.AddWithValue("$limit", bounded);

            var list = new List<ClipboardItemRecord>();
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct))
            {
                list.Add(new ClipboardItemRecord(
                    reader.GetString(0),
                    reader.GetString(1),
                    reader.GetInt64(2),
                    reader.GetString(3),
                    reader.IsDBNull(4) ? null : reader.GetString(4),
                    reader.GetInt64(5),
                    reader.IsDBNull(6) ? null : reader.GetString(6),
                    reader.GetInt32(7) != 0,
                    reader.GetInt64(8),
                    reader.GetInt64(9)));
            }

            return list;
        }, cancellationToken);
    }

    public Task<IReadOnlyList<FtsSearchHit>> SearchAsync(string query, int limit = 30, CancellationToken ct = default) =>
        _search.SearchAsync(query, limit, ct);

    public async Task<string?> ResolveFullTextAsync(ClipboardItemRecord record, CancellationToken ct = default)
    {
        if (string.IsNullOrEmpty(record.BlobSha256))
        {
            return record.PreviewText;
        }

        var bytes = await _blobs.GetAsync(record.BlobSha256, ct);
        return bytes is null ? record.PreviewText : Encoding.UTF8.GetString(bytes);
    }

    public static string NormalizeLineEndings(string input) =>
        input.Replace("\r\n", "\n").Replace('\r', '\n');

    public static ulong ComputeFingerprint(ReadOnlySpan<byte> utf8Bytes)
    {
        try
        {
            return CoreRustClient.HashBytes(utf8Bytes);
        }
        catch (DllNotFoundException)
        {
            // 测试环境未携带原生 DLL 时的确定性回退
            var hash = SHA256.HashData(utf8Bytes);
            return BitConverter.ToUInt64(hash, 0);
        }
    }

    public void Dispose()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;
        if (_listenerWindow is not null)
        {
            RemoveClipboardFormatListener(_listenerWindow.Handle);
            _listenerWindow.Dispose();
            _listenerWindow = null;
        }
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool AddClipboardFormatListener(nint hwnd);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool RemoveClipboardFormatListener(nint hwnd);
}

using Microsoft.Data.Sqlite;

namespace OneBoard.Data.Database;

/// <summary>
/// 统一 SQLite WAL 单写队列 + 并发只读连接管理器。
/// 强制落实施工基线：WAL 模式、NORMAL 同步、5000ms busy_timeout、16MB 页缓存硬上限、MEMORY 临时表。
/// </summary>
public sealed class SqliteConnectionManager : IAsyncDisposable
{
    public static readonly IReadOnlyList<string> MandatoryPragmas =
    [
        "PRAGMA journal_mode = WAL;",
        "PRAGMA synchronous = NORMAL;",
        "PRAGMA busy_timeout = 5000;",
        "PRAGMA cache_size = -16384;",
        "PRAGMA temp_store = MEMORY;"
    ];

    private readonly string _connectionString;
    private readonly SemaphoreSlim _writeGate = new(1, 1);
    private SqliteConnection? _writeConnection;
    private bool _disposed;

    public string DatabasePath { get; }

    public SqliteConnectionManager(string databasePath)
    {
        if (string.IsNullOrWhiteSpace(databasePath))
        {
            throw new ArgumentException("Database path cannot be empty.", nameof(databasePath));
        }

        DatabasePath = Path.GetFullPath(databasePath);
        var dir = Path.GetDirectoryName(DatabasePath);
        if (!string.IsNullOrEmpty(dir))
        {
            Directory.CreateDirectory(dir);
        }

        var builder = new SqliteConnectionStringBuilder
        {
            DataSource = DatabasePath,
            Mode = SqliteOpenMode.ReadWriteCreate,
            Cache = SqliteCacheMode.Shared,
            Pooling = true
        };
        _connectionString = builder.ToString();
    }

    public async Task InitializeAsync(CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        await _writeGate.WaitAsync(cancellationToken);
        try
        {
            var conn = await EnsureWriteConnectionAsync(cancellationToken);
            foreach (var pragma in MandatoryPragmas)
            {
                await using var cmd = conn.CreateCommand();
                cmd.CommandText = pragma;
                await cmd.ExecuteNonQueryAsync(cancellationToken);
            }
        }
        finally
        {
            _writeGate.Release();
        }
    }

    /// <summary>通过宿主持有的单写串行队列执行事务写入，彻底杜绝多线程 SQLITE_BUSY 锁冲突。</summary>
    public async Task ExecuteWriteAsync(
        Func<SqliteConnection, SqliteTransaction, CancellationToken, Task> action,
        CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        await _writeGate.WaitAsync(cancellationToken);
        try
        {
            var conn = await EnsureWriteConnectionAsync(cancellationToken);
            await using var tx = (SqliteTransaction)await conn.BeginTransactionAsync(cancellationToken);
            try
            {
                await action(conn, tx, cancellationToken);
                await tx.CommitAsync(cancellationToken);
            }
            catch
            {
                await tx.RollbackAsync(CancellationToken.None);
                throw;
            }
        }
        finally
        {
            _writeGate.Release();
        }
    }

    /// <summary>只读并发查询（WAL 模式下不阻塞写入）。</summary>
    public async Task<T> ExecuteReadAsync<T>(
        Func<SqliteConnection, CancellationToken, Task<T>> query,
        CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        await using var conn = new SqliteConnection(_connectionString);
        await conn.OpenAsync(cancellationToken);
        await using (var pragma = conn.CreateCommand())
        {
            pragma.CommandText = "PRAGMA busy_timeout = 5000; PRAGMA cache_size = -16384;";
            await pragma.ExecuteNonQueryAsync(cancellationToken);
        }

        return await query(conn, cancellationToken);
    }

    /// <summary>内存压力事件触发时收紧 SQLite 页缓存并执行一次低开销 WAL checkpoint。</summary>
    public async Task TrimPageCacheAsync(CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        await _writeGate.WaitAsync(cancellationToken);
        try
        {
            var conn = await EnsureWriteConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "PRAGMA shrink_memory; PRAGMA wal_checkpoint(PASSIVE);";
            await cmd.ExecuteNonQueryAsync(cancellationToken);
        }
        finally
        {
            _writeGate.Release();
        }
    }

    private async Task<SqliteConnection> EnsureWriteConnectionAsync(CancellationToken cancellationToken)
    {
        if (_writeConnection is { State: System.Data.ConnectionState.Open })
        {
            return _writeConnection;
        }

        _writeConnection = new SqliteConnection(_connectionString);
        await _writeConnection.OpenAsync(cancellationToken);
        return _writeConnection;
    }

    public async ValueTask DisposeAsync()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;
        if (_writeConnection is not null)
        {
            await _writeConnection.DisposeAsync();
            _writeConnection = null;
        }

        _writeGate.Dispose();
    }
}

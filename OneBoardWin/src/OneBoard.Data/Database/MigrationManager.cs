namespace OneBoard.Data.Database;

public sealed record SchemaMigration(int Version, string Name, string Sql);

/// <summary>版本化幂等迁移执行器（与 CoreRust oneboard-data-core 表结构基线对齐）。</summary>
public static class MigrationManager
{
    public static readonly IReadOnlyList<SchemaMigration> CoreMigrations =
    [
        new(
            1,
            "create_clipboard_and_fts5",
            """
            CREATE TABLE IF NOT EXISTS clipboard_items (
                id TEXT PRIMARY KEY,
                kind TEXT NOT NULL,
                fingerprint INTEGER NOT NULL,
                preview_text TEXT NOT NULL,
                blob_sha256 TEXT,
                byte_size INTEGER NOT NULL,
                source_app TEXT,
                pinned INTEGER NOT NULL DEFAULT 0,
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_clipboard_fingerprint ON clipboard_items(fingerprint);
            CREATE INDEX IF NOT EXISTS idx_clipboard_updated_at ON clipboard_items(updated_at_ms DESC);
            CREATE VIRTUAL TABLE IF NOT EXISTS clipboard_fts USING fts5(
                id UNINDEXED,
                preview_text,
                source_app
            );
            """),
        new(
            2,
            "create_blob_and_sync_state",
            """
            CREATE TABLE IF NOT EXISTS blob_objects (
                sha256 TEXT PRIMARY KEY,
                byte_size INTEGER NOT NULL,
                ref_count INTEGER NOT NULL DEFAULT 1,
                created_at_ms INTEGER NOT NULL
            );
            CREATE TABLE IF NOT EXISTS sync_state (
                item_key TEXT PRIMARY KEY,
                etag TEXT,
                content_sha256 TEXT NOT NULL,
                modified_at_ms INTEGER NOT NULL,
                deleted INTEGER NOT NULL DEFAULT 0
            );
            """)
    ];

    public static async Task ApplyCoreMigrationsAsync(
        SqliteConnectionManager manager,
        CancellationToken cancellationToken = default)
    {
        await manager.InitializeAsync(cancellationToken);

        await manager.ExecuteWriteAsync(async (conn, tx, ct) =>
        {
            await using (var createMeta = conn.CreateCommand())
            {
                createMeta.Transaction = tx;
                createMeta.CommandText = """
                    CREATE TABLE IF NOT EXISTS schema_migrations (
                        version INTEGER PRIMARY KEY,
                        name TEXT NOT NULL,
                        applied_at_ms INTEGER NOT NULL
                    );
                    """;
                await createMeta.ExecuteNonQueryAsync(ct);
            }

            var applied = new HashSet<int>();
            await using (var readCmd = conn.CreateCommand())
            {
                readCmd.Transaction = tx;
                readCmd.CommandText = "SELECT version FROM schema_migrations;";
                await using var reader = await readCmd.ExecuteReaderAsync(ct);
                while (await reader.ReadAsync(ct))
                {
                    applied.Add(reader.GetInt32(0));
                }
            }

            foreach (var migration in CoreMigrations.OrderBy(m => m.Version))
            {
                if (applied.Contains(migration.Version))
                {
                    continue;
                }

                await using (var exec = conn.CreateCommand())
                {
                    exec.Transaction = tx;
                    exec.CommandText = migration.Sql;
                    await exec.ExecuteNonQueryAsync(ct);
                }

                await using (var mark = conn.CreateCommand())
                {
                    mark.Transaction = tx;
                    mark.CommandText = """
                        INSERT INTO schema_migrations(version, name, applied_at_ms)
                        VALUES ($version, $name, $appliedAt);
                        """;
                    mark.Parameters.AddWithValue("$version", migration.Version);
                    mark.Parameters.AddWithValue("$name", migration.Name);
                    mark.Parameters.AddWithValue("$appliedAt", DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
                    await mark.ExecuteNonQueryAsync(ct);
                }
            }
        }, cancellationToken);
    }
}

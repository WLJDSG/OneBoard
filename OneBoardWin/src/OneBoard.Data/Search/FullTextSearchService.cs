using OneBoard.Data.Database;

namespace OneBoard.Data.Search;

public sealed record FtsSearchHit(string Id, string PreviewText, string? SourceApp);

/// <summary>基于统一 SQLite FTS5 的增量索引与毫秒级检索服务。</summary>
public sealed class FullTextSearchService
{
    private readonly SqliteConnectionManager _db;

    public FullTextSearchService(SqliteConnectionManager db)
    {
        _db = db;
    }

    public async Task UpsertDocumentAsync(
        string id,
        string previewText,
        string? sourceApp = null,
        CancellationToken cancellationToken = default)
    {
        await _db.ExecuteWriteAsync(async (conn, tx, ct) =>
        {
            await using (var del = conn.CreateCommand())
            {
                del.Transaction = tx;
                del.CommandText = "DELETE FROM clipboard_fts WHERE id = $id;";
                del.Parameters.AddWithValue("$id", id);
                await del.ExecuteNonQueryAsync(ct);
            }

            await using (var ins = conn.CreateCommand())
            {
                ins.Transaction = tx;
                ins.CommandText = """
                    INSERT INTO clipboard_fts(id, preview_text, source_app)
                    VALUES ($id, $preview, $app);
                    """;
                ins.Parameters.AddWithValue("$id", id);
                ins.Parameters.AddWithValue("$preview", previewText);
                ins.Parameters.AddWithValue("$app", (object?)sourceApp ?? DBNull.Value);
                await ins.ExecuteNonQueryAsync(ct);
            }
        }, cancellationToken);
    }

    public async Task<IReadOnlyList<FtsSearchHit>> SearchAsync(
        string query,
        int limit = 50,
        CancellationToken cancellationToken = default)
    {
        var trimmed = query.Trim();
        if (string.IsNullOrEmpty(trimmed))
        {
            return Array.Empty<FtsSearchHit>();
        }

        var boundedLimit = Math.Clamp(limit, 1, 200);
        return await _db.ExecuteReadAsync<IReadOnlyList<FtsSearchHit>>(async (conn, ct) =>
        {
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = """
                SELECT id, preview_text, source_app
                FROM clipboard_fts
                WHERE clipboard_fts MATCH $q
                ORDER BY bm25(clipboard_fts)
                LIMIT $limit;
                """;
            cmd.Parameters.AddWithValue("$q", EscapeFtsQuery(trimmed));
            cmd.Parameters.AddWithValue("$limit", boundedLimit);

            var hits = new List<FtsSearchHit>();
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct))
            {
                hits.Add(new FtsSearchHit(
                    reader.GetString(0),
                    reader.GetString(1),
                    reader.IsDBNull(2) ? null : reader.GetString(2)));
            }

            return hits;
        }, cancellationToken);
    }

    private static string EscapeFtsQuery(string raw)
    {
        var escaped = raw.Replace("\"", "\"\"");
        return $"\"{escaped}\"";
    }
}

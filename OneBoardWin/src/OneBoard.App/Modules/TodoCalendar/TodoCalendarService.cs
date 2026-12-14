using System.Globalization;
using OneBoard.Data.Database;

namespace OneBoard.App.Modules.TodoCalendar;

public sealed record TodoItemRecord(
    string Id,
    string Title,
    bool Completed,
    DateTimeOffset? DueAtUtc,
    DateTimeOffset CreatedAtUtc);

public sealed record IcsCalendarEvent(
    string Summary,
    DateTimeOffset StartUtc);

/// <summary>
/// 待办与日历本地服务（`lazy` 级）：
/// - 严格遵守裁剪决议：Windows 端**不做 Apple 提醒事项 / Apple 日历 / iCloud 同步**；
/// - 基于统一 SQLite 本地持久化 + 农历日期计算 + 倒数日 + ICS 订阅解析。
/// </summary>
public sealed class TodoCalendarService
{
    private readonly SqliteConnectionManager _db;
    private readonly ChineseLunisolarCalendar _lunarCalendar = new();

    public bool SupportsAppleIcloudSync => false;

    public TodoCalendarService(SqliteConnectionManager db)
    {
        _db = db;
    }

    public async Task InitializeSchemaAsync(CancellationToken cancellationToken = default)
    {
        await _db.ExecuteWriteAsync(async (conn, tx, ct) =>
        {
            await using var cmd = conn.CreateCommand();
            cmd.Transaction = tx;
            cmd.CommandText = """
                CREATE TABLE IF NOT EXISTS todo_items (
                    id TEXT PRIMARY KEY,
                    title TEXT NOT NULL,
                    completed INTEGER NOT NULL DEFAULT 0,
                    due_at_ms INTEGER,
                    created_at_ms INTEGER NOT NULL
                );
                """;
            await cmd.ExecuteNonQueryAsync(ct);
        }, cancellationToken);
    }

    public async Task<TodoItemRecord> AddTodoAsync(
        string title,
        DateTimeOffset? dueAtUtc = null,
        CancellationToken cancellationToken = default)
    {
        var id = Guid.NewGuid().ToString("N");
        var created = DateTimeOffset.UtcNow;

        await _db.ExecuteWriteAsync(async (conn, tx, ct) =>
        {
            await using var cmd = conn.CreateCommand();
            cmd.Transaction = tx;
            cmd.CommandText = """
                INSERT INTO todo_items(id, title, completed, due_at_ms, created_at_ms)
                VALUES ($id, $title, 0, $due, $created);
                """;
            cmd.Parameters.AddWithValue("$id", id);
            cmd.Parameters.AddWithValue("$title", title.Trim());
            cmd.Parameters.AddWithValue("$due", dueAtUtc.HasValue ? dueAtUtc.Value.ToUnixTimeMilliseconds() : DBNull.Value);
            cmd.Parameters.AddWithValue("$created", created.ToUnixTimeMilliseconds());
            await cmd.ExecuteNonQueryAsync(ct);
        }, cancellationToken);

        return new TodoItemRecord(id, title.Trim(), false, dueAtUtc, created);
    }

    public async Task<IReadOnlyList<TodoItemRecord>> ListTodosAsync(CancellationToken cancellationToken = default)
    {
        return await _db.ExecuteReadAsync<IReadOnlyList<TodoItemRecord>>(async (conn, ct) =>
        {
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = """
                SELECT id, title, completed, due_at_ms, created_at_ms
                FROM todo_items
                ORDER BY completed ASC, created_at_ms DESC
                LIMIT 200;
                """;
            var list = new List<TodoItemRecord>();
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct))
            {
                list.Add(new TodoItemRecord(
                    reader.GetString(0),
                    reader.GetString(1),
                    reader.GetInt32(2) != 0,
                    reader.IsDBNull(3) ? null : DateTimeOffset.FromUnixTimeMilliseconds(reader.GetInt64(3)),
                    DateTimeOffset.FromUnixTimeMilliseconds(reader.GetInt64(4))));
            }

            return list;
        }, cancellationToken);
    }

    public (int LunarYear, int LunarMonth, int LunarDay) GetLunarDate(DateTime date)
    {
        var year = _lunarCalendar.GetYear(date);
        var month = _lunarCalendar.GetMonth(date);
        var leapMonth = _lunarCalendar.GetLeapMonth(year);
        if (leapMonth > 0 && month >= leapMonth)
        {
            month--;
        }

        var day = _lunarCalendar.GetDayOfMonth(date);
        return (year, month, day);
    }

    public static int DaysUntil(DateOnly targetDate, DateOnly fromDate) =>
        targetDate.DayNumber - fromDate.DayNumber;

    public static IReadOnlyList<IcsCalendarEvent> ParseIcsEvents(string icsContent)
    {
        var events = new List<IcsCalendarEvent>();
        string? summary = null;
        DateTimeOffset? start = null;
        bool inEvent = false;

        foreach (var rawLine in icsContent.Replace("\r\n", "\n").Split('\n'))
        {
            var line = rawLine.Trim();
            if (line.Equals("BEGIN:VEVENT", StringComparison.OrdinalIgnoreCase))
            {
                inEvent = true;
                summary = null;
                start = null;
            }
            else if (line.Equals("END:VEVENT", StringComparison.OrdinalIgnoreCase))
            {
                if (inEvent && !string.IsNullOrWhiteSpace(summary) && start.HasValue)
                {
                    events.Add(new IcsCalendarEvent(summary, start.Value));
                }

                inEvent = false;
            }
            else if (inEvent && line.StartsWith("SUMMARY:", StringComparison.OrdinalIgnoreCase))
            {
                summary = line["SUMMARY:".Length..].Trim();
            }
            else if (inEvent && line.StartsWith("DTSTART", StringComparison.OrdinalIgnoreCase))
            {
                var colon = line.IndexOf(':');
                if (colon > 0)
                {
                    var val = line[(colon + 1)..].Trim();
                    if (DateTimeOffset.TryParseExact(
                        val,
                        ["yyyyMMdd'T'HHmmss'Z'", "yyyyMMdd"],
                        CultureInfo.InvariantCulture,
                        DateTimeStyles.AssumeUniversal,
                        out var parsed))
                    {
                        start = parsed;
                    }
                }
            }
        }

        return events;
    }
}

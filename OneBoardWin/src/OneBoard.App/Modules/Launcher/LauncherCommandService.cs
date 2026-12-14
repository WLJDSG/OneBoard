using System.Collections.Concurrent;
using OneBoard.NativeBridge;

namespace OneBoard.App.Modules.Launcher;

public sealed record LauncherCommand(
    string Id,
    string Title,
    string Subtitle,
    string Keywords,
    string Category);

public sealed record LauncherSearchResult(LauncherCommand Command, int Score);

/// <summary>
/// 全局居中命令面板核心服务（`hot` 级）：
/// 严格遵守功能裁剪冻结决议——Windows 端**仅保留居中命令面板**，不做全屏启动台与四指捏合手势。
/// </summary>
public sealed class LauncherCommandService
{
    private readonly ConcurrentDictionary<string, LauncherCommand> _commands = new(StringComparer.Ordinal);
    private readonly ConcurrentDictionary<string, Action> _handlers = new(StringComparer.Ordinal);

    public bool SupportsFullscreenLaunchpad => false;

    public void RegisterCommand(LauncherCommand command, Action? handler = null)
    {
        _commands[command.Id] = command;
        if (handler is not null)
        {
            _handlers[command.Id] = handler;
        }
    }

    public void BindHandler(string commandId, Action handler)
    {
        ArgumentNullException.ThrowIfNull(handler);
        _handlers[commandId] = handler;
    }

    public bool Execute(string commandId)
    {
        if (_handlers.TryGetValue(commandId, out var handler))
        {
            handler();
            return true;
        }

        return false;
    }

    public IReadOnlyList<LauncherSearchResult> Query(string query, int limit = 12)
    {
        var bounded = Math.Clamp(limit, 1, 50);
        var trimmed = query.Trim();
        if (string.IsNullOrEmpty(trimmed))
        {
            return _commands.Values
                .OrderBy(c => c.Category, StringComparer.Ordinal)
                .ThenBy(c => c.Title, StringComparer.Ordinal)
                .Take(bounded)
                .Select(c => new LauncherSearchResult(c, 1))
                .ToArray();
        }

        var scored = new List<LauncherSearchResult>();
        foreach (var cmd in _commands.Values)
        {
            var titleScore = ScoreText(trimmed, cmd.Title);
            var keywordScore = ScoreText(trimmed, cmd.Keywords);
            var subtitleScore = ScoreText(trimmed, cmd.Subtitle) / 2;
            var best = Math.Max(titleScore, Math.Max(keywordScore, subtitleScore));
            if (best > 0)
            {
                scored.Add(new LauncherSearchResult(cmd, best));
            }
        }

        return scored
            .OrderByDescending(r => r.Score)
            .ThenBy(r => r.Command.Title, StringComparer.Ordinal)
            .Take(bounded)
            .ToArray();
    }

    public static int ScoreText(string query, string candidate)
    {
        try
        {
            return CoreRustClient.ScoreSearch(query, candidate);
        }
        catch (DllNotFoundException)
        {
            return FallbackScore(query, candidate);
        }
    }

    private static int FallbackScore(string query, string candidate)
    {
        var q = query.Trim().ToLowerInvariant();
        var c = candidate.Trim().ToLowerInvariant();
        if (q.Length == 0 || c.Length == 0) return 0;
        if (c == q) return 1000;
        if (c.StartsWith(q, StringComparison.Ordinal)) return 800;
        if (c.Contains(q, StringComparison.Ordinal)) return 600;

        int qi = 0;
        for (int ci = 0; ci < c.Length && qi < q.Length; ci++)
        {
            if (c[ci] == q[qi]) qi++;
        }

        return qi == q.Length ? 300 : 0;
    }
}

using System.Text.RegularExpressions;

namespace OneBoard.PluginSDK;

public sealed record ManifestValidationResult(bool IsValid, string? ErrorMessage)
{
    public static ManifestValidationResult Ok() => new(true, null);
    public static ManifestValidationResult Fail(string message) => new(false, message);
}

/// <summary>v2 插件清单静态校验器：阻断非法 ID、路径穿越、越界 API 版本与无界资源预算。</summary>
public static partial class PluginManifestValidator
{
    [GeneratedRegex(@"^[a-z0-9]+(\.[a-z0-9-]+){2,}$", RegexOptions.Compiled)]
    private static partial Regex PluginIdRegex();

    public static ManifestValidationResult Validate(PluginManifestV2 manifest, string? currentHostVersion = null)
    {
        if (!PluginIdRegex().IsMatch(manifest.Id.Trim()))
        {
            return ManifestValidationResult.Fail($"Invalid plugin ID: {manifest.Id}");
        }

        if (string.IsNullOrWhiteSpace(manifest.Name))
        {
            return ManifestValidationResult.Fail("Required manifest field is empty: name");
        }

        if (string.IsNullOrWhiteSpace(manifest.Version))
        {
            return ManifestValidationResult.Fail("Required manifest field is empty: version");
        }

        if (manifest.PluginApiVersion is > PluginManifestV2.CurrentPluginApiVersion)
        {
            return ManifestValidationResult.Fail(
                $"Plugin requires API v{manifest.PluginApiVersion} (host supports up to v{PluginManifestV2.CurrentPluginApiVersion})");
        }

        if (!string.IsNullOrWhiteSpace(manifest.MinHostVersion)
            && !string.IsNullOrWhiteSpace(currentHostVersion)
            && CompareSemVer(currentHostVersion, manifest.MinHostVersion) < 0)
        {
            return ManifestValidationResult.Fail(
                $"Plugin requires OneBoard >= {manifest.MinHostVersion} (current: {currentHostVersion})");
        }

        var hasPlatformEntry = manifest.Platforms is { MacOS: not null } or { Windows: not null };
        if (manifest.Entry is not null)
        {
            if (!IsSafeRelativePath(manifest.Entry))
            {
                return ManifestValidationResult.Fail($"Unsafe entry path: {manifest.Entry}");
            }
        }
        else if (!hasPlatformEntry)
        {
            return ManifestValidationResult.Fail("Manifest must specify entry or platforms.{macos,windows}");
        }

        if (manifest.Platforms?.MacOS is { } mac && !IsSafeRelativePath(mac.Entry))
        {
            return ManifestValidationResult.Fail($"Unsafe macOS entry path: {mac.Entry}");
        }

        if (manifest.Platforms?.Windows is { } win && !IsSafeRelativePath(win.Entry))
        {
            return ManifestValidationResult.Fail($"Unsafe Windows entry path: {win.Entry}");
        }

        if (!string.IsNullOrWhiteSpace(manifest.HelperEntry) && !IsSafeRelativePath(manifest.HelperEntry))
        {
            return ManifestValidationResult.Fail($"Unsafe helperEntry path: {manifest.HelperEntry}");
        }

        if (manifest.DataSubdirectories is not null)
        {
            foreach (var dir in manifest.DataSubdirectories)
            {
                if (!IsSafeRelativePath(dir))
                {
                    return ManifestValidationResult.Fail($"Unsafe dataSubdirectories path: {dir}");
                }
            }
        }

        if (manifest.ResourceBudget is { } budget
            && (budget.MaxMemoryMb <= 0 || budget.IdleTimeoutSec <= 0 || budget.MaxConcurrentTasks <= 0))
        {
            return ManifestValidationResult.Fail(
                "ResourceBudget fields must all be > 0 (unbounded budgets are forbidden)");
        }

        return ManifestValidationResult.Ok();
    }

    public static bool IsSafeRelativePath(string path)
    {
        var trimmed = path.Trim();
        if (string.IsNullOrEmpty(trimmed))
        {
            return false;
        }

        if (trimmed.StartsWith('/') || trimmed.StartsWith('~') || trimmed.Contains('\\'))
        {
            return false;
        }

        foreach (var part in trimmed.Split('/'))
        {
            if (part is "." or "..")
            {
                return false;
            }
        }

        return true;
    }

    public static int CompareSemVer(string lhs, string rhs)
    {
        static int[] Parse(string v) =>
            v.Trim().Split('-', 2)[0]
                .Split('.')
                .Select(s => int.TryParse(s, out var n) ? n : 0)
                .ToArray();

        var a = Parse(lhs);
        var b = Parse(rhs);
        var len = Math.Max(a.Length, b.Length);
        for (int i = 0; i < len; i++)
        {
            int av = i < a.Length ? a[i] : 0;
            int bv = i < b.Length ? b[i] : 0;
            if (av != bv)
            {
                return av.CompareTo(bv);
            }
        }

        return 0;
    }
}

using System.Net.Http;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace OneBoard.App.Services;

public sealed record WindowsReleaseAsset(
    [property: JsonPropertyName("arch")] string Arch,
    [property: JsonPropertyName("installerUrl")] string InstallerUrl,
    [property: JsonPropertyName("installerSha256")] string InstallerSha256,
    [property: JsonPropertyName("portableZipUrl")] string? PortableZipUrl = null,
    [property: JsonPropertyName("portableZipSha256")] string? PortableZipSha256 = null);

public sealed record WindowsReleaseManifest(
    [property: JsonPropertyName("version")] string Version,
    [property: JsonPropertyName("tag")] string Tag,
    [property: JsonPropertyName("publishedAt")] string PublishedAt,
    [property: JsonPropertyName("notes")] string Notes,
    [property: JsonPropertyName("assets")] IReadOnlyList<WindowsReleaseAsset> Assets);

public sealed record UpdateCheckResult(
    bool HasUpdate,
    string CurrentVersion,
    string LatestVersion,
    WindowsReleaseAsset? MatchingAsset,
    string? ReleaseNotes);

/// <summary>
/// Windows 端自动更新检查服务：读取 `WLJDSG/OneBoard-Releases` 的 `releases-windows.json`
/// （与 macOS `releases.json` 完全隔离，零破坏存量 macOS 更新链路）。
/// </summary>
public sealed class AutoUpdateService
{
    public const string DefaultReleaseOwner = "WLJDSG";
    public const string DefaultReleaseRepo = "OneBoard-Releases";
    public const string DefaultFeedFileName = "releases-windows.json";

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNameCaseInsensitive = true
    };

    private readonly HttpClient _http;
    private readonly Uri _feedUri;

    public AutoUpdateService(HttpClient? httpClient = null, Uri? feedUri = null)
    {
        _http = httpClient ?? new HttpClient { Timeout = TimeSpan.FromSeconds(10) };
        _feedUri = feedUri ?? BuildDefaultFeedUri();
    }

    public static Uri BuildDefaultFeedUri(
        string owner = DefaultReleaseOwner,
        string repo = DefaultReleaseRepo,
        string branch = "main",
        string fileName = DefaultFeedFileName)
    {
        var builder = new UriBuilder
        {
            Scheme = Uri.UriSchemeHttps,
            Host = "raw.githubusercontent.com",
            Path = $"/{owner}/{repo}/{branch}/{fileName}"
        };
        return builder.Uri;
    }

    public async Task<UpdateCheckResult?> CheckForUpdatesAsync(
        string currentVersion,
        string? targetArch = null,
        CancellationToken cancellationToken = default)
    {
        var json = await _http.GetStringAsync(_feedUri, cancellationToken);
        return EvaluateManifestJson(json, currentVersion, targetArch ?? CurrentArchToken());
    }

    public static UpdateCheckResult? EvaluateManifestJson(
        string manifestJson,
        string currentVersion,
        string targetArch)
    {
        var manifest = JsonSerializer.Deserialize<WindowsReleaseManifest>(manifestJson, JsonOptions);
        if (manifest is null || string.IsNullOrWhiteSpace(manifest.Version))
        {
            return null;
        }

        var hasUpdate = CompareSemVer(manifest.Version, currentVersion) > 0;
        var asset = manifest.Assets.FirstOrDefault(
            a => string.Equals(a.Arch, targetArch, StringComparison.OrdinalIgnoreCase));

        return new UpdateCheckResult(
            HasUpdate: hasUpdate && asset is not null,
            CurrentVersion: currentVersion,
            LatestVersion: manifest.Version,
            MatchingAsset: asset,
            ReleaseNotes: manifest.Notes);
    }

    public static string CurrentArchToken() => RuntimeInformation.ProcessArchitecture switch
    {
        Architecture.Arm64 => "arm64",
        _ => "x64"
    };

    public static int CompareSemVer(string left, string right)
    {
        var l = ParseVersionTuple(left);
        var r = ParseVersionTuple(right);
        if (l.Major != r.Major) return l.Major.CompareTo(r.Major);
        if (l.Minor != r.Minor) return l.Minor.CompareTo(r.Minor);
        return l.Patch.CompareTo(r.Patch);
    }

    private static (int Major, int Minor, int Patch) ParseVersionTuple(string raw)
    {
        var clean = raw.Trim().TrimStart('v', 'V');
        var dashIdx = clean.IndexOf('-');
        if (dashIdx >= 0)
        {
            clean = clean[..dashIdx];
        }

        var parts = clean.Split('.');
        int major = parts.Length > 0 && int.TryParse(parts[0], out var m) ? m : 0;
        int minor = parts.Length > 1 && int.TryParse(parts[1], out var n) ? n : 0;
        int patch = parts.Length > 2 && int.TryParse(parts[2], out var p) ? p : 0;
        return (major, minor, patch);
    }
}

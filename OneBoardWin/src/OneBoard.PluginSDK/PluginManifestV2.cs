using System.Text.Json;
using System.Text.Json.Serialization;

namespace OneBoard.PluginSDK;

/// <summary>插件三级按需加载模型。</summary>
[JsonConverter(typeof(JsonStringEnumConverter<PluginTier>))]
public enum PluginTier
{
    Hot = 0,
    Lazy = 1,
    IsolatedProcess = 2
}

/// <summary>插件运行轨道类型（与 macOS OneBoardPluginKind 对齐）。</summary>
[JsonConverter(typeof(JsonStringEnumConverter<PluginKind>))]
public enum PluginKind
{
    Builtin,
    NativeBundle,
    Js,
    Helper,
    Theme
}

/// <summary>插件权限风险等级。</summary>
public enum PermissionRiskLevel
{
    Low = 0,
    Medium = 1,
    High = 2
}

/// <summary>插件声明权限（与 macOS OneBoardPluginPermission 13 项完全对齐）。</summary>
public static class PluginPermissions
{
    public const string ClipboardRead = "clipboard.read";
    public const string ClipboardWrite = "clipboard.write";
    public const string Network = "network";
    public const string FilesystemSelected = "filesystem.selected";
    public const string Shell = "shell";
    public const string Notifications = "notifications";
    public const string LauncherCommands = "launcher.commands";
    public const string Accessibility = "accessibility";
    public const string Pasteboard = "pasteboard";
    public const string ScreenRecording = "screenRecording";
    public const string FullDiskAccess = "fullDiskAccess";
    public const string Automation = "automation";
    public const string LocalNetwork = "localNetwork";

    public static readonly IReadOnlySet<string> AllKnown = new HashSet<string>(StringComparer.Ordinal)
    {
        ClipboardRead, ClipboardWrite, Network, FilesystemSelected, Shell,
        Notifications, LauncherCommands, Accessibility, Pasteboard,
        ScreenRecording, FullDiskAccess, Automation, LocalNetwork
    };

    public static PermissionRiskLevel GetRiskLevel(string permission) => permission switch
    {
        Notifications or LauncherCommands => PermissionRiskLevel.Low,
        ClipboardRead or ClipboardWrite or Pasteboard or Network or FilesystemSelected or LocalNetwork =>
            PermissionRiskLevel.Medium,
        Shell or Accessibility or ScreenRecording or FullDiskAccess or Automation =>
            PermissionRiskLevel.High,
        _ => PermissionRiskLevel.High
    };

    public static bool RequiresIsolationForUntrusted(string permission) => permission is
        Shell or FullDiskAccess or Automation;
}

/// <summary>前向兼容权限数组反序列化器：忽略未知权限项，避免新版本字段导致旧宿主解码失败。</summary>
public sealed class LossyPermissionListConverter : JsonConverter<IReadOnlyList<string>>
{
    public override IReadOnlyList<string> Read(
        ref Utf8JsonReader reader,
        Type typeToConvert,
        JsonSerializerOptions options)
    {
        if (reader.TokenType != JsonTokenType.StartArray)
        {
            reader.Skip();
            return Array.Empty<string>();
        }

        var list = new List<string>();
        while (reader.Read() && reader.TokenType != JsonTokenType.EndArray)
        {
            if (reader.TokenType == JsonTokenType.String)
            {
                var value = reader.GetString();
                if (!string.IsNullOrEmpty(value) && PluginPermissions.AllKnown.Contains(value))
                {
                    list.Add(value);
                }
            }
            else
            {
                reader.Skip();
            }
        }

        return list;
    }

    public override void Write(Utf8JsonWriter writer, IReadOnlyList<string> value, JsonSerializerOptions options)
    {
        writer.WriteStartArray();
        foreach (var item in value)
        {
            writer.WriteStringValue(item);
        }

        writer.WriteEndArray();
    }
}

public sealed record ResourceBudget(
    [property: JsonPropertyName("maxMemoryMB")] int MaxMemoryMb = 64,
    [property: JsonPropertyName("idleTimeoutSec")] int IdleTimeoutSec = 60,
    [property: JsonPropertyName("maxConcurrentTasks")] int MaxConcurrentTasks = 2);

public sealed record PlatformEntry(
    [property: JsonPropertyName("entry")] string Entry,
    [property: JsonPropertyName("minOsVersion")] string? MinOsVersion = null);

public sealed record PlatformEntries(
    [property: JsonPropertyName("macos")] PlatformEntry? MacOS = null,
    [property: JsonPropertyName("windows")] PlatformEntry? Windows = null);

/// <summary>向后兼容的 v2 插件清单结构（支持 macOS 存量清单与跨平台扩展字段）。</summary>
public sealed class PluginManifestV2
{
    public const int CurrentPluginApiVersion = 2;

    [JsonPropertyName("id")]
    public string Id { get; init; } = string.Empty;

    [JsonPropertyName("name")]
    public string Name { get; init; } = string.Empty;

    [JsonPropertyName("version")]
    public string Version { get; init; } = string.Empty;

    [JsonPropertyName("pluginApiVersion")]
    public int? PluginApiVersion { get; init; }

    [JsonPropertyName("minHostVersion")]
    public string? MinHostVersion { get; init; }

    [JsonPropertyName("kind")]
    public PluginKind Kind { get; init; } = PluginKind.Js;

    [JsonPropertyName("entry")]
    public string? Entry { get; init; }

    [JsonPropertyName("helperEntry")]
    public string? HelperEntry { get; init; }

    [JsonPropertyName("tier")]
    public PluginTier Tier { get; init; } = PluginTier.Lazy;

    [JsonPropertyName("resourceBudget")]
    public ResourceBudget? ResourceBudget { get; init; }

    [JsonPropertyName("platforms")]
    public PlatformEntries? Platforms { get; init; }

    [JsonPropertyName("permissions")]
    [JsonConverter(typeof(LossyPermissionListConverter))]
    public IReadOnlyList<string> Permissions { get; init; } = Array.Empty<string>();

    [JsonPropertyName("dataSubdirectories")]
    public IReadOnlyList<string>? DataSubdirectories { get; init; }

    public bool SupportsWindows => Platforms is null || Platforms.Windows is not null;

    public string? ResolveWindowsEntry() => Platforms?.Windows?.Entry ?? Entry;
}

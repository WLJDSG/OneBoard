using System.IO;
using System.IO.Compression;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace OneBoard.App.Modules.ThemeStudio;

public sealed record ThemeTokenSet(
    [property: JsonPropertyName("id")] string Id,
    [property: JsonPropertyName("name")] string Name,
    [property: JsonPropertyName("surfaceHex")] string SurfaceHex,
    [property: JsonPropertyName("accentHex")] string AccentHex,
    [property: JsonPropertyName("borderHex")] string BorderHex,
    [property: JsonPropertyName("panelRadius")] double PanelRadius = 12);

/// <summary>
/// 主题工坊服务（`lazy` 级）：校验跨平台主题 Token 并支持 `.obtheme.zip` 打包与解包。
/// </summary>
public sealed partial class ThemeStudioService
{
    public const string ThemeEntryFileName = "theme.json";

    [GeneratedRegex("^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$")]
    private static partial Regex HexColorRegex();

    public static bool ValidateTokens(ThemeTokenSet tokens, out string? error)
    {
        if (string.IsNullOrWhiteSpace(tokens.Id) || string.IsNullOrWhiteSpace(tokens.Name))
        {
            error = "Theme id and name are required.";
            return false;
        }

        if (!HexColorRegex().IsMatch(tokens.SurfaceHex) ||
            !HexColorRegex().IsMatch(tokens.AccentHex) ||
            !HexColorRegex().IsMatch(tokens.BorderHex))
        {
            error = "Theme colors must be valid #RRGGBB or #AARRGGBB hex codes.";
            return false;
        }

        if (tokens.PanelRadius is < 0 or > 32)
        {
            error = "PanelRadius must be between 0 and 32.";
            return false;
        }

        error = null;
        return true;
    }

    public static void ExportObthemeZip(ThemeTokenSet tokens, string zipFilePath)
    {
        if (!ValidateTokens(tokens, out var error))
        {
            throw new ArgumentException(error, nameof(tokens));
        }

        var dir = Path.GetDirectoryName(Path.GetFullPath(zipFilePath));
        if (!string.IsNullOrEmpty(dir))
        {
            Directory.CreateDirectory(dir);
        }

        if (File.Exists(zipFilePath))
        {
            File.Delete(zipFilePath);
        }

        using var archive = ZipFile.Open(zipFilePath, ZipArchiveMode.Create);
        var entry = archive.CreateEntry(ThemeEntryFileName, CompressionLevel.Optimal);
        using var writer = new StreamWriter(entry.Open());
        writer.Write(JsonSerializer.Serialize(tokens, new JsonSerializerOptions { WriteIndented = true }));
    }

    public static ThemeTokenSet ImportObthemeZip(string zipFilePath)
    {
        using var archive = ZipFile.OpenRead(zipFilePath);
        var entry = archive.GetEntry(ThemeEntryFileName)
            ?? throw new InvalidDataException($"Missing '{ThemeEntryFileName}' inside theme package.");

        using var reader = new StreamReader(entry.Open());
        var tokens = JsonSerializer.Deserialize<ThemeTokenSet>(reader.ReadToEnd())
            ?? throw new InvalidDataException("Invalid theme.json content.");

        if (!ValidateTokens(tokens, out var error))
        {
            throw new InvalidDataException(error);
        }

        return tokens;
    }
}

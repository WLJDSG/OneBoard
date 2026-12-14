using System.Text.Json;
using OneBoard.NativeBridge;

namespace OneBoard.App.Modules.TextTools;

/// <summary>
/// 文本工具箱服务（`lazy` 级）：核心算法统一委托给 `CoreRust`（`oneboard_ffi.dll`），
/// 杜绝在 Windows 端重复维护 JSON/脱敏/Markdown 表格逻辑。
/// </summary>
public sealed class TextToolsService
{
    public string FormatJson(string input, bool compact = false)
    {
        try
        {
            return CoreRustClient.FormatJson(input, compact);
        }
        catch (DllNotFoundException)
        {
            using var doc = JsonDocument.Parse(input);
            return JsonSerializer.Serialize(doc.RootElement, new JsonSerializerOptions
            {
                WriteIndented = !compact
            });
        }
    }

    public string RedactPrivacy(string input, uint maskFlags = CoreRustClient.RedactFlagAll) =>
        CoreRustClient.RedactPrivacyTextJson(input, maskFlags);

    public string ConvertToMarkdownTable(string input) =>
        CoreRustClient.ToMarkdownTable(input);
}

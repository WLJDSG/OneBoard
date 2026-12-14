using System.Windows;
using OneBoard.App.Modules.TextTools;
using OneBoard.DesignSystem.Controls;

namespace OneBoard.App.Views;

public partial class TextToolsWindow : AcrylicFloatingWindow
{
    private readonly TextToolsService _service;

    public TextToolsWindow(TextToolsService service)
    {
        InitializeComponent();
        _service = service;
    }

    private void RunTransform(Func<string, string> transform, string label)
    {
        try
        {
            OutputBox.Text = transform(InputBox.Text);
            StatusText.Text = $"{label} 完成";
        }
        catch (Exception ex)
        {
            StatusText.Text = $"{label} 失败：{ex.Message}";
        }
    }

    private void FormatJson_Click(object sender, RoutedEventArgs e) =>
        RunTransform(s => _service.FormatJson(s, compact: false), "JSON 格式化");

    private void CompactJson_Click(object sender, RoutedEventArgs e) =>
        RunTransform(s => _service.FormatJson(s, compact: true), "JSON 压缩");

    private void Redact_Click(object sender, RoutedEventArgs e) =>
        RunTransform(s => _service.RedactPrivacy(s), "隐私脱敏");

    private void ToMarkdown_Click(object sender, RoutedEventArgs e) =>
        RunTransform(s => _service.ConvertToMarkdownTable(s), "Markdown 表格转换");
}

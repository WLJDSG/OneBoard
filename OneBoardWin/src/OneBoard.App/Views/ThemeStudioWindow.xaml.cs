using System.Windows;
using System.Windows.Media;
using OneBoard.App.Modules.ThemeStudio;
using OneBoard.DesignSystem.Controls;

namespace OneBoard.App.Views;

public partial class ThemeStudioWindow : AcrylicFloatingWindow
{
    public ThemeStudioWindow()
    {
        InitializeComponent();
    }

    private void ApplyTheme_Click(object sender, RoutedEventArgs e)
    {
        var tokens = new ThemeTokenSet(
            Id: "live-custom",
            Name: "Live Custom",
            SurfaceHex: SurfaceBox.Text.Trim(),
            AccentHex: AccentBox.Text.Trim(),
            BorderHex: BorderBox.Text.Trim(),
            PanelRadius: 12);

        if (!ThemeStudioService.ValidateTokens(tokens, out var error))
        {
            StatusText.Text = $"校验失败：{error}";
            return;
        }

        if (Application.Current is not null)
        {
            var surfaceBrush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(tokens.SurfaceHex));
            var accentBrush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(tokens.AccentHex));
            var borderBrush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(tokens.BorderHex));
            surfaceBrush.Freeze();
            accentBrush.Freeze();
            borderBrush.Freeze();

            Application.Current.Resources["OneBoardSurfaceBrush"] = surfaceBrush;
            Application.Current.Resources["OneBoardAccentBrush"] = accentBrush;
            Application.Current.Resources["OneBoardBorderBrush"] = borderBrush;
        }

        StatusText.Text = "主题 Token 已实时生效。";
    }
}

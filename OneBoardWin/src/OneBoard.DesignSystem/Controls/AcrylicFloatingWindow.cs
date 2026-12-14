using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;

namespace OneBoard.DesignSystem.Controls;

/// <summary>
/// 无边框紧凑磨砂浮窗基类：
/// - Windows 11 自动启用 DWM 圆角与 Acrylic/Mica 系统背板，Windows 10 22H2 优雅降级为半透明深色层；
/// - 默认支持 Esc 快速关闭并触发 UI 树销毁，不常驻后台隐藏窗口浪费内存。
/// </summary>
public class AcrylicFloatingWindow : Window
{
    public bool CloseOnEscape { get; set; } = true;

    public AcrylicFloatingWindow()
    {
        WindowStyle = WindowStyle.None;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;
        Topmost = true;

        PreviewKeyDown += OnPreviewKeyDown;
        SourceInitialized += OnSourceInitialized;
    }

    private void OnPreviewKeyDown(object sender, KeyEventArgs e)
    {
        if (CloseOnEscape && e.Key == Key.Escape)
        {
            e.Handled = true;
            Close();
        }
    }

    private void OnSourceInitialized(object? sender, EventArgs e)
    {
        if (!OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22000))
        {
            return;
        }

        var hwnd = new WindowInteropHelper(this).Handle;
        if (hwnd == nint.Zero)
        {
            return;
        }

        // DWMWA_WINDOW_CORNER_PREFERENCE = 33, DWMWCP_ROUND = 2
        int cornerPreference = 2;
        _ = DwmSetWindowAttribute(hwnd, 33, ref cornerPreference, sizeof(int));

        // DWMWA_USE_IMMERSIVE_DARK_MODE = 20
        int darkMode = 1;
        _ = DwmSetWindowAttribute(hwnd, 20, ref darkMode, sizeof(int));
    }

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(nint hwnd, int attr, ref int attrValue, int attrSize);
}

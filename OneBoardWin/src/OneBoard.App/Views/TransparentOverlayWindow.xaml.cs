using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using OneBoard.App.Modules.Screenshot;
using OneBoard.App.Services;

namespace OneBoard.App.Views;

/// <summary>
/// 跨多屏 Per-Monitor V2 无边框透明截图浮窗：
/// 支持左键拖拽实时框选、物理像素坐标显示、松手调用 Win32 BitBlt 1:1 物理像素截取并写入剪贴板与 BlobStorage。
/// </summary>
public partial class TransparentOverlayWindow : Window
{
    private readonly ScreenshotCaptureService? _captureService;
    private bool _isSelecting;
    private Point _dragStartDip;
    private Point _dragStartScreenPx;

    public TransparentOverlayWindow(ScreenshotCaptureService? captureService = null)
    {
        InitializeComponent();
        _captureService = captureService;

        Left = SystemParameters.VirtualScreenLeft;
        Top = SystemParameters.VirtualScreenTop;
        Width = SystemParameters.VirtualScreenWidth;
        Height = SystemParameters.VirtualScreenHeight;

        Loaded += OnLoaded;
        KeyDown += OnKeyDown;
        MouseLeftButtonDown += OnMouseLeftButtonDown;
        MouseMove += OnMouseMove;
        MouseLeftButtonUp += OnMouseLeftButtonUp;
        MouseRightButtonDown += (_, _) => Close();
    }

    private void OnLoaded(object sender, RoutedEventArgs e)
    {
        RenderMonitorGuides();
    }

    private void RenderMonitorGuides()
    {
        var dpi = VisualTreeHelper.GetDpi(this);
        var scaleX = dpi.DpiScaleX <= 0 ? 1.0 : dpi.DpiScaleX;
        var scaleY = dpi.DpiScaleY <= 0 ? 1.0 : dpi.DpiScaleY;

        var monitors = NativeDpiHelper.EnumerateMonitors();
        for (int i = 0; i < monitors.Count; i++)
        {
            var m = monitors[i];
            var logicalLeft = (m.PhysicalLeft / scaleX) - Left;
            var logicalTop = (m.PhysicalTop / scaleY) - Top;
            var logicalWidth = m.PhysicalWidth / scaleX;
            var logicalHeight = m.PhysicalHeight / scaleY;

            var border = new Border
            {
                Width = Math.Max(1, logicalWidth),
                Height = Math.Max(1, logicalHeight),
                BorderBrush = m.IsPrimary
                    ? new SolidColorBrush(Color.FromRgb(0x3B, 0x82, 0xF6))
                    : new SolidColorBrush(Color.FromRgb(0x10, 0xB9, 0x81)),
                BorderThickness = new Thickness(1.5),
                IsHitTestVisible = false
            };

            Canvas.SetLeft(border, logicalLeft);
            Canvas.SetTop(border, logicalTop);
            OverlayCanvas.Children.Insert(0, border);
        }
    }

    private void OnMouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        _isSelecting = true;
        _dragStartDip = e.GetPosition(this);
        _dragStartScreenPx = PointToScreen(_dragStartDip);
        SelectionBorder.Visibility = Visibility.Visible;
        Canvas.SetLeft(SelectionBorder, _dragStartDip.X);
        Canvas.SetTop(SelectionBorder, _dragStartDip.Y);
        SelectionBorder.Width = 0;
        SelectionBorder.Height = 0;
        CaptureMouse();
    }

    private void OnMouseMove(object sender, MouseEventArgs e)
    {
        var dipPos = e.GetPosition(this);
        var screenPx = PointToScreen(dipPos);
        var dpi = VisualTreeHelper.GetDpi(this);

        if (_isSelecting)
        {
            var left = Math.Min(_dragStartDip.X, dipPos.X);
            var top = Math.Min(_dragStartDip.Y, dipPos.Y);
            SelectionBorder.Width = Math.Abs(dipPos.X - _dragStartDip.X);
            SelectionBorder.Height = Math.Abs(dipPos.Y - _dragStartDip.Y);
            Canvas.SetLeft(SelectionBorder, left);
            Canvas.SetTop(SelectionBorder, top);

            var rect = PhysicalPixelRect.FromPoints(
                (int)Math.Round(_dragStartScreenPx.X),
                (int)Math.Round(_dragStartScreenPx.Y),
                (int)Math.Round(screenPx.X),
                (int)Math.Round(screenPx.Y));
            CursorInfoText.Text = $"选区物理像素：{rect.Width} × {rect.Height} px @ ({rect.X}, {rect.Y}) · 松手截屏";
            return;
        }

        CursorInfoText.Text =
            $"DIP: ({dipPos.X:F0}, {dipPos.Y:F0}) | PhysicalPx: ({screenPx.X:F0}, {screenPx.Y:F0}) | " +
            $"DPI: {dpi.PixelsPerInchX:F0} ({dpi.DpiScaleX:P0}) · 左键拖拽截屏 / Esc 取消";
    }

    private async void OnMouseLeftButtonUp(object sender, MouseButtonEventArgs e)
    {
        if (!_isSelecting)
        {
            return;
        }

        _isSelecting = false;
        ReleaseMouseCapture();

        var endScreenPx = PointToScreen(e.GetPosition(this));
        var rect = PhysicalPixelRect.FromPoints(
            (int)Math.Round(_dragStartScreenPx.X),
            (int)Math.Round(_dragStartScreenPx.Y),
            (int)Math.Round(endScreenPx.X),
            (int)Math.Round(endScreenPx.Y));

        // 隐藏浮窗后等待 DWM 完成一帧合成再截取屏幕原始像素，避免把选区边框截进图里
        Visibility = Visibility.Hidden;
        if (rect.Width >= 4 && rect.Height >= 4)
        {
            await Task.Delay(35);
            try
            {
                var pngBytes = WindowsScreenCapturer.CapturePhysicalRegionAsPng(rect, out var bitmap);
                if (bitmap is not null)
                {
                    System.Windows.Clipboard.SetImage(bitmap);
                }

                if (_captureService is not null)
                {
                    await _captureService.SaveCaptureBlobAsync(pngBytes, rect);
                }
            }
            catch
            {
                // 静默兜底并在退出浮窗后释放句柄
            }
        }

        Close();
    }

    private void OnKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape)
        {
            Close();
        }
    }
}

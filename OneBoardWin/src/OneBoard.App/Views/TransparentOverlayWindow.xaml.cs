using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using OneBoard.App.Modules.Screenshot;
using OneBoard.App.Services;

namespace OneBoard.App.Views;

/// <summary>
/// 协调多个异构 DPI 显示器上的独立 <see cref="TransparentOverlayWindow"/> 实例，
/// 确保每块物理显示器使用自身原生 DPI 进行选区换算与同步隐身/销毁。
/// </summary>
public sealed class MultiMonitorOverlaySession
{
    private readonly List<TransparentOverlayWindow> _windows = [];
    private int _remainingWindows;
    private bool _closedRaised;

    public event EventHandler? Closed;

    public MultiMonitorOverlaySession(ScreenshotCaptureService? captureService = null)
    {
        var monitors = NativeDpiHelper.EnumerateMonitors();
        if (monitors.Count == 0)
        {
            var fallback = new TransparentOverlayWindow(captureService, targetMonitor: null, HideAll, CloseAll);
            RegisterWindow(fallback);
            return;
        }

        foreach (var monitor in monitors)
        {
            var win = new TransparentOverlayWindow(captureService, monitor, HideAll, CloseAll);
            RegisterWindow(win);
        }
    }

    public void Show()
    {
        foreach (var win in _windows)
        {
            win.Show();
        }
        if (_windows.Count > 0)
        {
            _windows[0].Activate();
        }
    }

    public void HideAll()
    {
        foreach (var win in _windows)
        {
            if (win.IsVisible)
            {
                win.Visibility = Visibility.Hidden;
            }
        }
    }

    public void CloseAll()
    {
        foreach (var win in _windows.ToArray())
        {
            try
            {
                win.Close();
            }
            catch
            {
                // 窗口可能已在关闭过程中
            }
        }
    }

    private void RegisterWindow(TransparentOverlayWindow win)
    {
        _windows.Add(win);
        _remainingWindows++;
        win.Closed += (_, _) =>
        {
            if (Interlocked.Decrement(ref _remainingWindows) <= 0 && !_closedRaised)
            {
                _closedRaised = true;
                Closed?.Invoke(this, EventArgs.Empty);
            }
        };
    }
}

/// <summary>
/// Per-Monitor V2 无边框透明截图浮窗（每块物理显示器独立实例）：
/// 支持左键拖拽实时框选、原生 DPI 物理像素坐标换算、松手调用 Win32 BitBlt 1:1 物理像素截取并写入剪贴板与 BlobStorage。
/// </summary>
public partial class TransparentOverlayWindow : Window
{
    private const uint SwpNoActivate = 0x0010;
    private const uint SwpShowWindow = 0x0040;
    private static readonly nint HwndTopMost = new(-1);

    private readonly ScreenshotCaptureService? _captureService;
    private readonly MonitorDpiSnapshot? _targetMonitor;
    private readonly Action? _hideAllOverlays;
    private readonly Action? _closeAllOverlays;
    private bool _isSelecting;
    private Point _dragStartDip;

    public TransparentOverlayWindow(
        ScreenshotCaptureService? captureService = null,
        MonitorDpiSnapshot? targetMonitor = null,
        Action? hideAllOverlays = null,
        Action? closeAllOverlays = null)
    {
        InitializeComponent();
        _captureService = captureService;
        _targetMonitor = targetMonitor;
        _hideAllOverlays = hideAllOverlays;
        _closeAllOverlays = closeAllOverlays;

        if (_targetMonitor is { } monitor)
        {
            var scale = monitor.ScaleFactor > 0 ? monitor.ScaleFactor : 1.0;
            Left = monitor.PhysicalLeft / scale;
            Top = monitor.PhysicalTop / scale;
            Width = monitor.PhysicalWidth / scale;
            Height = monitor.PhysicalHeight / scale;
            SourceInitialized += OnSourceInitializedPositionMonitor;
        }
        else
        {
            Left = SystemParameters.VirtualScreenLeft;
            Top = SystemParameters.VirtualScreenTop;
            Width = SystemParameters.VirtualScreenWidth;
            Height = SystemParameters.VirtualScreenHeight;
        }

        Loaded += OnLoaded;
        KeyDown += OnKeyDown;
        MouseLeftButtonDown += OnMouseLeftButtonDown;
        MouseMove += OnMouseMove;
        MouseLeftButtonUp += OnMouseLeftButtonUp;
        MouseRightButtonDown += (_, _) => CloseSessionOrSelf();
    }

    /// <summary>
    /// 将单显示器本地 DIP 选区坐标按该显示器原生 DPI 换算并钳位到该显示器物理像素边界内。
    /// </summary>
    public static PhysicalPixelRect MapLocalDipSelectionToPhysicalRect(
        MonitorDpiSnapshot monitor,
        double startDipX,
        double startDipY,
        double endDipX,
        double endDipY,
        double effectiveScaleX,
        double effectiveScaleY)
    {
        var sx = effectiveScaleX > 0 ? effectiveScaleX : (monitor.ScaleFactor > 0 ? monitor.ScaleFactor : 1.0);
        var sy = effectiveScaleY > 0 ? effectiveScaleY : (monitor.ScaleFactor > 0 ? monitor.ScaleFactor : 1.0);

        var p1x = monitor.PhysicalLeft + (int)Math.Round(startDipX * sx);
        var p1y = monitor.PhysicalTop + (int)Math.Round(startDipY * sy);
        var p2x = monitor.PhysicalLeft + (int)Math.Round(endDipX * sx);
        var p2y = monitor.PhysicalTop + (int)Math.Round(endDipY * sy);

        var maxRight = monitor.PhysicalLeft + Math.Max(0, monitor.PhysicalWidth);
        var maxBottom = monitor.PhysicalTop + Math.Max(0, monitor.PhysicalHeight);

        p1x = Math.Clamp(p1x, monitor.PhysicalLeft, maxRight);
        p2x = Math.Clamp(p2x, monitor.PhysicalLeft, maxRight);
        p1y = Math.Clamp(p1y, monitor.PhysicalTop, maxBottom);
        p2y = Math.Clamp(p2y, monitor.PhysicalTop, maxBottom);

        return PhysicalPixelRect.FromPoints(p1x, p1y, p2x, p2y);
    }

    private void OnSourceInitializedPositionMonitor(object? sender, EventArgs e)
    {
        if (_targetMonitor is not { } monitor)
        {
            return;
        }

        var hwnd = new WindowInteropHelper(this).Handle;
        if (hwnd != nint.Zero)
        {
            SetWindowPos(
                hwnd,
                HwndTopMost,
                monitor.PhysicalLeft,
                monitor.PhysicalTop,
                monitor.PhysicalWidth,
                monitor.PhysicalHeight,
                SwpNoActivate | SwpShowWindow);
        }
    }

    private void OnLoaded(object sender, RoutedEventArgs e)
    {
        RenderMonitorGuides();
    }

    private void RenderMonitorGuides()
    {
        if (_targetMonitor is { } monitor)
        {
            var border = new Border
            {
                Width = Math.Max(1, ActualWidth),
                Height = Math.Max(1, ActualHeight),
                BorderBrush = monitor.IsPrimary
                    ? new SolidColorBrush(Color.FromRgb(0x3B, 0x82, 0xF6))
                    : new SolidColorBrush(Color.FromRgb(0x10, 0xB9, 0x81)),
                BorderThickness = new Thickness(1.5),
                IsHitTestVisible = false
            };
            Canvas.SetLeft(border, 0);
            Canvas.SetTop(border, 0);
            OverlayCanvas.Children.Insert(0, border);
            return;
        }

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
        var dpi = VisualTreeHelper.GetDpi(this);
        var scaleX = dpi.DpiScaleX > 0 ? dpi.DpiScaleX : (_targetMonitor?.ScaleFactor ?? 1.0);
        var scaleY = dpi.DpiScaleY > 0 ? dpi.DpiScaleY : (_targetMonitor?.ScaleFactor ?? 1.0);

        if (_isSelecting)
        {
            var left = Math.Min(_dragStartDip.X, dipPos.X);
            var top = Math.Min(_dragStartDip.Y, dipPos.Y);
            SelectionBorder.Width = Math.Abs(dipPos.X - _dragStartDip.X);
            SelectionBorder.Height = Math.Abs(dipPos.Y - _dragStartDip.Y);
            Canvas.SetLeft(SelectionBorder, left);
            Canvas.SetTop(SelectionBorder, top);

            var rect = ComputePhysicalSelectionRect(_dragStartDip, dipPos, scaleX, scaleY);
            CursorInfoText.Text = $"选区物理像素：{rect.Width} × {rect.Height} px @ ({rect.X}, {rect.Y}) · 松手截屏";
            return;
        }

        var monitorTag = _targetMonitor is { } m ? $"{m.DeviceName} ({m.ScaleFactor:P0}) | " : string.Empty;
        var screenPx = _targetMonitor is { } mon
            ? new Point(mon.PhysicalLeft + dipPos.X * scaleX, mon.PhysicalTop + dipPos.Y * scaleY)
            : PointToScreen(dipPos);
        CursorInfoText.Text =
            $"{monitorTag}DIP: ({dipPos.X:F0}, {dipPos.Y:F0}) | PhysicalPx: ({screenPx.X:F0}, {screenPx.Y:F0}) | " +
            $"DPI: {dpi.PixelsPerInchX:F0} ({scaleX:P0}) · 左键拖拽截屏 / Esc 取消";
    }

    private async void OnMouseLeftButtonUp(object sender, MouseButtonEventArgs e)
    {
        if (!_isSelecting)
        {
            return;
        }

        _isSelecting = false;
        ReleaseMouseCapture();

        var endDip = e.GetPosition(this);
        var dpi = VisualTreeHelper.GetDpi(this);
        var scaleX = dpi.DpiScaleX > 0 ? dpi.DpiScaleX : (_targetMonitor?.ScaleFactor ?? 1.0);
        var scaleY = dpi.DpiScaleY > 0 ? dpi.DpiScaleY : (_targetMonitor?.ScaleFactor ?? 1.0);
        var rect = ComputePhysicalSelectionRect(_dragStartDip, endDip, scaleX, scaleY);

        // 隐藏全部显示器浮窗后等待 DWM 完成一帧合成再截取屏幕原始像素，避免把选区边框截进图里
        if (_hideAllOverlays is not null)
        {
            _hideAllOverlays();
        }
        else
        {
            Visibility = Visibility.Hidden;
        }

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

        CloseSessionOrSelf();
    }

    private PhysicalPixelRect ComputePhysicalSelectionRect(Point startDip, Point endDip, double scaleX, double scaleY)
    {
        if (_targetMonitor is { } monitor)
        {
            return MapLocalDipSelectionToPhysicalRect(
                monitor,
                startDip.X,
                startDip.Y,
                endDip.X,
                endDip.Y,
                scaleX,
                scaleY);
        }

        var startPx = PointToScreen(startDip);
        var endPx = PointToScreen(endDip);
        return PhysicalPixelRect.FromPoints(
            (int)Math.Round(startPx.X),
            (int)Math.Round(startPx.Y),
            (int)Math.Round(endPx.X),
            (int)Math.Round(endPx.Y));
    }

    private void OnKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape)
        {
            CloseSessionOrSelf();
        }
    }

    private void CloseSessionOrSelf()
    {
        if (_closeAllOverlays is not null)
        {
            _closeAllOverlays();
        }
        else
        {
            Close();
        }
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetWindowPos(
        nint hWnd,
        nint hWndInsertAfter,
        int x,
        int y,
        int cx,
        int cy,
        uint uFlags);
}

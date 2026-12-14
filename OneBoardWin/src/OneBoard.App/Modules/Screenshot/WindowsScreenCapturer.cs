using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media.Imaging;

namespace OneBoard.App.Modules.Screenshot;

/// <summary>
/// Windows 物理像素区域截图引擎：
/// 基于 Win32 GDI `GetDC(0)` + `BitBlt(SRCCOPY | CAPTUREBLT)` 支持跨多屏虚拟桌面 1:1 物理像素截取，
/// 截取后立即释放 DC 与 HBITMAP 句柄，编码为 PNG 字节流供剪贴板、BlobStorage 或共享内存 OCR 消费。
/// </summary>
public static class WindowsScreenCapturer
{
    private const int Srccopy = 0x00CC0020;
    private const int Captureblt = 0x40000000;

    public static byte[] CapturePhysicalRegionAsPng(PhysicalPixelRect rect, out BitmapSource? bitmapSource)
    {
        if (rect.IsEmpty)
        {
            throw new ArgumentException("Capture rectangle must have positive width and height.", nameof(rect));
        }

        var screenDc = GetDC(nint.Zero);
        if (screenDc == nint.Zero)
        {
            throw new InvalidOperationException("Failed to acquire desktop DC.");
        }

        var memDc = nint.Zero;
        var hBitmap = nint.Zero;
        var oldBitmap = nint.Zero;
        try
        {
            memDc = CreateCompatibleDC(screenDc);
            hBitmap = CreateCompatibleBitmap(screenDc, rect.Width, rect.Height);
            oldBitmap = SelectObject(memDc, hBitmap);

            if (!BitBlt(memDc, 0, 0, rect.Width, rect.Height, screenDc, rect.X, rect.Y, Srccopy | Captureblt))
            {
                throw new InvalidOperationException($"BitBlt capture failed with Win32 error {Marshal.GetLastWin32Error()}.");
            }

            var source = Imaging.CreateBitmapSourceFromHBitmap(
                hBitmap,
                nint.Zero,
                Int32Rect.Empty,
                BitmapSizeOptions.FromEmptyOptions());
            source.Freeze();
            bitmapSource = source;

            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(source));
            using var ms = new MemoryStream();
            encoder.Save(ms);
            return ms.ToArray();
        }
        finally
        {
            if (oldBitmap != nint.Zero && memDc != nint.Zero)
            {
                SelectObject(memDc, oldBitmap);
            }

            if (hBitmap != nint.Zero)
            {
                DeleteObject(hBitmap);
            }

            if (memDc != nint.Zero)
            {
                DeleteDC(memDc);
            }

            ReleaseDC(nint.Zero, screenDc);
        }
    }

    [DllImport("user32.dll")]
    private static extern nint GetDC(nint hWnd);

    [DllImport("user32.dll")]
    private static extern int ReleaseDC(nint hWnd, nint hDc);

    [DllImport("gdi32.dll", SetLastError = true)]
    private static extern nint CreateCompatibleDC(nint hdc);

    [DllImport("gdi32.dll", SetLastError = true)]
    private static extern bool DeleteDC(nint hdc);

    [DllImport("gdi32.dll", SetLastError = true)]
    private static extern nint CreateCompatibleBitmap(nint hdc, int nWidth, int nHeight);

    [DllImport("gdi32.dll", SetLastError = true)]
    private static extern nint SelectObject(nint hdc, nint hgdiobj);

    [DllImport("gdi32.dll", SetLastError = true)]
    private static extern bool DeleteObject(nint hObject);

    [DllImport("gdi32.dll", SetLastError = true)]
    private static extern bool BitBlt(
        nint hdcDest, int nXDest, int nYDest, int nWidth, int nHeight,
        nint hdcSrc, int nXSrc, int nYSrc, int dwRop);
}

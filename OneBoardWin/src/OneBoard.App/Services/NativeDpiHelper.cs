using System.Runtime.InteropServices;

namespace OneBoard.App.Services;

/// <summary>
/// 单台显示器的物理像素区域、Per-Monitor DPI 与缩放系数快照。
/// </summary>
public sealed record MonitorDpiSnapshot(
    string DeviceName,
    bool IsPrimary,
    int PhysicalLeft,
    int PhysicalTop,
    int PhysicalWidth,
    int PhysicalHeight,
    uint DpiX,
    uint DpiY,
    double ScaleFactor);

/// <summary>
/// 基于 Win32 EnumDisplayMonitors + Shcore GetDpiForMonitor 的多屏异构 DPI 查询器。
/// </summary>
public static class NativeDpiHelper
{
    private const uint MonitorInfoPrimary = 0x00000001;
    private const int MdtEffectiveDpi = 0;

    [StructLayout(LayoutKind.Sequential)]
    private struct Rect
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct MonitorInfoEx
    {
        public int Size;
        public Rect Monitor;
        public Rect WorkArea;
        public uint Flags;

        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string DeviceName;
    }

    private delegate bool MonitorEnumProc(nint hMonitor, nint hdcMonitor, ref Rect lprcMonitor, nint dwData);

    [DllImport("user32.dll")]
    private static extern bool EnumDisplayMonitors(nint hdc, nint lprcClip, MonitorEnumProc lpfnEnum, nint dwData);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool GetMonitorInfoW(nint hMonitor, ref MonitorInfoEx lpmi);

    [DllImport("shcore.dll")]
    private static extern int GetDpiForMonitor(nint hMonitor, int dpiType, out uint dpiX, out uint dpiY);

    public static IReadOnlyList<MonitorDpiSnapshot> EnumerateMonitors()
    {
        var results = new List<MonitorDpiSnapshot>();

        bool Callback(nint hMonitor, nint _, ref Rect __, nint ___)
        {
            var info = new MonitorInfoEx { Size = Marshal.SizeOf<MonitorInfoEx>() };
            if (!GetMonitorInfoW(hMonitor, ref info))
            {
                return true;
            }

            uint dpiX = 96;
            uint dpiY = 96;
            if (GetDpiForMonitor(hMonitor, MdtEffectiveDpi, out var x, out var y) == 0 && x > 0 && y > 0)
            {
                dpiX = x;
                dpiY = y;
            }

            results.Add(new MonitorDpiSnapshot(
                DeviceName: info.DeviceName,
                IsPrimary: (info.Flags & MonitorInfoPrimary) != 0,
                PhysicalLeft: info.Monitor.Left,
                PhysicalTop: info.Monitor.Top,
                PhysicalWidth: info.Monitor.Right - info.Monitor.Left,
                PhysicalHeight: info.Monitor.Bottom - info.Monitor.Top,
                DpiX: dpiX,
                DpiY: dpiY,
                ScaleFactor: Math.Round(dpiX / 96.0, 2)));

            return true;
        }

        EnumDisplayMonitors(nint.Zero, nint.Zero, Callback, nint.Zero);
        return results;
    }
}

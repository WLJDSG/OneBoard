using System.Runtime.InteropServices;
using Microsoft.Win32;

namespace OneBoard.App.Modules.NetworkCapture;

/// <summary>
/// Windows WinINet 系统代理读写与广播通知器：
/// 直接读写 `HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings` 并广播
/// `INTERNET_OPTION_SETTINGS_CHANGED` / `INTERNET_OPTION_REFRESH`，与 `SystemProxyLeaseGuard` 配合实现防断网自动恢复。
/// </summary>
public static class WinInetProxyConfigurator
{
    private const string InternetSettingsSubKey = @"Software\Microsoft\Windows\CurrentVersion\Internet Settings";
    private const int InternetOptionSettingsChanged = 39;
    private const int InternetOptionRefresh = 37;

    public static SystemProxySnapshot CaptureCurrentSystemProxy()
    {
        if (!OperatingSystem.IsWindows())
        {
            return new SystemProxySnapshot(false, null, "<local>", DateTimeOffset.UtcNow);
        }

        using var key = Registry.CurrentUser.OpenSubKey(InternetSettingsSubKey, writable: false);
        var enabled = Convert.ToInt32(key?.GetValue("ProxyEnable", 0) ?? 0) != 0;
        var server = key?.GetValue("ProxyServer") as string;
        var overrideList = key?.GetValue("ProxyOverride") as string;
        return new SystemProxySnapshot(enabled, server, overrideList, DateTimeOffset.UtcNow);
    }

    public static void ApplySystemProxy(bool enabled, string? proxyServer, string? proxyOverride = "<local>")
    {
        if (!OperatingSystem.IsWindows())
        {
            return;
        }

        using var key = Registry.CurrentUser.OpenSubKey(InternetSettingsSubKey, writable: true)
            ?? Registry.CurrentUser.CreateSubKey(InternetSettingsSubKey);

        key.SetValue("ProxyEnable", enabled ? 1 : 0, RegistryValueKind.DWord);
        if (!string.IsNullOrWhiteSpace(proxyServer))
        {
            key.SetValue("ProxyServer", proxyServer, RegistryValueKind.String);
        }
        else if (!enabled)
        {
            key.DeleteValue("ProxyServer", throwOnMissingValue: false);
        }

        if (proxyOverride is not null)
        {
            key.SetValue("ProxyOverride", proxyOverride, RegistryValueKind.String);
        }

        NotifySettingsChanged();
    }

    public static void RestoreSnapshot(SystemProxySnapshot snapshot) =>
        ApplySystemProxy(snapshot.ProxyEnabled, snapshot.ProxyServer, snapshot.ProxyOverride);

    private static void NotifySettingsChanged()
    {
        _ = InternetSetOption(nint.Zero, InternetOptionSettingsChanged, nint.Zero, 0);
        _ = InternetSetOption(nint.Zero, InternetOptionRefresh, nint.Zero, 0);
    }

    [DllImport("wininet.dll", SetLastError = true)]
    private static extern bool InternetSetOption(
        nint hInternet,
        int dwOption,
        nint lpBuffer,
        int dwBufferLength);
}

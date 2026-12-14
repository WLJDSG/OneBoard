using System.Windows;
using OneBoard.App.Modules.NetworkCapture;
using OneBoard.DesignSystem.Controls;

namespace OneBoard.App.Views;

public partial class NetworkCaptureWindow : AcrylicFloatingWindow
{
    private readonly NetworkCaptureService _service;

    public NetworkCaptureWindow(NetworkCaptureService service)
    {
        InitializeComponent();
        _service = service;
        ConsentNoticeText.Text = MitmCertificateManager.SecurityConsentNotice;
        PortBox.Text = _service.ListenPort.ToString();
        Loaded += (_, _) => RefreshState();
    }

    private void RefreshState()
    {
        CaptureStatusText.Text = _service.IsCapturing
            ? $"抓包运行中 (127.0.0.1:{_service.ListenPort})"
            : "未运行 (0 MB 常驻)";
        LeaseInfoText.Text = _service.ProxyLease.HasActiveLease
            ? "系统代理租约：已托管（停止抓包或崩溃重启时自动恢复原始代理）"
            : "系统代理租约：空闲（当前未修改系统代理）";
    }

    private void StartCapture_Click(object sender, RoutedEventArgs e)
    {
        if (int.TryParse(PortBox.Text, out var port) && port is > 1024 and < 65535)
        {
            _service.ListenPort = port;
        }

        if (ApplySystemProxyCheck.IsChecked == true && !_service.ProxyLease.HasActiveLease)
        {
            var original = WinInetProxyConfigurator.CaptureCurrentSystemProxy();
            _service.ProxyLease.AcquireLease(original);
            WinInetProxyConfigurator.ApplySystemProxy(true, $"127.0.0.1:{_service.ListenPort}");
        }

        var started = _service.StartCapture();
        if (!started)
        {
            var restored = _service.ProxyLease.ReleaseLease();
            if (restored is not null)
            {
                WinInetProxyConfigurator.RestoreSnapshot(restored);
            }

            CaptureStatusText.Text = "未找到 engines\\oneboard-capture.exe";
            return;
        }

        RefreshState();
    }

    private void StopCapture_Click(object sender, RoutedEventArgs e)
    {
        var snapshot = _service.ProxyLease.ReleaseLease();
        if (snapshot is not null)
        {
            WinInetProxyConfigurator.RestoreSnapshot(snapshot);
        }

        _service.StopCapture();
        RefreshState();
    }

    private void RevokeCert_Click(object sender, RoutedEventArgs e)
    {
        var count = _service.Certificates.RevokeAndDeleteCurrentUserCertificate();
        LeaseInfoText.Text = $"已吊销并清理当前用户 OneBoard CA 证书（移除 {count} 项）及本地 DPAPI 私钥。";
    }
}

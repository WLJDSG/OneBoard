using System.Windows;
using System.Windows.Controls;
using OneBoard.App.Modules.SystemStatus;
using OneBoard.DesignSystem.Controls;

namespace OneBoard.App.Views;

public partial class SystemStatusWindow : AcrylicFloatingWindow
{
    private readonly SystemStatusService _service;

    public SystemStatusWindow(SystemStatusService service)
    {
        InitializeComponent();
        _service = service;
        Loaded += (_, _) => Refresh();
    }

    private void Refresh()
    {
        var snap = _service.CaptureMetrics();
        MetricsSummaryText.Text =
            $"宿主 WorkingSet: {snap.ProcessWorkingSetMb:F2} MB | 累计网卡接收: {snap.NetworkBytesReceived / (1024 * 1024)} MB | 发送: {snap.NetworkBytesSent / (1024 * 1024)} MB";

        int? filterPort = int.TryParse(PortFilterBox.Text.Trim(), out var parsed) ? parsed : null;
        PortsList.ItemsSource = _service.ListActiveTcpListeners(filterPort);
    }

    private void PortFilterBox_TextChanged(object sender, TextChangedEventArgs e) => Refresh();
    private void Refresh_Click(object sender, RoutedEventArgs e) => Refresh();
}

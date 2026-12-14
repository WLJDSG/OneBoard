using System.Windows;
using OneBoard.App.Modules.AiHub;
using OneBoard.DesignSystem.Controls;

namespace OneBoard.App.Views;

public partial class AiHubWindow : AcrylicFloatingWindow
{
    private readonly AiHubProxyService _service;

    public AiHubWindow(AiHubProxyService service)
    {
        InitializeComponent();
        _service = service;
        Loaded += (_, _) => RefreshState();
    }

    private void RefreshState()
    {
        EndpointsList.ItemsSource = _service.Endpoints;
        ProxyStatusText.Text = _service.IsProxyRunning
            ? $"代理运行中 (:{_service.ListenPort})"
            : "代理未启动 (0 MB 常驻)";
    }

    private void StartProxy_Click(object sender, RoutedEventArgs e)
    {
        var started = _service.StartProxy();
        ProxyStatusText.Text = started
            ? $"代理运行中 (:{_service.ListenPort})"
            : "未找到 engines\\oneboard-proxy.exe";
    }

    private void StopProxy_Click(object sender, RoutedEventArgs e)
    {
        _service.StopProxy();
        RefreshState();
    }
}

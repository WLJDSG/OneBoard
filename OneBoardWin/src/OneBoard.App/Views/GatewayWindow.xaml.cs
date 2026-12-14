using System.Windows;
using OneBoard.App.Modules.Gateway;
using OneBoard.DesignSystem.Controls;

namespace OneBoard.App.Views;

public partial class GatewayWindow : AcrylicFloatingWindow
{
    private readonly GatewayProfileService _service;

    public GatewayWindow(GatewayProfileService service)
    {
        InitializeComponent();
        _service = service;
    }

    private void Preview_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var profile = new GatewayProfile(
                Id: "custom",
                Name: "Custom",
                InterfaceName: InterfaceBox.Text.Trim(),
                GatewayIp: null,
                PrimaryDns: PrimaryDnsBox.Text.Trim(),
                SecondaryDns: string.IsNullOrWhiteSpace(SecondaryDnsBox.Text) ? null : SecondaryDnsBox.Text.Trim());

            _service.SaveProfile(profile);
            var cmds = GatewayProfileService.BuildNetshCommands(profile);
            PreviewBox.Text = string.Join(Environment.NewLine, cmds.Select(c => $"netsh {c}"));
        }
        catch (Exception ex)
        {
            PreviewBox.Text = $"校验失败：{ex.Message}";
        }
    }
}

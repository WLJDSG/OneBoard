using System.Windows;
using OneBoard.App.Modules.LocalIntelligence;
using OneBoard.DesignSystem.Controls;

namespace OneBoard.App.Views;

public partial class LocalIntelligenceWindow : AcrylicFloatingWindow
{
    private readonly LocalIntelligenceService _service;
    private readonly HardwareAndModelManager _models;

    public LocalIntelligenceWindow(LocalIntelligenceService service, HardwareAndModelManager models)
    {
        InitializeComponent();
        _service = service;
        _models = models;
        Loaded += async (_, _) => await RefreshAsync();
    }

    private async Task RefreshAsync()
    {
        var probe = await HardwareAndModelManager.ProbeHardwareAndEnginesAsync();
        var policy = _service.EvaluateRuntimePolicy(probe.HasCudaDriver, probe.HasVulkanLoader);
        BackendText.Text = $"推理后端：{policy.SelectedBackend}";
        HardwareSummaryText.Text =
            $"CUDA: {(probe.HasCudaDriver ? "可用" : "未检测到")} | Vulkan: {(probe.HasVulkanLoader ? "可用" : "未检测到")} | 推荐线程数: {policy.RecommendedThreads}\n" +
            $"本机 Ollama (11434): {(probe.OllamaReachable ? "已运行" : "未运行")} | LM Studio (1234): {(probe.LmStudioReachable ? "已运行" : "未运行")}";
        ModelsList.ItemsSource = _models.ListRecommendedModels();
    }

    private async void Probe_Click(object sender, RoutedEventArgs e) => await RefreshAsync();

    private void StopAll_Click(object sender, RoutedEventArgs e)
    {
        _service.StopAllLocalEngines();
        BackendText.Text = "本地引擎已全部停止 (0 MB 常驻)";
    }
}

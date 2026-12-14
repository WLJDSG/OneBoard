using System.Diagnostics;
using System.IO;
using OneBoard.Runtime.Plugins;
using OneBoard.Runtime.Resources;

namespace OneBoard.App.Modules.AiHub;

public sealed record AiProviderEndpoint(
    string Id,
    string DisplayName,
    string Host,
    int Port,
    bool IsLocalEngine);

/// <summary>
/// AI Hub 独立代理引擎与供应商控制器（`isolatedProcess` 级）：
/// - 按需通过 `ResourceManager.Processes` 拉起 `oneboard-proxy.exe`（绑定 Windows Job Object 防僵尸）；
/// - 停止或空闲超时退出后实现 OS 级 100% 内存归零，并同步更新 `TieredPluginRuntime` 状态；
/// - 预置本机 Ollama (11434) 与 LM Studio (1234) 自动探测端点。
/// </summary>
public sealed class AiHubProxyService
{
    public const string PluginId = "com.oneboard.plugin.ai-hub";
    public const string EngineId = "oneboard-proxy";

    private readonly ResourceManager _resources;
    private readonly TieredPluginRuntime _pluginRuntime;
    private readonly List<AiProviderEndpoint> _endpoints =
    [
        new("local-ollama", "Ollama (Local)", "127.0.0.1", 11434, IsLocalEngine: true),
        new("local-lmstudio", "LM Studio (Local)", "127.0.0.1", 1234, IsLocalEngine: true)
    ];

    public int ListenPort { get; set; } = 18080;
    public TimeSpan IdleTimeout { get; set; } = TimeSpan.FromMinutes(3);
    public bool IsProxyRunning { get; private set; }

    public IReadOnlyList<AiProviderEndpoint> Endpoints => _endpoints.AsReadOnly();

    public AiHubProxyService(ResourceManager resources, TieredPluginRuntime pluginRuntime)
    {
        _resources = resources;
        _pluginRuntime = pluginRuntime;
    }

    public void RegisterEndpoint(AiProviderEndpoint endpoint)
    {
        _endpoints.RemoveAll(e => string.Equals(e.Id, endpoint.Id, StringComparison.OrdinalIgnoreCase));
        _endpoints.Add(endpoint);
    }

    public string ResolveProxyExecutablePath(string? baseDirectory = null)
    {
        var root = string.IsNullOrWhiteSpace(baseDirectory) ? AppContext.BaseDirectory : baseDirectory;
        return Path.Combine(root, "engines", "oneboard-proxy.exe");
    }

    public bool StartProxy(string? executableOverride = null)
    {
        var exePath = string.IsNullOrWhiteSpace(executableOverride)
            ? ResolveProxyExecutablePath()
            : executableOverride;

        if (!File.Exists(exePath))
        {
            return false;
        }

        var startInfo = new ProcessStartInfo
        {
            FileName = exePath,
            Arguments = $"--port {ListenPort} --parent-pid {Environment.ProcessId}",
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = false,
            RedirectStandardError = false
        };

        _resources.Processes.StartOrTouch(EngineId, startInfo, IdleTimeout);
        IsProxyRunning = true;
        _pluginRuntime.MarkIsolatedProcessRunning(PluginId);
        return true;
    }

    public bool StopProxy()
    {
        var stopped = _resources.Processes.StopEngine(EngineId);
        IsProxyRunning = false;
        _pluginRuntime.MarkIsolatedProcessTerminated(PluginId);
        return stopped;
    }
}

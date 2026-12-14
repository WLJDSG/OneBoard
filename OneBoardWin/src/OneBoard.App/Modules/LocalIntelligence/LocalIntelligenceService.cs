using System.Diagnostics;
using System.IO;
using System.Security.Cryptography;
using OneBoard.Runtime.Plugins;
using OneBoard.Runtime.Resources;

namespace OneBoard.App.Modules.LocalIntelligence;

public enum ComputeBackendKind
{
    Cuda = 0,
    Vulkan = 1,
    Cpu = 2
}

public sealed record LocalRuntimeProbeResult(
    ComputeBackendKind SelectedBackend,
    int RecommendedThreads,
    bool AllowBackgroundIndexing,
    TimeSpan ScreenMemoryInterval);

/// <summary>
/// 本地智能引擎协调器（`isolatedProcess` 级）：
/// - 本地推理硬件自动降级顺序：CUDA → Vulkan → CPU；
/// - 屏幕记忆支持像素哈希差量去重，静止画面直接跳过 OCR；
/// - 严格服从 `ResourceManager.Power` 电池与锁屏降级策略，空闲超时退出归零。
/// </summary>
public sealed class LocalIntelligenceService
{
    public const string PluginId = "com.oneboard.plugin.local-intelligence";
    public const string LlmEngineId = "oneboard-llama-server";
    public const string IndexerEngineId = "oneboard-indexer";

    private readonly ResourceManager _resources;
    private readonly TieredPluginRuntime _pluginRuntime;
    private string? _lastFrameHash;

    public LocalIntelligenceService(ResourceManager resources, TieredPluginRuntime pluginRuntime)
    {
        _resources = resources;
        _pluginRuntime = pluginRuntime;
    }

    public LocalRuntimeProbeResult EvaluateRuntimePolicy(bool hasCuda, bool hasVulkan, int? logicalCores = null)
    {
        var backend = SelectBackend(hasCuda, hasVulkan);
        var cores = Math.Max(1, logicalCores ?? Environment.ProcessorCount);
        return new LocalRuntimeProbeResult(
            SelectedBackend: backend,
            RecommendedThreads: _resources.Power.MaxLocalLlmThreads(cores),
            AllowBackgroundIndexing: _resources.Power.AllowBackgroundIndexing,
            ScreenMemoryInterval: _resources.Power.RecommendedScreenMemoryInterval);
    }

    public static ComputeBackendKind SelectBackend(bool hasCuda, bool hasVulkan)
    {
        if (hasCuda) return ComputeBackendKind.Cuda;
        if (hasVulkan) return ComputeBackendKind.Vulkan;
        return ComputeBackendKind.Cpu;
    }

    /// <summary>屏幕记忆差量去重：锁屏/节能禁用时返回 false，静止同帧哈希命中时跳过 OCR。</summary>
    public bool ShouldProcessScreenFrame(ReadOnlySpan<byte> frameSampleBytes)
    {
        if (!_resources.Power.AllowScreenMemoryCapture || frameSampleBytes.IsEmpty)
        {
            return false;
        }

        var hash = Convert.ToHexStringLower(SHA256.HashData(frameSampleBytes));
        if (string.Equals(_lastFrameHash, hash, StringComparison.Ordinal))
        {
            return false;
        }

        _lastFrameHash = hash;
        return true;
    }

    public bool StartIndexer(string rootDirectory, string? executableOverride = null)
    {
        if (!_resources.Power.AllowBackgroundIndexing)
        {
            return false;
        }

        var exe = string.IsNullOrWhiteSpace(executableOverride)
            ? Path.Combine(AppContext.BaseDirectory, "engines", "oneboard-indexer.exe")
            : executableOverride;
        if (!File.Exists(exe))
        {
            return false;
        }

        var startInfo = new ProcessStartInfo
        {
            FileName = exe,
            Arguments = $"--root \"{rootDirectory}\"",
            UseShellExecute = false,
            CreateNoWindow = true
        };

        _resources.Processes.StartOrTouch(IndexerEngineId, startInfo, TimeSpan.FromMinutes(2));
        _pluginRuntime.MarkIsolatedProcessRunning(PluginId);
        return true;
    }

    public void StopAllLocalEngines()
    {
        _resources.Processes.StopEngine(LlmEngineId);
        _resources.Processes.StopEngine(IndexerEngineId);
        _pluginRuntime.MarkIsolatedProcessTerminated(PluginId);
    }
}

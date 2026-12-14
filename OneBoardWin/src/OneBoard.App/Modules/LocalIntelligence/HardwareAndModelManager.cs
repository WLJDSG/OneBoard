using System.IO;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;

namespace OneBoard.App.Modules.LocalIntelligence;

public sealed record HardwareProbeSnapshot(
    bool HasCudaDriver,
    bool HasVulkanLoader,
    ComputeBackendKind SelectedBackend,
    bool OllamaReachable,
    bool LmStudioReachable);

public sealed record LocalModelEntry(
    string Id,
    string DisplayName,
    string FileName,
    string ExpectedSha256,
    long EstimatedSizeMb,
    bool IsInstalled);

/// <summary>
/// 真实 GPU 硬件加速探测（nvcuda.dll → vulkan-1.dll → CPU）、本机 Ollama/LM Studio 端口探测
/// 与按需下载模型目录管理器（所有模型存于 %LOCALAPPDATA%\OneBoard\models，绝不打入基础安装包）。
/// </summary>
public sealed class HardwareAndModelManager
{
    public string ModelsDirectory { get; }

    public HardwareAndModelManager(string modelsDirectory)
    {
        ModelsDirectory = Path.GetFullPath(modelsDirectory);
        Directory.CreateDirectory(ModelsDirectory);
    }

    public static bool ProbeNativeLibrary(string libraryName)
    {
        if (!OperatingSystem.IsWindows())
        {
            return false;
        }

        if (NativeLibrary.TryLoad(libraryName, out var handle))
        {
            NativeLibrary.Free(handle);
            return true;
        }

        return false;
    }

    public static async Task<bool> ProbeLocalPortAsync(
        string host,
        int port,
        int timeoutMs = 250,
        CancellationToken cancellationToken = default)
    {
        try
        {
            using var client = new TcpClient();
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            cts.CancelAfter(timeoutMs);
            await client.ConnectAsync(host, port, cts.Token);
            return client.Connected;
        }
        catch
        {
            return false;
        }
    }

    public static async Task<HardwareProbeSnapshot> ProbeHardwareAndEnginesAsync(
        CancellationToken cancellationToken = default)
    {
        var hasCuda = ProbeNativeLibrary("nvcuda.dll");
        var hasVulkan = ProbeNativeLibrary("vulkan-1.dll");
        var backend = LocalIntelligenceService.SelectBackend(hasCuda, hasVulkan);

        var ollamaTask = ProbeLocalPortAsync("127.0.0.1", 11434, 250, cancellationToken);
        var lmStudioTask = ProbeLocalPortAsync("127.0.0.1", 1234, 250, cancellationToken);
        await Task.WhenAll(ollamaTask, lmStudioTask);

        return new HardwareProbeSnapshot(
            HasCudaDriver: hasCuda,
            HasVulkanLoader: hasVulkan,
            SelectedBackend: backend,
            OllamaReachable: ollamaTask.Result,
            LmStudioReachable: lmStudioTask.Result);
    }

    public IReadOnlyList<LocalModelEntry> ListRecommendedModels()
    {
        var catalog = new (string Id, string Name, string File, string Sha, long Mb)[]
        {
            ("qwen2.5-3b-q4", "Qwen2.5-3B-Instruct (Q4_K_M GGUF)", "qwen2.5-3b-instruct-q4_k_m.gguf", string.Empty, 1950),
            ("bge-small-zh-onnx", "BGE-Small-ZH v1.5 (ONNX Embedding)", "bge-small-zh-v1.5.onnx", string.Empty, 92),
            ("rapidocr-v4-onnx", "RapidOCR PaddleOCR v4 (ONNX)", "ch_PP-OCRv4_rec_infer.onnx", string.Empty, 18)
        };

        return catalog.Select(c => new LocalModelEntry(
            c.Id,
            c.Name,
            c.File,
            c.Sha,
            c.Mb,
            File.Exists(Path.Combine(ModelsDirectory, c.File)))).ToArray();
    }

    public bool VerifyInstalledModelFile(string fileName, string expectedSha256)
    {
        var fullPath = Path.Combine(ModelsDirectory, fileName);
        if (!File.Exists(fullPath))
        {
            return false;
        }

        using var stream = File.OpenRead(fullPath);
        var actual = Convert.ToHexStringLower(SHA256.HashData(stream));
        return string.Equals(actual, expectedSha256.Trim(), StringComparison.OrdinalIgnoreCase);
    }
}

using System.Text;
using System.Text.Json;
using BenchmarkDotNet.Attributes;
using OneBoard.Benchmarks.Ocr;

namespace OneBoard.Benchmarks.Benchmarks;

[MemoryDiagnoser]
public class ContractMicroBenchmarks
{
    private const string SampleManifestJson = """
        {
          "id": "com.oneboard.plugin.screenshot",
          "name": "截图与标注",
          "version": "1.2.0",
          "pluginApiVersion": 2,
          "minHostVersion": "1.2.0",
          "kind": "nativeBundle",
          "tier": "hot",
          "resourceBudget": {
            "maxMemoryMB": 80,
            "idleTimeoutSec": 60,
            "maxConcurrentTasks": 2
          },
          "platforms": {
            "macos": { "entry": "Screenshot.bundle", "minOsVersion": "15.0" },
            "windows": { "entry": "OneBoard.Plugin.Screenshot.dll", "minOsVersion": "10.0.22000" }
          },
          "permissions": ["screenRecording", "clipboard.write", "notifications"]
        }
        """;

    private byte[] _payload64K = [];

    [GlobalSetup]
    public void Setup()
    {
        _payload64K = Encoding.UTF8.GetBytes(new string('A', 64 * 1024));
    }

    [Benchmark]
    public string ParseManifestV2Metadata()
    {
        using var doc = JsonDocument.Parse(SampleManifestJson);
        return doc.RootElement.GetProperty("id").GetString() ?? string.Empty;
    }

    [Benchmark]
    public ulong Fnv1a64Hash64KB()
    {
        const ulong offsetBasis = 0xcbf29ce484222325UL;
        const ulong prime = 0x0100000001b3UL;
        ulong hash = offsetBasis;
        foreach (var b in _payload64K)
        {
            hash ^= b;
            hash *= prime;
        }

        return hash;
    }

    [Benchmark]
    public double ComputeCharacterErrorRateSample() =>
        OcrMetricsCalculator.ComputeCer(
            "OneBoard 跨平台剪贴板与离线 OCR 基准测试样本 1080p",
            "OneBoard 跨平台剪贴板与离线 OCR 基准测试样本 108Op");
}

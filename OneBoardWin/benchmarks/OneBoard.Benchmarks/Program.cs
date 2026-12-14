using System.Text.Json;
using BenchmarkDotNet.Configs;
using BenchmarkDotNet.Exporters.Json;
using BenchmarkDotNet.Running;
using OneBoard.Benchmarks.Ocr;

namespace OneBoard.Benchmarks;

public static class Program
{
    public static async Task<int> Main(string[] args)
    {
        if (args.Length > 0 && string.Equals(args[0], "--ocr-compare", StringComparison.OrdinalIgnoreCase))
        {
            return await RunOcrComparisonAsync(args.Skip(1).ToArray());
        }

        var config = DefaultConfig.Instance
            .AddExporter(JsonExporter.Full);

        BenchmarkSwitcher.FromAssembly(typeof(Program).Assembly).Run(args, config);
        return 0;
    }

    private static async Task<int> RunOcrComparisonAsync(string[] args)
    {
        string? samplesDir = null;
        string outputPath = Path.Combine(Environment.CurrentDirectory, "ocr-phase0-baseline.json");
        string? rapidOcrExe = Environment.GetEnvironmentVariable("ONEBOARD_RAPIDOCR_EXE");

        for (int i = 0; i < args.Length; i++)
        {
            switch (args[i])
            {
                case "--samples" when i + 1 < args.Length:
                    samplesDir = args[++i];
                    break;
                case "--output" when i + 1 < args.Length:
                    outputPath = args[++i];
                    break;
                case "--rapidocr-exe" when i + 1 < args.Length:
                    rapidOcrExe = args[++i];
                    break;
            }
        }

        if (string.IsNullOrWhiteSpace(samplesDir) || !Directory.Exists(samplesDir))
        {
            Console.Error.WriteLine(
                "Usage: dotnet run -c Release --project OneBoardWin/benchmarks/OneBoard.Benchmarks -- " +
                "--ocr-compare --samples <samples-dir> [--output <report.json>] [--rapidocr-exe <path>]");
            Console.Error.WriteLine(
                "Note: Place PNG/JPG screenshots and matching .txt ground-truth files (same basename) in <samples-dir>.");
            return 2;
        }

        var samples = OcrBenchmarkRunner.LoadSamples(samplesDir);
        if (samples.Count == 0)
        {
            Console.Error.WriteLine($"No PNG/JPG samples found in: {samplesDir}");
            return 3;
        }

        IOcrEngineAdapter[] adapters =
        [
            new WinRtOcrAdapter(),
            new RapidOcrProcessAdapter(rapidOcrExe)
        ];

        var report = await OcrBenchmarkRunner.RunAsync(adapters, samples);
        var json = JsonSerializer.Serialize(report, OcrBenchmarkRunner.JsonOptions);

        var outDir = Path.GetDirectoryName(Path.GetFullPath(outputPath));
        if (!string.IsNullOrEmpty(outDir))
        {
            Directory.CreateDirectory(outDir);
        }

        await File.WriteAllTextAsync(outputPath, json);
        Console.WriteLine($"OCR Phase 0 comparison report saved to: {outputPath}");
        foreach (var summary in report.Engines)
        {
            Console.WriteLine(
                $"[{summary.EngineName}] available={summary.IsAvailable}, " +
                $"samples={summary.SamplesEvaluated}, p50={summary.LatencyP50Ms:F1}ms, " +
                $"p95={summary.LatencyP95Ms:F1}ms, meanCER={summary.MeanCer:P2}, " +
                $"peakMem={summary.PeakWorkingSetMb:F1}MB");
        }

        return 0;
    }
}

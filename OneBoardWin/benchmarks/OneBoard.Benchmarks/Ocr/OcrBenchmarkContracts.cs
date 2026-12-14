using System.Diagnostics;
using System.Text.Json;

namespace OneBoard.Benchmarks.Ocr;

public sealed record OcrBenchmarkSample(
    string Name,
    string ImagePath,
    string? GroundTruthText);

public sealed record OcrSingleRunResult(
    string SampleName,
    bool Succeeded,
    double LatencyMs,
    double? Cer,
    long PeakWorkingSetBytes,
    string RecognizedText,
    string? ErrorMessage);

public sealed record OcrEngineSummary(
    string EngineName,
    bool IsAvailable,
    string? UnavailableReason,
    int SamplesEvaluated,
    double LatencyP50Ms,
    double LatencyP95Ms,
    double MeanCer,
    double PeakWorkingSetMb,
    IReadOnlyList<OcrSingleRunResult> Runs);

public sealed record OcrComparisonReport(
    DateTimeOffset GeneratedAtUtc,
    int SampleCount,
    IReadOnlyList<OcrEngineSummary> Engines);

public interface IOcrEngineAdapter
{
    string EngineName { get; }
    bool IsAvailable(out string? unavailableReason);
    Task<(string Text, long PeakWorkingSetBytes)> RecognizeAsync(string imagePath, CancellationToken cancellationToken);
}

public static class OcrMetricsCalculator
{
    /// <summary>
    /// 计算字符错误率（Character Error Rate = LevenshteinDistance / ReferenceLength）。
    /// </summary>
    public static double ComputeCer(string reference, string hypothesis)
    {
        var refNorm = Normalize(reference);
        var hypNorm = Normalize(hypothesis);

        if (refNorm.Length == 0)
        {
            return hypNorm.Length == 0 ? 0.0 : 1.0;
        }

        int distance = LevenshteinDistance(refNorm, hypNorm);
        return Math.Round((double)distance / refNorm.Length, 4);
    }

    public static double Percentile(IReadOnlyList<double> sortedValues, double percentile)
    {
        if (sortedValues.Count == 0)
        {
            return 0.0;
        }

        if (sortedValues.Count == 1)
        {
            return Math.Round(sortedValues[0], 2);
        }

        var clamped = Math.Clamp(percentile, 0.0, 1.0);
        var rank = clamped * (sortedValues.Count - 1);
        int lower = (int)Math.Floor(rank);
        int upper = (int)Math.Ceiling(rank);
        if (lower == upper)
        {
            return Math.Round(sortedValues[lower], 2);
        }

        var weight = rank - lower;
        return Math.Round(sortedValues[lower] + (sortedValues[upper] - sortedValues[lower]) * weight, 2);
    }

    private static string Normalize(string text) =>
        string.Concat(text.Where(ch => !char.IsWhiteSpace(ch)));

    private static int LevenshteinDistance(string a, string b)
    {
        var prev = new int[b.Length + 1];
        var curr = new int[b.Length + 1];

        for (int j = 0; j <= b.Length; j++)
        {
            prev[j] = j;
        }

        for (int i = 1; i <= a.Length; i++)
        {
            curr[0] = i;
            for (int j = 1; j <= b.Length; j++)
            {
                int cost = a[i - 1] == b[j - 1] ? 0 : 1;
                curr[j] = Math.Min(
                    Math.Min(curr[j - 1] + 1, prev[j] + 1),
                    prev[j - 1] + cost);
            }

            (prev, curr) = (curr, prev);
        }

        return prev[b.Length];
    }
}

public static class OcrBenchmarkRunner
{
    private static readonly HashSet<string> SupportedExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".png", ".jpg", ".jpeg", ".bmp"
    };

    public static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase
    };

    public static IReadOnlyList<OcrBenchmarkSample> LoadSamples(string directory)
    {
        var files = Directory.EnumerateFiles(directory)
            .Where(f => SupportedExtensions.Contains(Path.GetExtension(f)))
            .OrderBy(f => f, StringComparer.OrdinalIgnoreCase);

        var list = new List<OcrBenchmarkSample>();
        foreach (var file in files)
        {
            var truthPath = Path.ChangeExtension(file, ".txt");
            var truth = File.Exists(truthPath) ? File.ReadAllText(truthPath) : null;
            list.Add(new OcrBenchmarkSample(Path.GetFileName(file), file, truth));
        }

        return list;
    }

    public static async Task<OcrComparisonReport> RunAsync(
        IEnumerable<IOcrEngineAdapter> adapters,
        IReadOnlyList<OcrBenchmarkSample> samples,
        CancellationToken cancellationToken = default)
    {
        var summaries = new List<OcrEngineSummary>();

        foreach (var adapter in adapters)
        {
            if (!adapter.IsAvailable(out var reason))
            {
                summaries.Add(new OcrEngineSummary(
                    EngineName: adapter.EngineName,
                    IsAvailable: false,
                    UnavailableReason: reason,
                    SamplesEvaluated: 0,
                    LatencyP50Ms: 0,
                    LatencyP95Ms: 0,
                    MeanCer: 0,
                    PeakWorkingSetMb: 0,
                    Runs: Array.Empty<OcrSingleRunResult>()));
                continue;
            }

            var runs = new List<OcrSingleRunResult>(samples.Count);
            foreach (var sample in samples)
            {
                var sw = Stopwatch.StartNew();
                try
                {
                    var (text, peakMem) = await adapter.RecognizeAsync(sample.ImagePath, cancellationToken);
                    sw.Stop();
                    double? cer = sample.GroundTruthText is not null
                        ? OcrMetricsCalculator.ComputeCer(sample.GroundTruthText, text)
                        : null;
                    runs.Add(new OcrSingleRunResult(
                        SampleName: sample.Name,
                        Succeeded: true,
                        LatencyMs: Math.Round(sw.Elapsed.TotalMilliseconds, 2),
                        Cer: cer,
                        PeakWorkingSetBytes: peakMem,
                        RecognizedText: text,
                        ErrorMessage: null));
                }
                catch (Exception ex)
                {
                    sw.Stop();
                    runs.Add(new OcrSingleRunResult(
                        SampleName: sample.Name,
                        Succeeded: false,
                        LatencyMs: Math.Round(sw.Elapsed.TotalMilliseconds, 2),
                        Cer: null,
                        PeakWorkingSetBytes: 0,
                        RecognizedText: string.Empty,
                        ErrorMessage: ex.Message));
                }
            }

            var latencies = runs.Where(r => r.Succeeded).Select(r => r.LatencyMs).OrderBy(x => x).ToList();
            var cers = runs.Where(r => r.Cer.HasValue).Select(r => r.Cer!.Value).ToList();
            var peakBytes = runs.Count > 0 ? runs.Max(r => r.PeakWorkingSetBytes) : 0;

            summaries.Add(new OcrEngineSummary(
                EngineName: adapter.EngineName,
                IsAvailable: true,
                UnavailableReason: null,
                SamplesEvaluated: latencies.Count,
                LatencyP50Ms: OcrMetricsCalculator.Percentile(latencies, 0.50),
                LatencyP95Ms: OcrMetricsCalculator.Percentile(latencies, 0.95),
                MeanCer: cers.Count > 0 ? Math.Round(cers.Average(), 4) : 0.0,
                PeakWorkingSetMb: Math.Round(peakBytes / (1024.0 * 1024.0), 2),
                Runs: runs));
        }

        return new OcrComparisonReport(DateTimeOffset.UtcNow, samples.Count, summaries);
    }
}

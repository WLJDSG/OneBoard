using OneBoard.App.Services;
using OneBoard.Benchmarks.Ocr;
using Xunit;

namespace OneBoard.Tests;

public sealed class MetricsAndContractTests
{
    [Fact]
    public void IdlePrivateMemoryBudget_Evaluates50MbBoundary()
    {
        Assert.True(StartupMetricsSampler.IsWithinIdleBudget(35L * 1024 * 1024));
        Assert.True(StartupMetricsSampler.IsWithinIdleBudget(50L * 1024 * 1024));
        Assert.False(StartupMetricsSampler.IsWithinIdleBudget(51L * 1024 * 1024));
    }

    [Fact]
    public void SingleInstanceGuard_BlocksDuplicateMutexInSameSession()
    {
        var uniqueName = $"Local\\OneBoard.Tests.{Guid.NewGuid():N}";
        using var first = new SingleInstanceGuard(uniqueName);
        using var second = new SingleInstanceGuard(uniqueName);

        Assert.True(first.IsPrimaryInstance);
        Assert.False(second.IsPrimaryInstance);
    }

    [Fact]
    public void OcrMetricsCalculator_ComputesCerAndPercentilesAccurately()
    {
        Assert.Equal(0.0, OcrMetricsCalculator.ComputeCer("OneBoard 截图", "OneBoard 截图"));
        Assert.True(OcrMetricsCalculator.ComputeCer("abcdef", "abcxef") > 0.15);

        double[] latencies = [10, 20, 30, 40, 50, 60, 70, 80, 90, 100];
        Assert.Equal(55.0, OcrMetricsCalculator.Percentile(latencies, 0.50));
        Assert.Equal(95.5, OcrMetricsCalculator.Percentile(latencies, 0.95));
    }

    [Fact]
    public void RapidOcrProcessAdapter_ReportsUnavailableWhenBinaryMissing()
    {
        var adapter = new RapidOcrProcessAdapter(null);
        Assert.False(adapter.IsAvailable(out var reason));
        Assert.False(string.IsNullOrWhiteSpace(reason));
    }
}

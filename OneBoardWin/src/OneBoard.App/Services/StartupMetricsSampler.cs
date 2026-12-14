using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json;

namespace OneBoard.App.Services;

/// <summary>
/// Phase 0 宿主空载性能与内存基线快照（对应《跨平台性能与资源管理规范》30–50MB 空载预算）。
/// </summary>
public sealed record HostBaselineSnapshot(
    DateTimeOffset CapturedAtUtc,
    string OsDescription,
    string ProcessArchitecture,
    string FrameworkDescription,
    double ProcessColdStartMs,
    double ManagedStartupMs,
    long PrivateMemoryBytes,
    double PrivateMemoryMb,
    long WorkingSetBytes,
    double WorkingSetMb,
    long ManagedHeapBytes,
    int HandleCount,
    int ThreadCount,
    bool WithinIdlePrivateMemoryBudget,
    IReadOnlyList<MonitorDpiSnapshot> Monitors);

public static class StartupMetricsSampler
{
    public const double IdlePrivateMemoryBudgetMaxMb = 50.0;

    public static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase
    };

    public static bool IsWithinIdleBudget(long privateMemoryBytes) =>
        BytesToMegabytes(privateMemoryBytes) <= IdlePrivateMemoryBudgetMaxMb;

    public static double BytesToMegabytes(long bytes) =>
        Math.Round(bytes / (1024.0 * 1024.0), 2);

    public static HostBaselineSnapshot Capture(double managedStartupMs)
    {
        using var process = Process.GetCurrentProcess();
        process.Refresh();

        var now = DateTimeOffset.UtcNow;
        double processColdStartMs;
        try
        {
            processColdStartMs = Math.Max(0, (DateTime.Now - process.StartTime).TotalMilliseconds);
        }
        catch (Exception)
        {
            processColdStartMs = managedStartupMs;
        }

        var privateBytes = process.PrivateMemorySize64;
        var workingSetBytes = process.WorkingSet64;
        var managedHeapBytes = GC.GetTotalMemory(forceFullCollection: false);
        var monitors = OperatingSystem.IsWindows()
            ? NativeDpiHelper.EnumerateMonitors()
            : Array.Empty<MonitorDpiSnapshot>();

        return new HostBaselineSnapshot(
            CapturedAtUtc: now,
            OsDescription: RuntimeInformation.OSDescription,
            ProcessArchitecture: RuntimeInformation.ProcessArchitecture.ToString(),
            FrameworkDescription: RuntimeInformation.FrameworkDescription,
            ProcessColdStartMs: Math.Round(processColdStartMs, 2),
            ManagedStartupMs: Math.Round(managedStartupMs, 2),
            PrivateMemoryBytes: privateBytes,
            PrivateMemoryMb: BytesToMegabytes(privateBytes),
            WorkingSetBytes: workingSetBytes,
            WorkingSetMb: BytesToMegabytes(workingSetBytes),
            ManagedHeapBytes: managedHeapBytes,
            HandleCount: process.HandleCount,
            ThreadCount: process.Threads.Count,
            WithinIdlePrivateMemoryBudget: IsWithinIdleBudget(privateBytes),
            Monitors: monitors);
    }
}

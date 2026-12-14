using System.Diagnostics;
using System.Net.NetworkInformation;

namespace OneBoard.App.Modules.SystemStatus;

public sealed record SystemMetricsSnapshot(
    double ProcessWorkingSetMb,
    long NetworkBytesReceived,
    long NetworkBytesSent,
    DateTimeOffset SampledAtUtc);

public sealed record ListeningPortEntry(
    int Port,
    string Protocol,
    string LocalAddress,
    int? ProcessId,
    string? ProcessName);

/// <summary>
/// 系统状态监控与端口进程急救箱（`lazy` 级）：
/// 严格遵守裁剪决议——Windows 端**不做 Apple 多设备电量**，仅保留本机网速/内存/端口监控。
/// </summary>
public sealed class SystemStatusService
{
    public bool SupportsAppleMultiDeviceBattery => false;

    public SystemMetricsSnapshot CaptureMetrics()
    {
        using var proc = Process.GetCurrentProcess();
        long rx = 0;
        long tx = 0;
        foreach (var nic in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (nic.OperationalStatus != OperationalStatus.Up ||
                nic.NetworkInterfaceType == NetworkInterfaceType.Loopback)
            {
                continue;
            }

            try
            {
                var stats = nic.GetIPStatistics();
                rx += stats.BytesReceived;
                tx += stats.BytesSent;
            }
            catch
            {
            }
        }

        return new SystemMetricsSnapshot(
            ProcessWorkingSetMb: Math.Round(proc.WorkingSet64 / (1024.0 * 1024.0), 2),
            NetworkBytesReceived: rx,
            NetworkBytesSent: tx,
            SampledAtUtc: DateTimeOffset.UtcNow);
    }

    public IReadOnlyList<ListeningPortEntry> ListActiveTcpListeners(int? filterPort = null)
    {
        var endpoints = IPGlobalProperties.GetIPGlobalProperties().GetActiveTcpListeners();
        var results = new List<ListeningPortEntry>();
        foreach (var ep in endpoints)
        {
            if (filterPort.HasValue && ep.Port != filterPort.Value)
            {
                continue;
            }

            results.Add(new ListeningPortEntry(ep.Port, "TCP", ep.Address.ToString(), null, null));
        }

        return results.OrderBy(r => r.Port).ToArray();
    }
}

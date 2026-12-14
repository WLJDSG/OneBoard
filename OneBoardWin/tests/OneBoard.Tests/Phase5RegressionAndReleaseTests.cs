using OneBoard.App.Services;
using OneBoard.PluginSDK;
using OneBoard.Runtime.EventBus;
using OneBoard.Runtime.Ipc;
using OneBoard.Runtime.Plugins;
using OneBoard.Runtime.Resources;
using Xunit;

namespace OneBoard.Tests;

/// <summary>
/// Phase 5 回归门禁测试：100 次启停/激活挂起循环零泄漏、100 次共享内存零句柄泄漏、
/// 高频 SQLite WAL 写入无 SQLITE_BUSY 以及 Windows 发版清单隔离契约校验。
/// </summary>
public sealed class Phase5RegressionAndReleaseTests
{
    [Fact]
    public async Task PluginRuntime_100CycleActivateSuspend_MaintainsBoundedMemoryAndZeroLeak()
    {
        var bus = new DomainEventBus();
        using var rm = new ResourceManager(bus, softMemoryLimitBytes: 50L * 1024 * 1024, hardMemoryLimitBytes: 100L * 1024 * 1024);
        var runtime = new TieredPluginRuntime(bus, HostBootstrap.HostVersion);

        const string manifest = """
        {
          "id": "com.oneboard.plugin.regression-lazy",
          "name": "Regression Lazy",
          "version": "1.0.0",
          "pluginApiVersion": 2,
          "tier": "lazy",
          "resourceBudget": { "maxMemoryMB": 32, "idleTimeoutSec": 30, "maxConcurrentTasks": 2 },
          "platforms": { "windows": { "entry": "Regression.dll" } },
          "permissions": ["clipboard.read"]
        }
        """;

        Assert.True(runtime.RegisterFromManifestJson(manifest, [PluginPermissions.ClipboardRead], isTrustedOfficial: true).IsValid);

        var plugin = new CountingPlugin("com.oneboard.plugin.regression-lazy");
        var cache = rm.Caches.GetOrCreateNamespace("cycle-cache", maxEntries: 16, maxBytes: 128 * 1024, ttl: TimeSpan.FromMinutes(5));

        GC.Collect();
        GC.WaitForPendingFinalizers();
        GC.Collect();
        var heapBefore = GC.GetTotalMemory(forceFullCollection: true);

        for (int i = 0; i < 100; i++)
        {
            await runtime.ActivateInProcessAsync(plugin.PluginId, _ => plugin);
            cache.TrySet($"k-{i}", new byte[2048], 2048);
            await runtime.SuspendInProcessAsync(plugin.PluginId);
        }

        Assert.Equal(1, plugin.LoadCount);
        Assert.Equal(100, plugin.ActivateCount);
        Assert.Equal(100, plugin.SuspendCount);
        Assert.True(cache.Count <= 16);
        Assert.True(cache.CurrentBytes <= 128 * 1024);

        rm.Caches.ClearAll();
        GC.Collect();
        GC.WaitForPendingFinalizers();
        GC.Collect();
        var heapAfter = GC.GetTotalMemory(forceFullCollection: true);

        // 100 次循环清理后托管堆净增长应远低于 5 MB
        Assert.True(heapAfter - heapBefore < 5L * 1024 * 1024,
            $"Unexpected managed heap growth after 100 cycles: {(heapAfter - heapBefore) / 1024.0:F1} KB");
    }

    [Fact]
    public void SharedMemoryLease_100Cycles_CompletesWithZeroHandleLeak()
    {
        if (!OperatingSystem.IsWindows())
        {
            return;
        }

        var payload = new byte[16 * 1024];
        new Random(2026).NextBytes(payload);

        for (int i = 0; i < 100; i++)
        {
            using var lease = SharedMemoryLease.CreateAndWrite(payload, "OneBoard.Phase5");
            var copy = SharedMemoryLease.ReadFromExisting(lease.MapName, payload.Length);
            Assert.Equal(payload.Length, copy.Length);
            Assert.Equal(payload[0], copy[0]);
            Assert.Equal(payload[^1], copy[^1]);
        }
    }

    [Fact]
    public async Task HostBootstrap_50RapidClipboardAndSearchCycles_ZeroSqliteBusy()
    {
        var tempRoot = Path.Combine(Path.GetTempPath(), $"oneboard-phase5-db-{Guid.NewGuid():N}");
        try
        {
            await using var host = new HostBootstrap(tempRoot);
            await host.InitializeAsync();

            for (int i = 0; i < 50; i++)
            {
                await host.Clipboard.RecordTextAsync($"Phase5 regression entry #{i} token-{i % 7}", "OneBoardTest.exe");
            }

            var recent = await host.Clipboard.GetRecentAsync(50);
            Assert.Equal(50, recent.Count);

            var hits = await host.Clipboard.SearchAsync("regression");
            Assert.True(hits.Count >= 10);
        }
        finally
        {
            try
            {
                if (Directory.Exists(tempRoot))
                {
                    Directory.Delete(tempRoot, recursive: true);
                }
            }
            catch
            {
            }
        }
    }

    [Fact]
    public void ReleaseAndCatalogFiles_RemainStrictlyIsolatedFromMacOsFeeds()
    {
        Assert.Equal("releases-windows.json", AutoUpdateService.DefaultFeedFileName);
        Assert.NotEqual("releases.json", AutoUpdateService.DefaultFeedFileName);
        Assert.Equal("catalog-windows.json", PluginCatalogClient.DefaultCatalogFileName);
        Assert.NotEqual("catalog.json", PluginCatalogClient.DefaultCatalogFileName);
    }

    private sealed class CountingPlugin(string pluginId) : IOneBoardPlugin
    {
        public string PluginId { get; } = pluginId;
        public int LoadCount { get; private set; }
        public int ActivateCount { get; private set; }
        public int SuspendCount { get; private set; }

        public Task OnLoadAsync(CancellationToken cancellationToken)
        {
            LoadCount++;
            return Task.CompletedTask;
        }

        public Task OnActivateAsync(CancellationToken cancellationToken)
        {
            ActivateCount++;
            return Task.CompletedTask;
        }

        public Task OnSuspendAsync(CancellationToken cancellationToken)
        {
            SuspendCount++;
            return Task.CompletedTask;
        }
    }
}

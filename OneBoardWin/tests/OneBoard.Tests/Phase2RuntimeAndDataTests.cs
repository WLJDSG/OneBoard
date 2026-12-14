using OneBoard.Data.Database;
using OneBoard.Data.Search;
using OneBoard.Data.Storage;
using OneBoard.PluginSDK;
using OneBoard.Runtime.EventBus;
using OneBoard.Runtime.Ipc;
using OneBoard.Runtime.Plugins;
using OneBoard.Runtime.Resources;
using Xunit;

namespace OneBoard.Tests;

public sealed class Phase2RuntimeAndDataTests
{
    [Fact]
    public void BoundedCache_RejectsLargeObjectsOver256Kb_AndEnforcesCapacityAndTtl()
    {
        var manager = new BoundedCacheManager();
        var ns = manager.GetOrCreateNamespace("thumbnails", maxEntries: 2, maxBytes: 512 * 1024, ttl: TimeSpan.FromSeconds(10));
        var t0 = new DateTimeOffset(2026, 12, 14, 0, 0, 0, TimeSpan.Zero);

        // 超过 256 KB 的大对象必须被拒绝入驻常驻缓存
        Assert.False(ns.TrySet("huge", new byte[1], BlobStorage.LargeObjectThresholdBytes + 1, t0));

        Assert.True(ns.TrySet("k1", "v1", 1024, t0));
        Assert.True(ns.TrySet("k2", "v2", 1024, t0));
        Assert.True(ns.TrySet("k3", "v3", 1024, t0));

        // 超过 maxEntries=2，最老的 k1 已被淘汰
        Assert.Equal(2, ns.Count);
        Assert.False(ns.TryGet<string>("k1", out _, t0));
        Assert.True(ns.TryGet<string>("k2", out var v2, t0));
        Assert.Equal("v2", v2);

        // 超过 TTL 后自动失效
        var tExpired = t0 + TimeSpan.FromSeconds(11);
        Assert.False(ns.TryGet<string>("k2", out _, tExpired));
        Assert.Equal(1, ns.EvictExpired(tExpired));
        Assert.Equal(0, ns.Count);
    }

    [Fact]
    public void ResourceManager_MemoryPressure_ClearsCachesAndPublishesDomainEvent()
    {
        var bus = new DomainEventBus();
        DomainEvent? captured = null;
        using var sub = bus.Subscribe(DomainEventKind.ResourcePressure, evt => captured = evt);

        using var rm = new ResourceManager(
            eventBus: bus,
            softMemoryLimitBytes: 50L * 1024 * 1024,
            hardMemoryLimitBytes: 100L * 1024 * 1024);

        var cache = rm.Caches.GetOrCreateNamespace("preview", 8, 64 * 1024, TimeSpan.FromMinutes(5));
        Assert.True(cache.TrySet("item1", "hello", 128));
        Assert.Equal(128, rm.Caches.TotalResidentBytes);

        // 触发硬上限减压
        var level = rm.EvaluateAndRelieveMemoryPressure(120L * 1024 * 1024);
        Assert.Equal(MemoryPressureLevel.HardLimitExceeded, level);
        Assert.Equal(0, rm.Caches.TotalResidentBytes);
        Assert.NotNull(captured);
        Assert.Equal(nameof(MemoryPressureLevel.HardLimitExceeded), captured!.Metadata!["level"]);
    }

    [Fact]
    public void PowerManager_ThrottlesIndexingAndCaptureOnBatteryAndLock()
    {
        var power = new PowerManager();
        Assert.True(power.AllowBackgroundIndexing);
        Assert.True(power.AllowScreenMemoryCapture);
        Assert.Equal(TimeSpan.FromSeconds(5), power.RecommendedScreenMemoryInterval);

        power.UpdatePowerMode(PowerMode.Battery);
        Assert.False(power.AllowBackgroundIndexing);
        Assert.True(power.AllowScreenMemoryCapture);
        Assert.Equal(TimeSpan.FromSeconds(20), power.RecommendedScreenMemoryInterval);
        Assert.InRange(power.MaxLocalLlmThreads(8), 1, 2);

        power.UpdatePowerMode(PowerMode.ScreenLocked);
        Assert.False(power.AllowScreenMemoryCapture);
        Assert.Equal(Timeout.InfiniteTimeSpan, power.RecommendedScreenMemoryInterval);
    }

    [Fact]
    public async Task BoundedTaskScheduler_CoalesceKey_CancelsPreviousTask()
    {
        var scheduler = new BoundedTaskScheduler(new CpuScheduler(processorCount: 4), maxQueuedTasks: 4);
        var firstStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var firstCancelled = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);

        var task1 = scheduler.EnqueueAsync<int>(
            TaskPriorityClass.StandardAsync,
            async ct =>
            {
                firstStarted.TrySetResult();
                try
                {
                    await Task.Delay(TimeSpan.FromSeconds(5), ct);
                    return 1;
                }
                catch (OperationCanceledException)
                {
                    firstCancelled.TrySetResult(true);
                    throw;
                }
            },
            TimeSpan.FromSeconds(10),
            coalesceKey: "search-input");

        await firstStarted.Task;

        var result2 = await scheduler.EnqueueAsync<int>(
            TaskPriorityClass.StandardAsync,
            _ => Task.FromResult(2),
            TimeSpan.FromSeconds(5),
            coalesceKey: "search-input");

        Assert.Equal(2, result2);
        Assert.True(await firstCancelled.Task.WaitAsync(TimeSpan.FromSeconds(3)));
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => task1);
    }

    [Fact]
    public async Task SqliteConnectionManager_AppliesWalAndMigrations_AndSupportsFts5Search()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"oneboard-test-db-{Guid.NewGuid():N}");
        Directory.CreateDirectory(tempDir);
        var dbPath = Path.Combine(tempDir, "oneboard.db");

        try
        {
            await using var db = new SqliteConnectionManager(dbPath);
            await MigrationManager.ApplyCoreMigrationsAsync(db);
            // 幂等重复迁移不得报错
            await MigrationManager.ApplyCoreMigrationsAsync(db);

            var journalMode = await db.ExecuteReadAsync(async (conn, ct) =>
            {
                await using var cmd = conn.CreateCommand();
                cmd.CommandText = "PRAGMA journal_mode;";
                return (await cmd.ExecuteScalarAsync(ct))?.ToString();
            });
            Assert.Equal("wal", journalMode, ignoreCase: true);

            var fts = new FullTextSearchService(db);
            await fts.UpsertDocumentAsync("clip-1", "OneBoard cross platform Rust kernel", "Code.exe");
            await fts.UpsertDocumentAsync("clip-2", "Quarterly invoice PDF summary", "Acrobat.exe");

            var hits = await fts.SearchAsync("Rust kernel");
            Assert.Single(hits);
            Assert.Equal("clip-1", hits[0].Id);
            Assert.Equal("Code.exe", hits[0].SourceApp);

            await db.TrimPageCacheAsync();
        }
        finally
        {
            try
            {
                Directory.Delete(tempDir, recursive: true);
            }
            catch
            {
                // Windows SQLite 连接池释放后可能短暂占用句柄
            }
        }
    }

    [Fact]
    public async Task BlobStorage_PutGetDelete_DeduplicatesBySha256()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"oneboard-test-blob-{Guid.NewGuid():N}");
        try
        {
            var storage = new BlobStorage(tempDir);
            var payload = new byte[300 * 1024];
            new Random(42).NextBytes(payload);
            Assert.True(BlobStorage.ShouldOffloadToBlob(payload.Length));

            var d1 = await storage.PutAsync(payload);
            var d2 = await storage.PutAsync(payload);
            Assert.Equal(d1.Sha256, d2.Sha256);
            Assert.Equal(payload.Length, d1.ByteSize);

            var loaded = await storage.GetAsync(d1.Sha256);
            Assert.NotNull(loaded);
            Assert.Equal(payload, loaded);

            Assert.True(storage.DeleteIfExists(d1.Sha256));
            Assert.Null(await storage.GetAsync(d1.Sha256));
        }
        finally
        {
            if (Directory.Exists(tempDir))
            {
                Directory.Delete(tempDir, recursive: true);
            }
        }
    }

    [Fact]
    public async Task TieredPluginRuntime_EnforcesLazyLifecycle_AndBlocksUntrustedHighRiskInProcess()
    {
        var bus = new DomainEventBus();
        var runtime = new TieredPluginRuntime(bus, currentHostVersion: "0.2.0");

        const string untrustedShellManifest = """
        {
          "id": "com.thirdparty.danger",
          "name": "Danger Plugin",
          "version": "1.0.0",
          "pluginApiVersion": 2,
          "tier": "lazy",
          "platforms": { "windows": { "entry": "danger.dll" } },
          "permissions": ["shell"]
        }
        """;

        var badResult = runtime.RegisterFromManifestJson(
            untrustedShellManifest,
            grantedPermissions: [PluginPermissions.Shell],
            isTrustedOfficial: false);
        Assert.False(badResult.IsValid);

        const string lazyManifest = """
        {
          "id": "com.oneboard.plugin.text-tools",
          "name": "Text Tools",
          "version": "1.0.0",
          "pluginApiVersion": 2,
          "tier": "lazy",
          "resourceBudget": { "maxMemoryMB": 48, "idleTimeoutSec": 30, "maxConcurrentTasks": 2 },
          "platforms": { "windows": { "entry": "TextTools.dll" } },
          "permissions": ["clipboard.read", "future.unknown.permission"]
        }
        """;

        var okResult = runtime.RegisterFromManifestJson(
            lazyManifest,
            grantedPermissions: [PluginPermissions.ClipboardRead],
            isTrustedOfficial: true);
        Assert.True(okResult.IsValid);
        Assert.Equal(PluginLifecycleState.Registered, runtime.GetState("com.oneboard.plugin.text-tools"));

        var dummy = new DummyPlugin("com.oneboard.plugin.text-tools");
        await runtime.ActivateInProcessAsync("com.oneboard.plugin.text-tools", _ => dummy);
        Assert.Equal(PluginLifecycleState.Active, runtime.GetState("com.oneboard.plugin.text-tools"));
        Assert.Equal(1, dummy.LoadCount);
        Assert.Equal(1, dummy.ActivateCount);

        await runtime.SuspendInProcessAsync("com.oneboard.plugin.text-tools");
        Assert.Equal(PluginLifecycleState.Suspended, runtime.GetState("com.oneboard.plugin.text-tools"));
        Assert.Equal(1, dummy.SuspendCount);
    }

    [Fact]
    public void SharedMemoryLease_RoundTripsPayloadZeroCopy()
    {
        if (!OperatingSystem.IsWindows())
        {
            return;
        }

        var payload = new byte[4096];
        for (int i = 0; i < payload.Length; i++)
        {
            payload[i] = (byte)(i % 251);
        }

        using var lease = SharedMemoryLease.CreateAndWrite(payload, "OneBoard.Test");
        var readBack = SharedMemoryLease.ReadFromExisting(lease.MapName, payload.Length);
        Assert.Equal(payload, readBack);
    }

    private sealed class DummyPlugin(string pluginId) : IOneBoardPlugin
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

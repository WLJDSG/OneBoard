using System.Collections.Concurrent;
using System.Diagnostics;
using System.Runtime.InteropServices;
using OneBoard.Data.Storage;
using OneBoard.Runtime.EventBus;

namespace OneBoard.Runtime.Resources;

public enum TaskPriorityClass
{
    ForegroundInteractive = 0,
    StandardAsync = 1,
    BackgroundHeavy = 2
}

public enum PowerMode
{
    AcPower,
    Battery,
    BatterySaver,
    ScreenLocked
}

public enum MemoryPressureLevel
{
    Normal,
    SoftLimitExceeded,
    HardLimitExceeded
}

/// <summary>1. CpuScheduler：按优先级分级限制并发度，禁止后台重型任务与前台抢占 CPU。</summary>
public sealed class CpuScheduler
{
    public int StandardAsyncConcurrency { get; }
    public int BackgroundHeavyConcurrency { get; }

    private readonly SemaphoreSlim _standardGate;
    private readonly SemaphoreSlim _backgroundGate;

    public CpuScheduler(int? processorCount = null)
    {
        var cores = Math.Max(1, processorCount ?? Environment.ProcessorCount);
        StandardAsyncConcurrency = Math.Clamp(cores / 2, 1, 4);
        BackgroundHeavyConcurrency = Math.Clamp(cores / 4, 1, 2);
        _standardGate = new SemaphoreSlim(StandardAsyncConcurrency, StandardAsyncConcurrency);
        _backgroundGate = new SemaphoreSlim(BackgroundHeavyConcurrency, BackgroundHeavyConcurrency);
    }

    public async Task<T> RunAsync<T>(
        TaskPriorityClass priority,
        Func<CancellationToken, Task<T>> work,
        CancellationToken cancellationToken)
    {
        if (priority == TaskPriorityClass.ForegroundInteractive)
        {
            return await work(cancellationToken);
        }

        var gate = priority == TaskPriorityClass.StandardAsync ? _standardGate : _backgroundGate;
        await gate.WaitAsync(cancellationToken);
        try
        {
            return await Task.Run(() => work(cancellationToken), cancellationToken);
        }
        finally
        {
            gate.Release();
        }
    }
}

/// <summary>2. BoundedCacheManager：强制所有缓存命名空间声明容量/字节/TTL 上限，拒绝 >256KB 大对象入驻常驻内存。</summary>
public sealed class BoundedCacheManager
{
    private readonly ConcurrentDictionary<string, BoundedCacheNamespace> _namespaces = new(StringComparer.Ordinal);

    public BoundedCacheNamespace GetOrCreateNamespace(string name, int maxEntries, long maxBytes, TimeSpan ttl)
    {
        return _namespaces.GetOrAdd(name, _ => new BoundedCacheNamespace(name, maxEntries, maxBytes, ttl));
    }

    public int EvictAllExpired(DateTimeOffset? now = null)
    {
        var timestamp = now ?? DateTimeOffset.UtcNow;
        int total = 0;
        foreach (var ns in _namespaces.Values)
        {
            total += ns.EvictExpired(timestamp);
        }

        return total;
    }

    public void ClearAll()
    {
        foreach (var ns in _namespaces.Values)
        {
            ns.Clear();
        }
    }

    public long TotalResidentBytes => _namespaces.Values.Sum(n => n.CurrentBytes);
}

public sealed class BoundedCacheNamespace
{
    private readonly object _sync = new();
    private readonly Dictionary<string, Entry> _map = new(StringComparer.Ordinal);
    private readonly LinkedList<string> _order = new();

    public string Name { get; }
    public int MaxEntries { get; }
    public long MaxBytes { get; }
    public TimeSpan Ttl { get; }
    public long CurrentBytes { get; private set; }

    public int Count
    {
        get
        {
            lock (_sync)
            {
                return _map.Count;
            }
        }
    }

    public BoundedCacheNamespace(string name, int maxEntries, long maxBytes, TimeSpan ttl)
    {
        if (maxEntries <= 0) throw new ArgumentOutOfRangeException(nameof(maxEntries));
        if (maxBytes <= 0) throw new ArgumentOutOfRangeException(nameof(maxBytes));
        if (ttl <= TimeSpan.Zero) throw new ArgumentOutOfRangeException(nameof(ttl));

        Name = name;
        MaxEntries = maxEntries;
        MaxBytes = maxBytes;
        Ttl = ttl;
    }

    public bool TrySet(string key, object value, long byteSize, DateTimeOffset? now = null)
    {
        // 硬红线：超过 256 KB 的大对象严禁入驻常驻内存缓存，必须落盘 BlobStorage
        if (BlobStorage.ShouldOffloadToBlob(byteSize) || byteSize > MaxBytes || byteSize < 0)
        {
            return false;
        }

        var ts = now ?? DateTimeOffset.UtcNow;
        lock (_sync)
        {
            EvictExpiredLocked(ts);
            if (_map.Remove(key, out var existing))
            {
                CurrentBytes -= existing.ByteSize;
                _order.Remove(existing.Node);
            }

            while (_map.Count >= MaxEntries || CurrentBytes + byteSize > MaxBytes)
            {
                if (_order.First is null)
                {
                    break;
                }

                var oldestKey = _order.First.Value;
                _order.RemoveFirst();
                if (_map.Remove(oldestKey, out var evicted))
                {
                    CurrentBytes -= evicted.ByteSize;
                }
            }

            var node = _order.AddLast(key);
            _map[key] = new Entry(value, byteSize, ts + Ttl, node);
            CurrentBytes += byteSize;
            return true;
        }
    }

    public bool TryGet<T>(string key, out T? value, DateTimeOffset? now = null)
    {
        var ts = now ?? DateTimeOffset.UtcNow;
        lock (_sync)
        {
            if (_map.TryGetValue(key, out var entry))
            {
                if (entry.ExpiresAtUtc <= ts)
                {
                    _map.Remove(key);
                    _order.Remove(entry.Node);
                    CurrentBytes -= entry.ByteSize;
                    value = default;
                    return false;
                }

                if (entry.Value is T typed)
                {
                    value = typed;
                    return true;
                }
            }

            value = default;
            return false;
        }
    }

    public int EvictExpired(DateTimeOffset now)
    {
        lock (_sync)
        {
            return EvictExpiredLocked(now);
        }
    }

    public void Clear()
    {
        lock (_sync)
        {
            _map.Clear();
            _order.Clear();
            CurrentBytes = 0;
        }
    }

    private int EvictExpiredLocked(DateTimeOffset now)
    {
        int removed = 0;
        var current = _order.First;
        while (current is not null)
        {
            var next = current.Next;
            var key = current.Value;
            if (_map.TryGetValue(key, out var entry) && entry.ExpiresAtUtc <= now)
            {
                _map.Remove(key);
                _order.Remove(current);
                CurrentBytes -= entry.ByteSize;
                removed++;
            }

            current = next;
        }

        return removed;
    }

    private sealed record Entry(object Value, long ByteSize, DateTimeOffset ExpiresAtUtc, LinkedListNode<string> Node);
}

/// <summary>3. BoundedTaskScheduler：有界任务队列 + CoalesceKey 合并取消旧任务 + 超时控制。</summary>
public sealed class BoundedTaskScheduler
{
    private readonly CpuScheduler _cpu;
    private readonly SemaphoreSlim _queueSlots;
    private readonly ConcurrentDictionary<string, CancellationTokenSource> _coalesceTokens = new(StringComparer.Ordinal);

    public int MaxQueuedTasks { get; }

    public BoundedTaskScheduler(CpuScheduler cpu, int maxQueuedTasks = 64)
    {
        if (maxQueuedTasks <= 0) throw new ArgumentOutOfRangeException(nameof(maxQueuedTasks));
        _cpu = cpu;
        MaxQueuedTasks = maxQueuedTasks;
        _queueSlots = new SemaphoreSlim(maxQueuedTasks, maxQueuedTasks);
    }

    public async Task<T> EnqueueAsync<T>(
        TaskPriorityClass priority,
        Func<CancellationToken, Task<T>> work,
        TimeSpan timeout,
        string? coalesceKey = null,
        CancellationToken cancellationToken = default)
    {
        if (!_queueSlots.Wait(0))
        {
            throw new InvalidOperationException(
                $"Task queue backpressure limit ({MaxQueuedTasks}) reached.");
        }

        CancellationTokenSource? ownedCts = null;
        try
        {
            ownedCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            ownedCts.CancelAfter(timeout);

            if (!string.IsNullOrEmpty(coalesceKey))
            {
                _coalesceTokens.AddOrUpdate(
                    coalesceKey,
                    ownedCts,
                    (_, previous) =>
                    {
                        try
                        {
                            previous.Cancel();
                        }
                        catch (ObjectDisposedException)
                        {
                        }

                        return ownedCts;
                    });
            }

            return await _cpu.RunAsync(priority, work, ownedCts.Token);
        }
        finally
        {
            if (!string.IsNullOrEmpty(coalesceKey) && ownedCts is not null)
            {
                _coalesceTokens.TryRemove(new KeyValuePair<string, CancellationTokenSource>(coalesceKey, ownedCts));
            }

            ownedCts?.Dispose();
            _queueSlots.Release();
        }
    }
}

/// <summary>4. PowerManager：电池供电与锁屏息屏自动降级控制器。</summary>
public sealed class PowerManager
{
    private volatile int _mode = (int)PowerMode.AcPower;

    public PowerMode CurrentMode => (PowerMode)_mode;

    public void UpdatePowerMode(PowerMode mode) => Interlocked.Exchange(ref _mode, (int)mode);

    public bool AllowBackgroundIndexing => CurrentMode == PowerMode.AcPower;

    public bool AllowScreenMemoryCapture => CurrentMode is PowerMode.AcPower or PowerMode.Battery;

    public TimeSpan RecommendedScreenMemoryInterval => CurrentMode switch
    {
        PowerMode.AcPower => TimeSpan.FromSeconds(5),
        PowerMode.Battery => TimeSpan.FromSeconds(20),
        _ => Timeout.InfiniteTimeSpan
    };

    public int MaxLocalLlmThreads(int logicalCores) => CurrentMode switch
    {
        PowerMode.AcPower => Math.Max(1, logicalCores / 2),
        PowerMode.Battery => Math.Clamp(logicalCores / 4, 1, 2),
        _ => 1
    };
}

/// <summary>5. EngineProcessManager：独立引擎子进程按需启停、空闲 TTL 退出与 Windows Job Object 零僵尸保障。</summary>
public sealed class EngineProcessManager : IDisposable
{
    private readonly ConcurrentDictionary<string, ManagedEngine> _engines = new(StringComparer.Ordinal);
    private readonly nint _jobHandle;
    private bool _disposed;

    public EngineProcessManager()
    {
        _jobHandle = OperatingSystem.IsWindows() ? CreateKillOnCloseJobObject() : nint.Zero;
    }

    public int RunningEngineCount => _engines.Values.Count(e => !e.Process.HasExited);

    public Process StartOrTouch(string engineId, ProcessStartInfo startInfo, TimeSpan idleTimeout)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (idleTimeout <= TimeSpan.Zero)
        {
            throw new ArgumentOutOfRangeException(nameof(idleTimeout));
        }

        if (_engines.TryGetValue(engineId, out var existing) && !existing.Process.HasExited)
        {
            existing.Touch();
            return existing.Process;
        }

        var proc = Process.Start(startInfo)
            ?? throw new InvalidOperationException($"Failed to launch isolated engine '{engineId}'.");

        if (OperatingSystem.IsWindows() && _jobHandle != nint.Zero)
        {
            AssignProcessToJobObject(_jobHandle, proc.Handle);
        }

        var managed = new ManagedEngine(engineId, proc, idleTimeout);
        _engines[engineId] = managed;
        return proc;
    }

    public int ReapIdleEngines(DateTimeOffset? now = null)
    {
        var ts = now ?? DateTimeOffset.UtcNow;
        int reaped = 0;
        foreach (var kv in _engines.ToArray())
        {
            if (kv.Value.Process.HasExited || ts - kv.Value.LastActivityUtc >= kv.Value.IdleTimeout)
            {
                if (StopEngine(kv.Key))
                {
                    reaped++;
                }
            }
        }

        return reaped;
    }

    public bool StopEngine(string engineId)
    {
        if (!_engines.TryRemove(engineId, out var managed))
        {
            return false;
        }

        try
        {
            if (!managed.Process.HasExited)
            {
                managed.Process.Kill(entireProcessTree: true);
                managed.Process.WaitForExit(2000);
            }
        }
        catch
        {
            // 进程可能已自行退出
        }
        finally
        {
            managed.Process.Dispose();
        }

        return true;
    }

    public void Dispose()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;
        foreach (var id in _engines.Keys.ToArray())
        {
            StopEngine(id);
        }

        if (_jobHandle != nint.Zero)
        {
            CloseHandle(_jobHandle);
        }
    }

    private sealed class ManagedEngine(string id, Process process, TimeSpan idleTimeout)
    {
        public string Id { get; } = id;
        public Process Process { get; } = process;
        public TimeSpan IdleTimeout { get; } = idleTimeout;
        public DateTimeOffset LastActivityUtc { get; private set; } = DateTimeOffset.UtcNow;

        public void Touch() => LastActivityUtc = DateTimeOffset.UtcNow;
    }

    #region Windows Job Object P/Invoke (JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE)

    private const int JobObjectExtendedLimitInformation = 9;
    private const uint JobObjectLimitKillOnJobClose = 0x00002000;

    [StructLayout(LayoutKind.Sequential)]
    private struct IoCounters
    {
        public ulong ReadOperationCount;
        public ulong WriteOperationCount;
        public ulong OtherOperationCount;
        public ulong ReadTransferCount;
        public ulong WriteTransferCount;
        public ulong OtherTransferCount;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct JobObjectBasicLimitInformation
    {
        public long PerProcessUserTimeLimit;
        public long PerJobUserTimeLimit;
        public uint LimitFlags;
        public nuint MinimumWorkingSetSize;
        public nuint MaximumWorkingSetSize;
        public uint ActiveProcessLimit;
        public nuint Affinity;
        public uint PriorityClass;
        public uint SchedulingClass;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct JobObjectExtendedLimitInformationStruct
    {
        public JobObjectBasicLimitInformation BasicLimitInformation;
        public IoCounters IoInfo;
        public nuint ProcessMemoryLimit;
        public nuint JobMemoryLimit;
        public nuint PeakProcessMemoryUsed;
        public nuint PeakJobMemoryUsed;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    private static extern nint CreateJobObjectW(nint lpJobAttributes, string? lpName);

    [DllImport("kernel32.dll")]
    private static extern bool SetInformationJobObject(
        nint hJob,
        int infoType,
        ref JobObjectExtendedLimitInformationStruct lpJobObjectInfo,
        uint cbJobObjectInfoLength);

    [DllImport("kernel32.dll")]
    private static extern bool AssignProcessToJobObject(nint hJob, nint hProcess);

    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(nint hObject);

    private static nint CreateKillOnCloseJobObject()
    {
        var handle = CreateJobObjectW(nint.Zero, null);
        if (handle == nint.Zero)
        {
            return nint.Zero;
        }

        var info = new JobObjectExtendedLimitInformationStruct
        {
            BasicLimitInformation = new JobObjectBasicLimitInformation
            {
                LimitFlags = JobObjectLimitKillOnJobClose
            }
        };

        SetInformationJobObject(
            handle,
            JobObjectExtendedLimitInformation,
            ref info,
            (uint)Marshal.SizeOf<JobObjectExtendedLimitInformationStruct>());

        return handle;
    }

    #endregion
}

/// <summary>6. MemoryManager：监测内存水位并联动 ResourcePressure 广播、缓存清理与子进程回收。</summary>
public sealed class MemoryManager
{
    public long SoftLimitBytes { get; }
    public long HardLimitBytes { get; }

    public MemoryManager(long softLimitBytes = 100L * 1024 * 1024, long hardLimitBytes = 180L * 1024 * 1024)
    {
        if (softLimitBytes <= 0 || hardLimitBytes <= softLimitBytes)
        {
            throw new ArgumentException("HardLimitBytes must be greater than SoftLimitBytes > 0.");
        }

        SoftLimitBytes = softLimitBytes;
        HardLimitBytes = hardLimitBytes;
    }

    public MemoryPressureLevel Evaluate(long privateMemoryBytes)
    {
        if (privateMemoryBytes >= HardLimitBytes) return MemoryPressureLevel.HardLimitExceeded;
        if (privateMemoryBytes >= SoftLimitBytes) return MemoryPressureLevel.SoftLimitExceeded;
        return MemoryPressureLevel.Normal;
    }
}

/// <summary>宿主唯一资源与功耗调度总控（整合六大子系统）。</summary>
public sealed class ResourceManager : IDisposable
{
    public DomainEventBus EventBus { get; }
    public CpuScheduler Cpu { get; }
    public MemoryManager Memory { get; }
    public BoundedTaskScheduler Tasks { get; }
    public EngineProcessManager Processes { get; }
    public BoundedCacheManager Caches { get; }
    public PowerManager Power { get; }

    public ResourceManager(
        DomainEventBus? eventBus = null,
        long softMemoryLimitBytes = 100L * 1024 * 1024,
        long hardMemoryLimitBytes = 180L * 1024 * 1024,
        int maxQueuedTasks = 64)
    {
        EventBus = eventBus ?? new DomainEventBus();
        Cpu = new CpuScheduler();
        Memory = new MemoryManager(softMemoryLimitBytes, hardMemoryLimitBytes);
        Tasks = new BoundedTaskScheduler(Cpu, maxQueuedTasks);
        Processes = new EngineProcessManager();
        Caches = new BoundedCacheManager();
        Power = new PowerManager();
    }

    /// <summary>根据当前 Private Bytes 触发分级减压：清过期缓存 → 回收空闲引擎 → 广播 ResourcePressure。</summary>
    public MemoryPressureLevel EvaluateAndRelieveMemoryPressure(long observedPrivateBytes)
    {
        var level = Memory.Evaluate(observedPrivateBytes);
        if (level == MemoryPressureLevel.Normal)
        {
            return level;
        }

        Caches.EvictAllExpired();
        Processes.ReapIdleEngines();

        if (level == MemoryPressureLevel.HardLimitExceeded)
        {
            Caches.ClearAll();
            GC.Collect(2, GCCollectionMode.Optimized, blocking: false);
        }

        EventBus.Publish(new DomainEvent(
            DomainEventKind.ResourcePressure,
            nameof(ResourceManager),
            DateTimeOffset.UtcNow,
            new Dictionary<string, string>
            {
                ["level"] = level.ToString(),
                ["observedPrivateBytes"] = observedPrivateBytes.ToString()
            }));

        return level;
    }

    public void Dispose()
    {
        Processes.Dispose();
        Caches.ClearAll();
    }
}

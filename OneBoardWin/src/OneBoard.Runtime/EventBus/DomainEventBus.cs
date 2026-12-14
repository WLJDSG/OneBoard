using System.Collections.Concurrent;

namespace OneBoard.Runtime.EventBus;

/// <summary>跨平台统一领域事件名（与 macOS DomainEventBus 与 CoreRust 对齐）。</summary>
public enum DomainEventKind
{
    ClipboardChanged,
    ScreenshotCaptured,
    PluginActivated,
    ResourcePressure,
    NetworkCaptured,
    TaskCompleted
}

public sealed record DomainEvent(
    DomainEventKind Kind,
    string Source,
    DateTimeOffset OccurredAtUtc,
    IReadOnlyDictionary<string, string>? Metadata = null);

/// <summary>线程安全的宿主领域事件总线，支持可释放订阅句柄以防视图销毁后发生委托泄漏。</summary>
public sealed class DomainEventBus
{
    private readonly ConcurrentDictionary<DomainEventKind, ConcurrentDictionary<Guid, Action<DomainEvent>>> _handlers = new();

    public IDisposable Subscribe(DomainEventKind kind, Action<DomainEvent> handler)
    {
        ArgumentNullException.ThrowIfNull(handler);
        var id = Guid.NewGuid();
        var bucket = _handlers.GetOrAdd(kind, _ => new ConcurrentDictionary<Guid, Action<DomainEvent>>());
        bucket[id] = handler;
        return new Subscription(() => bucket.TryRemove(id, out _));
    }

    public int Publish(DomainEvent evt)
    {
        if (!_handlers.TryGetValue(evt.Kind, out var bucket) || bucket.IsEmpty)
        {
            return 0;
        }

        int delivered = 0;
        foreach (var handler in bucket.Values)
        {
            try
            {
                handler(evt);
                delivered++;
            }
            catch
            {
                // 单一订阅者异常不得阻断宿主事件分发
            }
        }

        return delivered;
    }

    private sealed class Subscription(Action onDispose) : IDisposable
    {
        private int _disposed;

        public void Dispose()
        {
            if (Interlocked.Exchange(ref _disposed, 1) == 0)
            {
                onDispose();
            }
        }
    }
}

namespace OneBoard.App.Services;

/// <summary>
/// 进程级单实例互斥锁，防止同一用户会话重复启动多个 OneBoard 宿主实例。
/// </summary>
public sealed class SingleInstanceGuard : IDisposable
{
    private readonly Mutex _mutex;
    private bool _disposed;

    public bool IsPrimaryInstance { get; }

    public SingleInstanceGuard(string mutexName)
    {
        if (string.IsNullOrWhiteSpace(mutexName))
        {
            throw new ArgumentException("Mutex name cannot be empty.", nameof(mutexName));
        }

        _mutex = new Mutex(initiallyOwned: true, name: mutexName, out var createdNew);
        IsPrimaryInstance = createdNew;
    }

    public void Dispose()
    {
        if (_disposed)
        {
            return;
        }

        if (IsPrimaryInstance)
        {
            try
            {
                _mutex.ReleaseMutex();
            }
            catch (ApplicationException)
            {
                // 跨线程析构时忽略所有权异常，由 OS 回收内核句柄
            }
        }

        _mutex.Dispose();
        _disposed = true;
    }
}

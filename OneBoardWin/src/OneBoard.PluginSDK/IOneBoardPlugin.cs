namespace OneBoard.PluginSDK;

/// <summary>务实三级插件生命周期状态。</summary>
public enum PluginLifecycleState
{
    Registered,
    Loaded,
    Active,
    Suspended,
    ProcessRunning,
    Terminated
}

/// <summary>Windows 原生进程内插件（hot / lazy）统一契约接口。</summary>
public interface IOneBoardPlugin
{
    string PluginId { get; }
    Task OnLoadAsync(CancellationToken cancellationToken);
    Task OnActivateAsync(CancellationToken cancellationToken);

    /// <summary>关闭窗口后释放 View/ViewModel、位图与临时缓存（不强行卸载进程内 UI DLL）。</summary>
    Task OnSuspendAsync(CancellationToken cancellationToken);
}

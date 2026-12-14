using System.Collections.Concurrent;
using System.Text.Json;
using OneBoard.PluginSDK;
using OneBoard.Runtime.EventBus;

namespace OneBoard.Runtime.Plugins;

public sealed class RegisteredPluginRecord
{
    public required PluginManifestV2 Manifest { get; init; }
    public required PluginPermissionGuard PermissionGuard { get; init; }
    public PluginLifecycleState State { get; internal set; } = PluginLifecycleState.Registered;
    public IOneBoardPlugin? Instance { get; internal set; }
    public DateTimeOffset LastActiveAtUtc { get; internal set; } = DateTimeOffset.UtcNow;
}

/// <summary>
/// 务实三级按需插件运行时：
/// - 启动仅扫描 manifest.json（零动态库加载），不支持 Windows 的插件自动跳过；
/// - `hot`：仅预热轻量监听，关闭窗口销毁 UI；
/// - `lazy`：首次触发加载，关闭窗口释放视图与有界缓存（不做易崩溃的进程内 UI DLL 强卸载）；
/// - `isolatedProcess`：重型引擎与高危第三方插件强制独立子进程，停止/空闲超时退出 100% 归零。
/// </summary>
public sealed class TieredPluginRuntime
{
    private readonly ConcurrentDictionary<string, RegisteredPluginRecord> _registry = new(StringComparer.Ordinal);
    private readonly DomainEventBus _eventBus;
    private readonly string _currentHostVersion;

    public TieredPluginRuntime(DomainEventBus eventBus, string currentHostVersion = "0.1.0")
    {
        _eventBus = eventBus;
        _currentHostVersion = currentHostVersion;
    }

    public IReadOnlyCollection<RegisteredPluginRecord> RegisteredPlugins => _registry.Values.ToArray();

    /// <summary>启动阶段仅解析并校验清单（零动态库加载）。</summary>
    public ManifestValidationResult RegisterFromManifestJson(
        string manifestJson,
        IEnumerable<string> grantedPermissions,
        bool isTrustedOfficial)
    {
        PluginManifestV2? manifest;
        try
        {
            manifest = JsonSerializer.Deserialize<PluginManifestV2>(manifestJson);
        }
        catch (JsonException ex)
        {
            return ManifestValidationResult.Fail($"Invalid manifest JSON: {ex.Message}");
        }

        if (manifest is null)
        {
            return ManifestValidationResult.Fail("Manifest JSON deserialized to null.");
        }

        var validation = PluginManifestValidator.Validate(manifest, _currentHostVersion);
        if (!validation.IsValid)
        {
            return validation;
        }

        if (!manifest.SupportsWindows)
        {
            return ManifestValidationResult.Ok();
        }

        var guard = new PluginPermissionGuard(manifest, grantedPermissions, isTrustedOfficial);
        if (!guard.MeetsIsolationPolicy(out var violation))
        {
            return ManifestValidationResult.Fail(violation!);
        }

        _registry[manifest.Id] = new RegisteredPluginRecord
        {
            Manifest = manifest,
            PermissionGuard = guard,
            State = PluginLifecycleState.Registered
        };

        return ManifestValidationResult.Ok();
    }

    public async Task ActivateInProcessAsync(
        string pluginId,
        Func<PluginManifestV2, IOneBoardPlugin> factory,
        CancellationToken cancellationToken = default)
    {
        if (!_registry.TryGetValue(pluginId, out var record))
        {
            throw new KeyNotFoundException($"Plugin '{pluginId}' is not registered.");
        }

        if (record.Manifest.Tier == PluginTier.IsolatedProcess)
        {
            throw new InvalidOperationException(
                $"Plugin '{pluginId}' is configured as isolatedProcess and cannot be loaded in-process.");
        }

        if (record.Instance is null)
        {
            record.Instance = factory(record.Manifest);
            await record.Instance.OnLoadAsync(cancellationToken);
            record.State = PluginLifecycleState.Loaded;
        }

        await record.Instance.OnActivateAsync(cancellationToken);
        record.State = PluginLifecycleState.Active;
        record.LastActiveAtUtc = DateTimeOffset.UtcNow;

        _eventBus.Publish(new DomainEvent(
            DomainEventKind.PluginActivated,
            pluginId,
            DateTimeOffset.UtcNow));
    }

    /// <summary>关闭插件窗口后释放 View/ViewModel 与有界缓存，进入 Suspended 状态等待下次瞬时复用。</summary>
    public async Task SuspendInProcessAsync(string pluginId, CancellationToken cancellationToken = default)
    {
        if (!_registry.TryGetValue(pluginId, out var record) || record.Instance is null)
        {
            return;
        }

        await record.Instance.OnSuspendAsync(cancellationToken);
        record.State = PluginLifecycleState.Suspended;
    }

    public void MarkIsolatedProcessRunning(string pluginId)
    {
        if (!_registry.TryGetValue(pluginId, out var record))
        {
            throw new KeyNotFoundException($"Plugin '{pluginId}' is not registered.");
        }

        if (record.Manifest.Tier != PluginTier.IsolatedProcess)
        {
            throw new InvalidOperationException($"Plugin '{pluginId}' is not an isolatedProcess plugin.");
        }

        record.State = PluginLifecycleState.ProcessRunning;
        record.LastActiveAtUtc = DateTimeOffset.UtcNow;
    }

    public void MarkIsolatedProcessTerminated(string pluginId)
    {
        if (_registry.TryGetValue(pluginId, out var record) && record.Manifest.Tier == PluginTier.IsolatedProcess)
        {
            record.State = PluginLifecycleState.Terminated;
        }
    }

    public PluginLifecycleState? GetState(string pluginId) =>
        _registry.TryGetValue(pluginId, out var record) ? record.State : null;
}

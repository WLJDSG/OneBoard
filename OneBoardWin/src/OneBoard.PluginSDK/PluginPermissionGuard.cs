namespace OneBoard.PluginSDK;

/// <summary>插件最小权限运行时守卫，按清单声明与用户授权执行拦截，并强制高危/第三方插件隔离运行。</summary>
public sealed class PluginPermissionGuard
{
    private readonly HashSet<string> _declared;
    private readonly HashSet<string> _granted;

    public string PluginId { get; }
    public bool IsTrustedOfficial { get; }
    public PluginTier Tier { get; }

    public PluginPermissionGuard(
        PluginManifestV2 manifest,
        IEnumerable<string> userGrantedPermissions,
        bool isTrustedOfficial)
    {
        PluginId = manifest.Id;
        Tier = manifest.Tier;
        IsTrustedOfficial = isTrustedOfficial;
        _declared = new HashSet<string>(manifest.Permissions, StringComparer.Ordinal);
        _granted = new HashSet<string>(userGrantedPermissions, StringComparer.Ordinal);
    }

    /// <summary>校验插件是否满足隔离红线：不可信插件声明 shell/fullDiskAccess/automation 时必须走 isolatedProcess。</summary>
    public bool MeetsIsolationPolicy(out string? violationReason)
    {
        if (!IsTrustedOfficial
            && Tier != PluginTier.IsolatedProcess
            && _declared.Any(PluginPermissions.RequiresIsolationForUntrusted))
        {
            violationReason =
                $"Untrusted plugin '{PluginId}' declares high-risk permission and MUST run in isolatedProcess tier.";
            return false;
        }

        violationReason = null;
        return true;
    }

    public bool HasPermission(string permission) =>
        _declared.Contains(permission) && _granted.Contains(permission);

    public void EnsurePermission(string permission)
    {
        if (!_declared.Contains(permission))
        {
            throw new UnauthorizedAccessException(
                $"Plugin '{PluginId}' attempted to use undeclared permission '{permission}'.");
        }

        if (!_granted.Contains(permission))
        {
            throw new UnauthorizedAccessException(
                $"Plugin '{PluginId}' permission '{permission}' has not been granted by user.");
        }
    }
}

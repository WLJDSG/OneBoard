using System.Net;

namespace OneBoard.App.Modules.Gateway;

public sealed record GatewayProfile(
    string Id,
    string Name,
    string InterfaceName,
    string? GatewayIp,
    string PrimaryDns,
    string? SecondaryDns = null);

/// <summary>
/// 网卡网关与 DNS 方案切换服务（`lazy` 级）：
/// 严格校验网卡名与 IPv4/IPv6 地址，杜绝 `netsh` 参数注入风险。
/// </summary>
public sealed class GatewayProfileService
{
    private readonly List<GatewayProfile> _profiles = new();
    public IReadOnlyList<GatewayProfile> Profiles => _profiles.AsReadOnly();

    public void SaveProfile(GatewayProfile profile)
    {
        ValidateProfile(profile);
        _profiles.RemoveAll(p => string.Equals(p.Id, profile.Id, StringComparison.OrdinalIgnoreCase));
        _profiles.Add(profile);
    }

    public static void ValidateProfile(GatewayProfile profile)
    {
        if (string.IsNullOrWhiteSpace(profile.InterfaceName) ||
            profile.InterfaceName.IndexOfAny(['"', '&', '|', ';', '`', '\r', '\n']) >= 0)
        {
            throw new ArgumentException("Invalid network interface name.", nameof(profile));
        }

        if (!IPAddress.TryParse(profile.PrimaryDns, out _))
        {
            throw new ArgumentException($"Invalid primary DNS IP: {profile.PrimaryDns}", nameof(profile));
        }

        if (!string.IsNullOrWhiteSpace(profile.SecondaryDns) && !IPAddress.TryParse(profile.SecondaryDns, out _))
        {
            throw new ArgumentException($"Invalid secondary DNS IP: {profile.SecondaryDns}", nameof(profile));
        }

        if (!string.IsNullOrWhiteSpace(profile.GatewayIp) && !IPAddress.TryParse(profile.GatewayIp, out _))
        {
            throw new ArgumentException($"Invalid gateway IP: {profile.GatewayIp}", nameof(profile));
        }
    }

    public static IReadOnlyList<string> BuildNetshCommands(GatewayProfile profile)
    {
        ValidateProfile(profile);
        var commands = new List<string>
        {
            $"interface ip set dns name=\"{profile.InterfaceName}\" static {profile.PrimaryDns} primary"
        };

        if (!string.IsNullOrWhiteSpace(profile.SecondaryDns))
        {
            commands.Add($"interface ip add dns name=\"{profile.InterfaceName}\" {profile.SecondaryDns} index=2");
        }

        return commands;
    }
}

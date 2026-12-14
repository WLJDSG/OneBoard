using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace OneBoard.PluginSDK;

public sealed record CatalogPluginPackage(
    [property: JsonPropertyName("id")] string Id,
    [property: JsonPropertyName("name")] string Name,
    [property: JsonPropertyName("version")] string Version,
    [property: JsonPropertyName("arch")] string Arch,
    [property: JsonPropertyName("downloadUrl")] string DownloadUrl,
    [property: JsonPropertyName("sha256")] string Sha256,
    [property: JsonPropertyName("ed25519SignatureBase64")] string Ed25519SignatureBase64,
    [property: JsonPropertyName("tier")] PluginTier Tier = PluginTier.Lazy);

public sealed record WindowsPluginCatalog(
    [property: JsonPropertyName("schemaVersion")] int SchemaVersion,
    [property: JsonPropertyName("generatedAt")] string GeneratedAt,
    [property: JsonPropertyName("publicKeyId")] string PublicKeyId,
    [property: JsonPropertyName("plugins")] IReadOnlyList<CatalogPluginPackage> Plugins);

public interface IEd25519SignatureVerifier
{
    bool Verify(ReadOnlySpan<byte> message, ReadOnlySpan<byte> signature, ReadOnlySpan<byte> publicKey);
}

public sealed record PackageVerificationResult(bool IsTrusted, string? FailureReason = null)
{
    public static PackageVerificationResult Trusted() => new(true, null);
    public static PackageVerificationResult Reject(string reason) => new(false, reason);
}

/// <summary>
/// Windows 插件市场目录解析与校验器：读取 `WLJDSG/OneBoard-Plugins` 的 `catalog-windows.json`
/// （与 macOS `catalog.json` 完全隔离，共用 Ed25519 公私钥体系），安装前强制校验 SHA-256 与 Ed25519 签名。
/// </summary>
public sealed class PluginCatalogClient
{
    public const string DefaultCatalogFileName = "catalog-windows.json";

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNameCaseInsensitive = true
    };

    public static WindowsPluginCatalog ParseCatalogJson(string catalogJson)
    {
        var catalog = JsonSerializer.Deserialize<WindowsPluginCatalog>(catalogJson, JsonOptions)
            ?? throw new InvalidDataException("Windows plugin catalog JSON deserialized to null.");

        if (catalog.SchemaVersion < 1)
        {
            throw new InvalidDataException($"Unsupported catalog schemaVersion: {catalog.SchemaVersion}");
        }

        return catalog;
    }

    public static PackageVerificationResult VerifyDownloadedPackage(
        CatalogPluginPackage package,
        ReadOnlySpan<byte> archiveBytes,
        ReadOnlySpan<byte> trustedPublicKey,
        IEd25519SignatureVerifier verifier)
    {
        var actualSha256 = Convert.ToHexStringLower(SHA256.HashData(archiveBytes));
        if (!string.Equals(actualSha256, package.Sha256.Trim(), StringComparison.OrdinalIgnoreCase))
        {
            return PackageVerificationResult.Reject(
                $"SHA-256 mismatch for plugin '{package.Id}': expected {package.Sha256}, actual {actualSha256}.");
        }

        byte[] signatureBytes;
        try
        {
            signatureBytes = Convert.FromBase64String(package.Ed25519SignatureBase64);
        }
        catch (FormatException)
        {
            return PackageVerificationResult.Reject($"Invalid Base64 Ed25519 signature for plugin '{package.Id}'.");
        }

        if (signatureBytes.Length != 64 || trustedPublicKey.Length != 32)
        {
            return PackageVerificationResult.Reject(
                $"Invalid Ed25519 key/signature length for plugin '{package.Id}'.");
        }

        if (!verifier.Verify(archiveBytes, signatureBytes, trustedPublicKey))
        {
            return PackageVerificationResult.Reject($"Ed25519 signature verification failed for plugin '{package.Id}'.");
        }

        return PackageVerificationResult.Trusted();
    }
}

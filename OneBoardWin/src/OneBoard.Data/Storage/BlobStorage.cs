using System.Security.Cryptography;

namespace OneBoard.Data.Storage;

public sealed record BlobDescriptor(string Sha256, long ByteSize, string RelativePath);

/// <summary>
/// 内容寻址外部大对象落盘仓储：超过 256 KB 的截图原图、剪贴板附件与抓包大 Body
/// 严禁常驻内存缓存，统一通过本仓储原子落盘并仅在 SQLite/内存保留 SHA-256 句柄。
/// </summary>
public sealed class BlobStorage
{
    public const int LargeObjectThresholdBytes = 256 * 1024;
    public string RootDirectory { get; }

    public BlobStorage(string rootDirectory)
    {
        if (string.IsNullOrWhiteSpace(rootDirectory))
        {
            throw new ArgumentException("Blob root directory cannot be empty.", nameof(rootDirectory));
        }

        RootDirectory = Path.GetFullPath(rootDirectory);
        Directory.CreateDirectory(RootDirectory);
    }

    public static bool ShouldOffloadToBlob(long byteLength) => byteLength > LargeObjectThresholdBytes;

    public async Task<BlobDescriptor> PutAsync(ReadOnlyMemory<byte> payload, CancellationToken cancellationToken = default)
    {
        var hashBytes = SHA256.HashData(payload.Span);
        var sha256 = Convert.ToHexStringLower(hashBytes);
        var (fullPath, relativePath) = ResolvePath(sha256);

        if (!File.Exists(fullPath))
        {
            var parent = Path.GetDirectoryName(fullPath)!;
            Directory.CreateDirectory(parent);
            var tempPath = $"{fullPath}.{Guid.NewGuid():N}.tmp";
            try
            {
                await File.WriteAllBytesAsync(tempPath, payload.ToArray(), cancellationToken);
                File.Move(tempPath, fullPath, overwrite: true);
            }
            catch
            {
                if (File.Exists(tempPath))
                {
                    File.Delete(tempPath);
                }

                throw;
            }
        }

        return new BlobDescriptor(sha256, payload.Length, relativePath);
    }

    public async Task<byte[]?> GetAsync(string sha256, CancellationToken cancellationToken = default)
    {
        var (fullPath, _) = ResolvePath(sha256);
        if (!File.Exists(fullPath))
        {
            return null;
        }

        return await File.ReadAllBytesAsync(fullPath, cancellationToken);
    }

    public bool DeleteIfExists(string sha256)
    {
        var (fullPath, _) = ResolvePath(sha256);
        if (!File.Exists(fullPath))
        {
            return false;
        }

        File.Delete(fullPath);
        return true;
    }

    private (string FullPath, string RelativePath) ResolvePath(string sha256)
    {
        var clean = sha256.Trim().ToLowerInvariant();
        if (clean.Length != 64 || !clean.All(Uri.IsHexDigit))
        {
            throw new ArgumentException($"Invalid SHA-256 blob key: {sha256}", nameof(sha256));
        }

        var shard = clean[..2];
        var relative = Path.Combine(shard, clean);
        return (Path.Combine(RootDirectory, relative), relative);
    }
}

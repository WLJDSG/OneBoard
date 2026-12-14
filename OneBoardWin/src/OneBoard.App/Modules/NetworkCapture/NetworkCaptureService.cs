using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;
using System.Text.Json;
using OneBoard.Runtime.Plugins;
using OneBoard.Runtime.Resources;

namespace OneBoard.App.Modules.NetworkCapture;

public sealed record SystemProxySnapshot(
    bool ProxyEnabled,
    string? ProxyServer,
    string? ProxyOverride,
    DateTimeOffset CapturedAtUtc);

/// <summary>
/// MITM 根证书安全生命周期管理器：
/// - CA 私钥在 Windows 端强制通过 DPAPI (`CryptProtectData` CurrentUser) 加密落盘，严禁明文存储；
/// - 提供显式安全风险提示、一键吊销/移除以及卸载期 `--cleanup-mitm-cert` 自动清理。
/// </summary>
public sealed class MitmCertificateManager
{
    public const string CaSubjectCommonName = "OneBoard Local MITM Root CA";
    public const string SecurityConsentNotice =
        "开启 HTTPS 抓包将在当前 Windows 用户的受信任根证书存储中安装本机 OneBoard CA 证书。" +
        "CA 私钥仅使用当前用户 DPAPI 加密保护，不上传任何服务器；可随时一键吊销，卸载软件时也会自动清理。";

    private readonly string _storageDir;
    public string ProtectedKeyPath => Path.Combine(_storageDir, "oneboard-ca.key.dpapi");

    public MitmCertificateManager(string storageDir)
    {
        _storageDir = Path.GetFullPath(storageDir);
        Directory.CreateDirectory(_storageDir);
    }

    public void SaveProtectedPrivateKey(ReadOnlySpan<byte> rawPrivateKeyBytes)
    {
        var protectedBytes = OperatingSystem.IsWindows()
            ? ProtectWithDpapi(rawPrivateKeyBytes)
            : rawPrivateKeyBytes.ToArray();
        File.WriteAllBytes(ProtectedKeyPath, protectedBytes);
    }

    public byte[]? LoadProtectedPrivateKey()
    {
        if (!File.Exists(ProtectedKeyPath))
        {
            return null;
        }

        var blob = File.ReadAllBytes(ProtectedKeyPath);
        return OperatingSystem.IsWindows() ? UnprotectWithDpapi(blob) : blob;
    }

    /// <summary>吊销当前用户根证书存储中的 OneBoard CA 证书并删除本地加密私钥。</summary>
    public int RevokeAndDeleteCurrentUserCertificate()
    {
        int removed = 0;
        if (OperatingSystem.IsWindows())
        {
            try
            {
                using var store = new X509Store(StoreName.Root, StoreLocation.CurrentUser);
                store.Open(OpenFlags.ReadWrite);
                foreach (var cert in store.Certificates.Find(X509FindType.FindBySubjectName, CaSubjectCommonName, validOnly: false))
                {
                    store.Remove(cert);
                    removed++;
                }
            }
            catch
            {
                // 无证书或权限受限时保持幂等清理
            }
        }

        if (File.Exists(ProtectedKeyPath))
        {
            File.Delete(ProtectedKeyPath);
        }

        return removed;
    }

    #region Windows DPAPI (crypt32.dll CryptProtectData / CryptUnprotectData, CurrentUser)

    private const uint CryptprotectUiForbidden = 0x01;

    [StructLayout(LayoutKind.Sequential)]
    private struct DataBlob
    {
        public int cbData;
        public nint pbData;
    }

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CryptProtectData(
        ref DataBlob pDataIn,
        string? szDataDescr,
        nint pOptionalEntropy,
        nint pvReserved,
        nint pPromptStruct,
        uint dwFlags,
        out DataBlob pDataOut);

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CryptUnprotectData(
        ref DataBlob pDataIn,
        nint ppszDataDescr,
        nint pOptionalEntropy,
        nint pvReserved,
        nint pPromptStruct,
        uint dwFlags,
        out DataBlob pDataOut);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern nint LocalFree(nint hMem);

    private static byte[] ProtectWithDpapi(ReadOnlySpan<byte> plain)
    {
        var inputHandle = Marshal.AllocHGlobal(plain.Length);
        try
        {
            Marshal.Copy(plain.ToArray(), 0, inputHandle, plain.Length);
            var inBlob = new DataBlob { cbData = plain.Length, pbData = inputHandle };
            if (!CryptProtectData(ref inBlob, CaSubjectCommonName, nint.Zero, nint.Zero, nint.Zero, CryptprotectUiForbidden, out var outBlob))
            {
                throw new InvalidOperationException($"DPAPI CryptProtectData failed: {Marshal.GetLastWin32Error()}");
            }

            try
            {
                var result = new byte[outBlob.cbData];
                Marshal.Copy(outBlob.pbData, result, 0, outBlob.cbData);
                return result;
            }
            finally
            {
                if (outBlob.pbData != nint.Zero) LocalFree(outBlob.pbData);
            }
        }
        finally
        {
            Marshal.FreeHGlobal(inputHandle);
        }
    }

    private static byte[] UnprotectWithDpapi(byte[] cipher)
    {
        var inputHandle = Marshal.AllocHGlobal(cipher.Length);
        try
        {
            Marshal.Copy(cipher, 0, inputHandle, cipher.Length);
            var inBlob = new DataBlob { cbData = cipher.Length, pbData = inputHandle };
            if (!CryptUnprotectData(ref inBlob, nint.Zero, nint.Zero, nint.Zero, nint.Zero, CryptprotectUiForbidden, out var outBlob))
            {
                throw new InvalidOperationException($"DPAPI CryptUnprotectData failed: {Marshal.GetLastWin32Error()}");
            }

            try
            {
                var result = new byte[outBlob.cbData];
                Marshal.Copy(outBlob.pbData, result, 0, outBlob.cbData);
                return result;
            }
            finally
            {
                if (outBlob.pbData != nint.Zero) LocalFree(outBlob.pbData);
            }
        }
        finally
        {
            Marshal.FreeHGlobal(inputHandle);
        }
    }

    #endregion
}

/// <summary>系统代理租约守护：落盘原始代理快照，确保异常崩溃重启或卸载后自动恢复系统网络。</summary>
public sealed class SystemProxyLeaseGuard
{
    private readonly string _leaseFilePath;

    public SystemProxyLeaseGuard(string stateDir)
    {
        Directory.CreateDirectory(stateDir);
        _leaseFilePath = Path.Combine(stateDir, "proxy-lease.json");
    }

    public bool HasActiveLease => File.Exists(_leaseFilePath);

    public void AcquireLease(SystemProxySnapshot originalSnapshot)
    {
        var json = JsonSerializer.Serialize(originalSnapshot);
        File.WriteAllText(_leaseFilePath, json);
    }

    public SystemProxySnapshot? ReleaseLease()
    {
        if (!File.Exists(_leaseFilePath))
        {
            return null;
        }

        var json = File.ReadAllText(_leaseFilePath);
        File.Delete(_leaseFilePath);
        return JsonSerializer.Deserialize<SystemProxySnapshot>(json);
    }
}

/// <summary>纯 Rust 独立抓包引擎控制器（`isolatedProcess` 级，停止即退出归零，零 Python/mitmproxy 依赖）。</summary>
public sealed class NetworkCaptureService
{
    public const string PluginId = "com.oneboard.plugin.network-capture";
    public const string EngineId = "oneboard-capture";

    private readonly ResourceManager _resources;
    private readonly TieredPluginRuntime _pluginRuntime;

    public MitmCertificateManager Certificates { get; }
    public SystemProxyLeaseGuard ProxyLease { get; }
    public int ListenPort { get; set; } = 18888;
    public bool IsCapturing { get; private set; }

    public NetworkCaptureService(ResourceManager resources, TieredPluginRuntime pluginRuntime, string stateDir)
    {
        _resources = resources;
        _pluginRuntime = pluginRuntime;
        Certificates = new MitmCertificateManager(Path.Combine(stateDir, "mitm"));
        ProxyLease = new SystemProxyLeaseGuard(Path.Combine(stateDir, "mitm"));
    }

    public string ResolveCaptureExecutablePath(string? baseDirectory = null)
    {
        var root = string.IsNullOrWhiteSpace(baseDirectory) ? AppContext.BaseDirectory : baseDirectory;
        return Path.Combine(root, "engines", "oneboard-capture.exe");
    }

    public bool StartCapture(string? executableOverride = null)
    {
        var exe = string.IsNullOrWhiteSpace(executableOverride)
            ? ResolveCaptureExecutablePath()
            : executableOverride;
        if (!File.Exists(exe))
        {
            return false;
        }

        var startInfo = new ProcessStartInfo
        {
            FileName = exe,
            Arguments = $"--port {ListenPort} --parent-pid {Environment.ProcessId}",
            UseShellExecute = false,
            CreateNoWindow = true
        };

        _resources.Processes.StartOrTouch(EngineId, startInfo, TimeSpan.FromMinutes(10));
        IsCapturing = true;
        _pluginRuntime.MarkIsolatedProcessRunning(PluginId);
        return true;
    }

    public bool StopCapture()
    {
        var stopped = _resources.Processes.StopEngine(EngineId);
        IsCapturing = false;
        _pluginRuntime.MarkIsolatedProcessTerminated(PluginId);
        var snapshot = ProxyLease.ReleaseLease();
        if (snapshot is not null)
        {
            WinInetProxyConfigurator.RestoreSnapshot(snapshot);
        }

        return stopped;
    }
}

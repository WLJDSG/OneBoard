using System.Security.Cryptography;
using System.Text;
using OneBoard.App.Modules.Gateway;
using OneBoard.App.Modules.LocalIntelligence;
using OneBoard.App.Modules.NetworkCapture;
using OneBoard.App.Modules.SystemStatus;
using OneBoard.App.Modules.ThemeStudio;
using OneBoard.App.Modules.TodoCalendar;
using OneBoard.App.Services;
using OneBoard.PluginSDK;
using OneBoard.Runtime.Resources;
using Xunit;

namespace OneBoard.Tests;

public sealed class Phase4EnginesAndPluginsTests
{
    [Fact]
    public void MitmCertificateManager_ProtectsKeyAndRevokesCleanly_WithProxyLeaseGuard()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"oneboard-mitm-test-{Guid.NewGuid():N}");
        try
        {
            var certs = new MitmCertificateManager(tempDir);
            var sampleKey = Encoding.UTF8.GetBytes("sample-private-key-material");
            certs.SaveProtectedPrivateKey(sampleKey);
            Assert.True(File.Exists(certs.ProtectedKeyPath));

            var loaded = certs.LoadProtectedPrivateKey();
            Assert.Equal(sampleKey, loaded);

            certs.RevokeAndDeleteCurrentUserCertificate();
            Assert.False(File.Exists(certs.ProtectedKeyPath));

            var lease = new SystemProxyLeaseGuard(tempDir);
            Assert.False(lease.HasActiveLease);
            lease.AcquireLease(new SystemProxySnapshot(false, null, "<local>", DateTimeOffset.UtcNow));
            Assert.True(lease.HasActiveLease);

            var restored = lease.ReleaseLease();
            Assert.NotNull(restored);
            Assert.False(restored!.ProxyEnabled);
            Assert.False(lease.HasActiveLease);
        }
        finally
        {
            TryDeleteDirectory(tempDir);
        }
    }

    [Fact]
    public async Task LocalIntelligenceService_EnforcesHardwareFallbackAndFrameDedup()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"oneboard-ai-test-{Guid.NewGuid():N}");
        try
        {
            await using var host = new HostBootstrap(tempDir);
            await host.InitializeAsync();

            Assert.Equal(ComputeBackendKind.Cuda, LocalIntelligenceService.SelectBackend(true, true));
            Assert.Equal(ComputeBackendKind.Vulkan, LocalIntelligenceService.SelectBackend(false, true));
            Assert.Equal(ComputeBackendKind.Cpu, LocalIntelligenceService.SelectBackend(false, false));

            var frameA = new byte[] { 1, 2, 3, 4 };
            var frameB = new byte[] { 1, 2, 3, 5 };
            Assert.True(host.LocalIntelligence.ShouldProcessScreenFrame(frameA));
            // 静止同帧跳过 OCR
            Assert.False(host.LocalIntelligence.ShouldProcessScreenFrame(frameA));
            Assert.True(host.LocalIntelligence.ShouldProcessScreenFrame(frameB));

            // 锁屏后禁止屏幕记忆截帧
            host.Resources.Power.UpdatePowerMode(PowerMode.ScreenLocked);
            Assert.False(host.LocalIntelligence.ShouldProcessScreenFrame(new byte[] { 9, 9, 9 }));
        }
        finally
        {
            TryDeleteDirectory(tempDir);
        }
    }

    [Fact]
    public async Task SystemStatusAndTodoCalendar_RespectWindowsExclusionsAndLocalPersistence()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"oneboard-todo-test-{Guid.NewGuid():N}");
        try
        {
            await using var host = new HostBootstrap(tempDir);
            await host.InitializeAsync();

            Assert.False(host.SystemStatus.SupportsAppleMultiDeviceBattery);
            var metrics = host.SystemStatus.CaptureMetrics();
            Assert.True(metrics.ProcessWorkingSetMb > 0);

            Assert.False(host.TodoCalendar.SupportsAppleIcloudSync);
            var todo = await host.TodoCalendar.AddTodoAsync("Finish Phase 4", DateTimeOffset.UtcNow.AddDays(2));
            var list = await host.TodoCalendar.ListTodosAsync();
            Assert.Contains(list, t => t.Id == todo.Id && t.Title == "Finish Phase 4");

            var lunar = host.TodoCalendar.GetLunarDate(new DateTime(2026, 2, 17));
            Assert.Equal(2026, lunar.LunarYear);
            Assert.Equal(1, lunar.LunarMonth);
            Assert.Equal(1, lunar.LunarDay);

            const string ics = """
                BEGIN:VCALENDAR
                BEGIN:VEVENT
                SUMMARY:OneBoard Release Review
                DTSTART:20261220T090000Z
                END:VEVENT
                END:VCALENDAR
                """;
            var events = TodoCalendarService.ParseIcsEvents(ics);
            Assert.Single(events);
            Assert.Equal("OneBoard Release Review", events[0].Summary);
        }
        finally
        {
            TryDeleteDirectory(tempDir);
        }
    }

    [Fact]
    public void GatewayAndThemeStudio_ValidateInputsAndRoundTripObthemeZip()
    {
        var profile = new GatewayProfile("corp", "Office", "Ethernet", "192.168.1.1", "223.5.5.5", "114.114.114.114");
        var cmds = GatewayProfileService.BuildNetshCommands(profile);
        Assert.Equal(2, cmds.Count);
        Assert.Contains("223.5.5.5", cmds[0]);

        // 拒绝命令注入字符
        Assert.Throws<ArgumentException>(() =>
            GatewayProfileService.ValidateProfile(new GatewayProfile("bad", "Bad", "Ethernet & calc", null, "8.8.8.8")));

        var tempDir = Path.Combine(Path.GetTempPath(), $"oneboard-theme-test-{Guid.NewGuid():N}");
        try
        {
            var zipPath = Path.Combine(tempDir, "midnight.obtheme.zip");
            var tokens = new ThemeTokenSet("midnight", "Midnight Fluent", "#EE181A20", "#FF3B82F6", "#38FFFFFF", 12);
            ThemeStudioService.ExportObthemeZip(tokens, zipPath);

            var imported = ThemeStudioService.ImportObthemeZip(zipPath);
            Assert.Equal(tokens, imported);
        }
        finally
        {
            TryDeleteDirectory(tempDir);
        }
    }

    [Fact]
    public void PluginCatalogClient_VerifiesSha256AndEd25519Signature()
    {
        var archiveBytes = Encoding.UTF8.GetBytes("fake-obplugin-win-x64-zip-payload");
        var sha256 = Convert.ToHexStringLower(SHA256.HashData(archiveBytes));
        var fakePubKey = new byte[32];
        var fakeSig = new byte[64];
        fakeSig[0] = 0xAA;

        var catalogJson = $$"""
        {
          "schemaVersion": 1,
          "generatedAt": "2026-12-15T00:00:00Z",
          "publicKeyId": "oneboard-ed25519-v1",
          "plugins": [
            {
              "id": "com.oneboard.plugin.text-tools",
              "name": "Text Tools",
              "version": "1.0.0",
              "arch": "win-x64",
              "downloadUrl": "text-tools-win-x64.obplugin.zip",
              "sha256": "{{sha256}}",
              "ed25519SignatureBase64": "{{Convert.ToBase64String(fakeSig)}}",
              "tier": "lazy"
            }
          ]
        }
        """;

        var catalog = PluginCatalogClient.ParseCatalogJson(catalogJson);
        Assert.Single(catalog.Plugins);

        var ok = PluginCatalogClient.VerifyDownloadedPackage(
            catalog.Plugins[0], archiveBytes, fakePubKey, new StubVerifier(true));
        Assert.True(ok.IsTrusted);

        var tampered = PluginCatalogClient.VerifyDownloadedPackage(
            catalog.Plugins[0], Encoding.UTF8.GetBytes("tampered"), fakePubKey, new StubVerifier(true));
        Assert.False(tampered.IsTrusted);

        var badSig = PluginCatalogClient.VerifyDownloadedPackage(
            catalog.Plugins[0], archiveBytes, fakePubKey, new StubVerifier(false));
        Assert.False(badSig.IsTrusted);
    }

    [Fact]
    public void HardwareAndModelManager_ListsRecommendedModelsAndVerifiesSha256()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"oneboard-models-test-{Guid.NewGuid():N}");
        try
        {
            var manager = new HardwareAndModelManager(tempDir);
            var models = manager.ListRecommendedModels();
            Assert.Equal(3, models.Count);
            Assert.All(models, m => Assert.False(m.IsInstalled));

            var targetFile = models[2].FileName;
            var payload = Encoding.UTF8.GetBytes("mock-onnx-weights");
            File.WriteAllBytes(Path.Combine(tempDir, targetFile), payload);
            var expectedHash = Convert.ToHexStringLower(SHA256.HashData(payload));

            Assert.True(manager.VerifyInstalledModelFile(targetFile, expectedHash));
            Assert.False(manager.VerifyInstalledModelFile(targetFile, "0000"));
            Assert.True(manager.ListRecommendedModels()[2].IsInstalled);
        }
        finally
        {
            TryDeleteDirectory(tempDir);
        }
    }

    [Fact]
    public void MitmCertificateManager_CreatesDpapiProtectedCaAndCleansUpOnRevoke()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), $"oneboard-mitm-test-{Guid.NewGuid():N}");
        try
        {
            var manager = new MitmCertificateManager(tempDir);
            var (certPem, protectedBlob) = manager.EnsureOrCreateCaCertificate();
            Assert.Contains("BEGIN CERTIFICATE", certPem);
            Assert.NotEmpty(protectedBlob);
            Assert.True(File.Exists(manager.CaCertPath));
            Assert.True(File.Exists(manager.ProtectedKeyPath));

            Assert.True(manager.TryLoadDecryptedCaMaterial(out var loadedCert, out var loadedKey));
            Assert.Contains("BEGIN CERTIFICATE", loadedCert);
            Assert.Contains("BEGIN PRIVATE KEY", loadedKey);

            manager.RevokeAndDeleteCurrentUserCertificate();
            Assert.False(File.Exists(manager.CaCertPath));
            Assert.False(File.Exists(manager.ProtectedKeyPath));
        }
        finally
        {
            TryDeleteDirectory(tempDir);
        }
    }

    private sealed class StubVerifier(bool result) : IEd25519SignatureVerifier
    {
        public bool Verify(ReadOnlySpan<byte> message, ReadOnlySpan<byte> signature, ReadOnlySpan<byte> publicKey) => result;
    }

    private static void TryDeleteDirectory(string path)
    {
        try
        {
            if (Directory.Exists(path))
            {
                Directory.Delete(path, recursive: true);
            }
        }
        catch
        {
        }
    }
}

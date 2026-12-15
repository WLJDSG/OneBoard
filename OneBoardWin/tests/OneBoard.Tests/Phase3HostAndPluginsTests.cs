using OneBoard.App.Modules.AiHub;
using OneBoard.App.Modules.FileStaging;
using OneBoard.App.Modules.Launcher;
using OneBoard.App.Modules.Screenshot;
using OneBoard.App.Services;
using OneBoard.Data.Storage;
using OneBoard.PluginSDK;
using Xunit;

namespace OneBoard.Tests;

public sealed class Phase3HostAndPluginsTests
{
    [Fact]
    public async Task HostBootstrap_InitializesDatabaseAndRegistersSixPhase3Plugins()
    {
        var tempRoot = Path.Combine(Path.GetTempPath(), $"oneboard-host-test-{Guid.NewGuid():N}");
        try
        {
            await using var host = new HostBootstrap(tempRoot);
            await host.InitializeAsync();

            Assert.Equal(12, host.PluginRuntime.RegisteredPlugins.Count);
            Assert.Equal(PluginLifecycleState.Registered, host.PluginRuntime.GetState("com.oneboard.plugin.clipboard"));
            Assert.Equal(PluginLifecycleState.Registered, host.PluginRuntime.GetState("com.oneboard.plugin.launcher"));
            Assert.Equal(PluginLifecycleState.Registered, host.PluginRuntime.GetState("com.oneboard.plugin.screenshot"));
            Assert.Equal(PluginLifecycleState.Registered, host.PluginRuntime.GetState("com.oneboard.plugin.file-staging"));
            Assert.Equal(PluginLifecycleState.Registered, host.PluginRuntime.GetState("com.oneboard.plugin.text-tools"));
            Assert.Equal(PluginLifecycleState.Registered, host.PluginRuntime.GetState("com.oneboard.plugin.ai-hub"));
            Assert.Null(host.PluginRuntime.GetState("com.oneboard.plugin.mouse-scrolling"));
            Assert.Null(host.PluginRuntime.GetState("com.oneboard.plugin.app-uninstaller"));
        }
        finally
        {
            TryDeleteDirectory(tempRoot);
        }
    }

    [Fact]
    public async Task ClipboardHistoryService_DeduplicatesCrlfLf_OffloadsLargePayload_AndSupportsFts5()
    {
        var tempRoot = Path.Combine(Path.GetTempPath(), $"oneboard-clip-test-{Guid.NewGuid():N}");
        try
        {
            await using var host = new HostBootstrap(tempRoot);
            await host.InitializeAsync();

            var first = await host.Clipboard.RecordTextAsync("hello\r\nworld", "Code.exe");
            var second = await host.Clipboard.RecordTextAsync("hello\nworld", "Code.exe");
            Assert.Equal(first.Id, second.Id);

            // >256KB 大文本自动落盘 BlobStorage
            var largeText = new string('A', BlobStorage.LargeObjectThresholdBytes + 1024);
            var largeRecord = await host.Clipboard.RecordTextAsync(largeText, "Notepad.exe");
            Assert.NotNull(largeRecord.BlobSha256);
            var resolved = await host.Clipboard.ResolveFullTextAsync(largeRecord);
            Assert.Equal(largeText.Length, resolved?.Length);

            var hits = await host.Clipboard.SearchAsync("hello");
            Assert.Contains(hits, h => h.Id == first.Id);
        }
        finally
        {
            TryDeleteDirectory(tempRoot);
        }
    }

    [Fact]
    public void LauncherCommandService_OnlySupportsCommandPalette_AndRanksMatches()
    {
        var launcher = new LauncherCommandService();
        Assert.False(launcher.SupportsFullscreenLaunchpad);

        bool executed = false;
        launcher.RegisterCommand(
            new LauncherCommand("cmd.clip", "剪贴板历史", "查看最近剪贴板", "clipboard paste", "高频"),
            () => executed = true);
        launcher.RegisterCommand(
            new LauncherCommand("cmd.text", "文本工具箱", "JSON 格式化", "json text", "开发"));

        var hits = launcher.Query("json");
        Assert.Single(hits);
        Assert.Equal("cmd.text", hits[0].Command.Id);

        Assert.True(launcher.Execute("cmd.clip"));
        Assert.True(executed);
    }

    [Fact]
    public void FileStagingService_DeduplicatesAndCollectsFiles_WithEdgeDockingOnly()
    {
        var tempRoot = Path.Combine(Path.GetTempPath(), $"oneboard-stage-test-{Guid.NewGuid():N}");
        var srcDir = Path.Combine(tempRoot, "src");
        var dstDir = Path.Combine(tempRoot, "dst");
        Directory.CreateDirectory(srcDir);

        try
        {
            var sampleFile = Path.Combine(srcDir, "demo.txt");
            File.WriteAllText(sampleFile, "oneboard");

            var staging = new FileStagingService();
            Assert.Equal(DrawerDockEdge.Right, staging.DockEdge);
            staging.DockEdge = DrawerDockEdge.Left;

            Assert.Equal(1, staging.AddPaths([sampleFile, sampleFile]));
            Assert.Single(staging.Items);

            var copied = staging.CollectFilesToDirectory(dstDir);
            Assert.Equal(1, copied);
            Assert.True(File.Exists(Path.Combine(dstDir, "demo.txt")));

            staging.Clear();
            Assert.Empty(staging.Items);
        }
        finally
        {
            TryDeleteDirectory(tempRoot);
        }
    }

    [Fact]
    public void ScreenshotCaptureService_NormalizesRectAndSupportsUndoRedo()
    {
        var rect = PhysicalPixelRect.FromPoints(400, 300, 100, 50);
        Assert.Equal(new PhysicalPixelRect(100, 50, 300, 250), rect);

        var tempRoot = Path.Combine(Path.GetTempPath(), $"oneboard-shot-test-{Guid.NewGuid():N}");
        try
        {
            var service = new ScreenshotCaptureService(new BlobStorage(tempRoot), new OneBoard.Runtime.EventBus.DomainEventBus());
            service.AddAnnotation(new ScreenshotAnnotation(AnnotationToolKind.Rectangle, rect));
            service.AddAnnotation(new ScreenshotAnnotation(AnnotationToolKind.Arrow, rect));

            Assert.Equal(2, service.CurrentAnnotations.Count);
            Assert.True(service.Undo());
            Assert.Single(service.CurrentAnnotations);
            Assert.True(service.Redo());
            Assert.Equal(2, service.CurrentAnnotations.Count);
        }
        finally
        {
            TryDeleteDirectory(tempRoot);
        }
    }

    [Fact]
    public void AutoUpdateService_EvaluatesWindowsManifestAndSelectsMatchingArch()
    {
        const string manifestJson = """
        {
          "version": "1.2.0",
          "tag": "win-v1.2.0",
          "publishedAt": "2026-12-15T00:00:00Z",
          "notes": "Phase 3 release",
          "assets": [
            {
              "arch": "x64",
              "installerUrl": "OneBoard-Setup-x64.exe",
              "installerSha256": "aaa"
            },
            {
              "arch": "arm64",
              "installerUrl": "OneBoard-Setup-arm64.exe",
              "installerSha256": "bbb"
            }
          ]
        }
        """;

        var update = AutoUpdateService.EvaluateManifestJson(manifestJson, "0.3.0", "arm64");
        Assert.NotNull(update);
        Assert.True(update!.HasUpdate);
        Assert.Equal("arm64", update.MatchingAsset?.Arch);

        var upToDate = AutoUpdateService.EvaluateManifestJson(manifestJson, "1.2.0", "x64");
        Assert.NotNull(upToDate);
        Assert.False(upToDate!.HasUpdate);
    }

    [Fact]
    public void TransparentOverlayWindow_MapsLocalDipToPhysicalRect_AcrossHeterogeneousDpiMonitors()
    {
        var primary100 = new MonitorDpiSnapshot(
            DeviceName: "\\\\.\\DISPLAY1",
            IsPrimary: true,
            PhysicalLeft: 0,
            PhysicalTop: 0,
            PhysicalWidth: 1920,
            PhysicalHeight: 1080,
            DpiX: 96,
            DpiY: 96,
            ScaleFactor: 1.0);
        var secondary200 = new MonitorDpiSnapshot(
            DeviceName: "\\\\.\\DISPLAY2",
            IsPrimary: false,
            PhysicalLeft: 1920,
            PhysicalTop: 0,
            PhysicalWidth: 3840,
            PhysicalHeight: 2160,
            DpiX: 192,
            DpiY: 192,
            ScaleFactor: 2.0);
        var leftNegative = new MonitorDpiSnapshot(
            DeviceName: "\\\\.\\DISPLAY3",
            IsPrimary: false,
            PhysicalLeft: -1920,
            PhysicalTop: 0,
            PhysicalWidth: 1920,
            PhysicalHeight: 1080,
            DpiX: 96,
            DpiY: 96,
            ScaleFactor: 1.0);

        var rectPrimary = Views.TransparentOverlayWindow.MapLocalDipSelectionToPhysicalRect(
            primary100, 100, 50, 300, 250, 1.0, 1.0);
        Assert.Equal(new Modules.Screenshot.PhysicalPixelRect(100, 50, 200, 200), rectPrimary);

        var rectSecondary = Views.TransparentOverlayWindow.MapLocalDipSelectionToPhysicalRect(
            secondary200, 100, 50, 300, 250, 2.0, 2.0);
        Assert.Equal(new Modules.Screenshot.PhysicalPixelRect(2120, 100, 400, 400), rectSecondary);

        // 超出屏幕边界应被安全钳位到该显示器物理像素范围内
        var rectClamped = Views.TransparentOverlayWindow.MapLocalDipSelectionToPhysicalRect(
            leftNegative, -10, 10, 2500, 1500, 1.0, 1.0);
        Assert.Equal(new Modules.Screenshot.PhysicalPixelRect(-1920, 10, 1920, 1070), rectClamped);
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

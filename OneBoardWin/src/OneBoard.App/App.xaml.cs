using System.Diagnostics;
using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using H.NotifyIcon;
using OneBoard.App.Modules.NetworkCapture;
using OneBoard.App.Services;
using OneBoard.App.Views;

namespace OneBoard.App;

/// <summary>
/// OneBoard Windows 宿主入口：单实例互斥锁、系统托盘、全局热键、统一 ResourceManager/SQLite WAL/三级插件运行时，
/// 以及全量 12 个通用插件的按需浮窗（关闭即销毁 UI 树，严守 30–50MB 空载与 60–100MB 常用态内存预算）。
/// </summary>
public partial class App : Application
{
    private static readonly Stopwatch ManagedStartupWatch = Stopwatch.StartNew();

    private SingleInstanceGuard? _singleInstance;
    private HostBootstrap? _host;
    private GlobalHotkeyService? _hotkeys;
    private TaskbarIcon? _trayIcon;

    private MultiMonitorOverlaySession? _overlaySession;
    private CommandPaletteWindow? _commandPaletteWindow;
    private ClipboardHistoryWindow? _clipboardWindow;
    private FileStagingDrawerWindow? _fileStagingWindow;
    private TextToolsWindow? _textToolsWindow;
    private AiHubWindow? _aiHubWindow;
    private NetworkCaptureWindow? _networkCaptureWindow;
    private LocalIntelligenceWindow? _localIntelligenceWindow;
    private SystemStatusWindow? _systemStatusWindow;
    private TodoCalendarWindow? _todoCalendarWindow;
    private GatewayWindow? _gatewayWindow;
    private ThemeStudioWindow? _themeStudioWindow;

    protected override async void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        var args = ParseArgs(e.Args);
        if (args.CleanupMitmCert)
        {
            var mitmDir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "OneBoard",
                "mitm");
            new MitmCertificateManager(mitmDir).RevokeAndDeleteCurrentUserCertificate();
            var restored = new SystemProxyLeaseGuard(mitmDir).ReleaseLease();
            if (restored is not null)
            {
                WinInetProxyConfigurator.RestoreSnapshot(restored);
            }

            Shutdown(0);
            return;
        }

        _singleInstance = new SingleInstanceGuard("Local\\OneBoardWin.SingleInstance");
        if (!_singleInstance.IsPrimaryInstance)
        {
            Shutdown(0);
            return;
        }

        _host = new HostBootstrap();
        await _host.InitializeAsync();
        RegisterExtendedLauncherCommands();
        BindLauncherActions();
        RegisterGlobalHotkeys();

        // 若上次意外崩溃留下代理租约，启动时自动恢复系统原代理
        var staleLease = _host.NetworkCapture.ProxyLease.ReleaseLease();
        if (staleLease is not null)
        {
            WinInetProxyConfigurator.RestoreSnapshot(staleLease);
        }

        _host.Clipboard.StartSystemListener(() =>
        {
            try
            {
                return System.Windows.Clipboard.ContainsText()
                    ? System.Windows.Clipboard.GetText()
                    : null;
            }
            catch
            {
                return null;
            }
        });

        InitializeTrayIcon();

        if (args.SampleBaseline)
        {
            var exitDelayMs = args.ExitAfterMs ?? 3000;
            var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(Math.Max(500, exitDelayMs)) };
            timer.Tick += (_, _) =>
            {
                timer.Stop();
                CaptureAndSaveBaseline(args.OutputPath);
                if (args.ExitAfterMs.HasValue || args.AutoExit)
                {
                    Shutdown(0);
                }
            };
            timer.Start();
        }

        if (args.OpenOverlay)
        {
            ShowOrToggleOverlay();
        }
    }

    private void RegisterExtendedLauncherCommands()
    {
        if (_host is null) return;
        _host.Launcher.RegisterCommand(new Modules.Launcher.LauncherCommand(
            "cmd.network-capture", "网络抓包 (纯 Rust)", "按需启停 oneboard-capture 与系统代理托管", "network capture mitm proxy 抓包", "开发工具"));
        _host.Launcher.RegisterCommand(new Modules.Launcher.LauncherCommand(
            "cmd.local-intelligence", "本地智能与索引", "CUDA/Vulkan/CPU 探测与按需模型管理", "local ai llm ocr indexer 本地智能", "AI 工具"));
        _host.Launcher.RegisterCommand(new Modules.Launcher.LauncherCommand(
            "cmd.system-status", "系统状态与端口急救箱", "内存、网速与 TCP 监听端口查询", "system status port tcp 系统监控", "系统工具"));
        _host.Launcher.RegisterCommand(new Modules.Launcher.LauncherCommand(
            "cmd.todo-calendar", "待办与农历日历", "本地 SQLite 待办与农历换算", "todo calendar lunar 待办 日历", "效率工具"));
        _host.Launcher.RegisterCommand(new Modules.Launcher.LauncherCommand(
            "cmd.gateway", "网关与 DNS 方案", "校验并生成 netsh 网卡 DNS 切换命令", "gateway dns network 网关", "系统工具"));
        _host.Launcher.RegisterCommand(new Modules.Launcher.LauncherCommand(
            "cmd.theme-studio", "主题工坊", "动态切换 WPF 主题色与 .obtheme.zip", "theme studio color 主题", "外观"));
    }

    private void BindLauncherActions()
    {
        if (_host is null) return;
        _host.Launcher.BindHandler("cmd.clipboard", ShowOrToggleClipboard);
        _host.Launcher.BindHandler("cmd.screenshot", ShowOrToggleOverlay);
        _host.Launcher.BindHandler("cmd.file-staging", ShowOrToggleFileStaging);
        _host.Launcher.BindHandler("cmd.text-tools", ShowOrToggleTextTools);
        _host.Launcher.BindHandler("cmd.ai-hub", ShowOrToggleAiHub);
        _host.Launcher.BindHandler("cmd.network-capture", ShowOrToggleNetworkCapture);
        _host.Launcher.BindHandler("cmd.local-intelligence", ShowOrToggleLocalIntelligence);
        _host.Launcher.BindHandler("cmd.system-status", ShowOrToggleSystemStatus);
        _host.Launcher.BindHandler("cmd.todo-calendar", ShowOrToggleTodoCalendar);
        _host.Launcher.BindHandler("cmd.gateway", ShowOrToggleGateway);
        _host.Launcher.BindHandler("cmd.theme-studio", ShowOrToggleThemeStudio);
    }

    private void RegisterGlobalHotkeys()
    {
        _hotkeys = new GlobalHotkeyService();
        _hotkeys.Register(HotkeyModifiers.Alt, 0x20, ShowOrToggleCommandPalette);
        _hotkeys.Register(HotkeyModifiers.Alt, 0x56, ShowOrToggleClipboard);
        _hotkeys.Register(HotkeyModifiers.Alt, 0x41, ShowOrToggleOverlay);
    }

    private void InitializeTrayIcon()
    {
        var menu = new ContextMenu();

        AddMenuItem(menu, "命令面板 (Alt+Space)", ShowOrToggleCommandPalette);
        AddMenuItem(menu, "剪贴板历史 (Alt+V)", ShowOrToggleClipboard);
        AddMenuItem(menu, "区域截图浮窗 (Alt+A)", ShowOrToggleOverlay);
        AddMenuItem(menu, "文件暂存磁吸抽屉", ShowOrToggleFileStaging);
        AddMenuItem(menu, "文本工具箱 (CoreRust)", ShowOrToggleTextTools);
        AddMenuItem(menu, "AI Hub 代理控制台", ShowOrToggleAiHub);
        menu.Items.Add(new Separator());
        AddMenuItem(menu, "网络抓包 (oneboard-capture)", ShowOrToggleNetworkCapture);
        AddMenuItem(menu, "本地智能与索引引擎", ShowOrToggleLocalIntelligence);
        AddMenuItem(menu, "系统状态与端口急救箱", ShowOrToggleSystemStatus);
        AddMenuItem(menu, "待办与农历日历", ShowOrToggleTodoCalendar);
        AddMenuItem(menu, "网关与 DNS 方案", ShowOrToggleGateway);
        AddMenuItem(menu, "主题工坊", ShowOrToggleThemeStudio);

        menu.Items.Add(new Separator());
        AddMenuItem(menu, "采样空载基线 (Sample Baseline JSON)", () =>
        {
            var path = CaptureAndSaveBaseline(null);
            MessageBox.Show($"基线已写入：\n{path}", "OneBoard 基线采样", MessageBoxButton.OK, MessageBoxImage.Information);
        });

        menu.Items.Add(new Separator());
        AddMenuItem(menu, "退出 OneBoard", () => Shutdown(0));

        _trayIcon = new TaskbarIcon
        {
            ToolTipText = $"OneBoard v{HostBootstrap.HostVersion} (.NET 10 + WPF)",
            IconSource = CreateVectorTrayIcon(),
            ContextMenu = menu,
            NoLeftClickDelay = true
        };
        _trayIcon.ForceCreate();
    }

    private static void AddMenuItem(ContextMenu menu, string header, Action onClick)
    {
        var item = new MenuItem { Header = header };
        item.Click += (_, _) => onClick();
        menu.Items.Add(item);
    }

    private void ShowOrToggleCommandPalette()
    {
        if (_host is null) return;
        ToggleFloatingWindow(ref _commandPaletteWindow, () => new CommandPaletteWindow(_host.Launcher), () => _commandPaletteWindow = null);
    }

    private void ShowOrToggleClipboard()
    {
        if (_host is null) return;
        ToggleFloatingWindow(ref _clipboardWindow, () => new ClipboardHistoryWindow(_host.Clipboard), () => _clipboardWindow = null);
    }

    private void ShowOrToggleOverlay()
    {
        if (_overlaySession is not null)
        {
            var current = _overlaySession;
            _overlaySession = null;
            current.CloseAll();
            return;
        }

        var session = new MultiMonitorOverlaySession(_host?.Screenshot);
        _overlaySession = session;
        session.Closed += (_, _) =>
        {
            _overlaySession = null;
            GC.Collect(1, GCCollectionMode.Optimized, blocking: false);
        };
        session.Show();
    }

    private void ShowOrToggleFileStaging()
    {
        if (_host is null) return;
        ToggleFloatingWindow(ref _fileStagingWindow, () => new FileStagingDrawerWindow(_host.FileStaging), () => _fileStagingWindow = null);
    }

    private void ShowOrToggleTextTools()
    {
        if (_host is null) return;
        ToggleFloatingWindow(ref _textToolsWindow, () => new TextToolsWindow(_host.TextTools), () => _textToolsWindow = null);
    }

    private void ShowOrToggleAiHub()
    {
        if (_host is null) return;
        ToggleFloatingWindow(ref _aiHubWindow, () => new AiHubWindow(_host.AiHub), () => _aiHubWindow = null);
    }

    private void ShowOrToggleNetworkCapture()
    {
        if (_host is null) return;
        ToggleFloatingWindow(ref _networkCaptureWindow, () => new NetworkCaptureWindow(_host.NetworkCapture), () => _networkCaptureWindow = null);
    }

    private void ShowOrToggleLocalIntelligence()
    {
        if (_host is null) return;
        ToggleFloatingWindow(ref _localIntelligenceWindow, () => new LocalIntelligenceWindow(_host.LocalIntelligence, _host.LocalModels), () => _localIntelligenceWindow = null);
    }

    private void ShowOrToggleSystemStatus()
    {
        if (_host is null) return;
        ToggleFloatingWindow(ref _systemStatusWindow, () => new SystemStatusWindow(_host.SystemStatus), () => _systemStatusWindow = null);
    }

    private void ShowOrToggleTodoCalendar()
    {
        if (_host is null) return;
        ToggleFloatingWindow(ref _todoCalendarWindow, () => new TodoCalendarWindow(_host.TodoCalendar), () => _todoCalendarWindow = null);
    }

    private void ShowOrToggleGateway()
    {
        if (_host is null) return;
        ToggleFloatingWindow(ref _gatewayWindow, () => new GatewayWindow(_host.Gateway), () => _gatewayWindow = null);
    }

    private void ShowOrToggleThemeStudio()
    {
        ToggleFloatingWindow(ref _themeStudioWindow, () => new ThemeStudioWindow(), () => _themeStudioWindow = null);
    }

    private static void ToggleFloatingWindow<TWindow>(
        ref TWindow? slot,
        Func<TWindow> factory,
        Action clearSlot)
        where TWindow : Window
    {
        if (slot is not null)
        {
            var current = slot;
            clearSlot();
            current.Close();
            return;
        }

        var win = factory();
        slot = win;
        win.Closed += (_, _) =>
        {
            clearSlot();
            GC.Collect(1, GCCollectionMode.Optimized, blocking: false);
        };
        win.Show();
        win.Activate();
    }

    private static string CaptureAndSaveBaseline(string? outputPath)
    {
        var snapshot = StartupMetricsSampler.Capture(ManagedStartupWatch.Elapsed.TotalMilliseconds);
        var json = JsonSerializer.Serialize(snapshot, StartupMetricsSampler.JsonOptions);

        var target = string.IsNullOrWhiteSpace(outputPath)
            ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OneBoard", "phase0-baseline.json")
            : Path.GetFullPath(outputPath);

        var dir = Path.GetDirectoryName(target);
        if (!string.IsNullOrEmpty(dir))
        {
            Directory.CreateDirectory(dir);
        }

        File.WriteAllText(target, json);
        return target;
    }

    private static ImageSource CreateVectorTrayIcon()
    {
        var group = new DrawingGroup();
        group.Children.Add(new GeometryDrawing(new SolidColorBrush(Color.FromRgb(0x25, 0x63, 0xEB)), null, new RectangleGeometry(new Rect(0, 0, 16, 16), 4, 4)));
        group.Children.Add(new GeometryDrawing(Brushes.White, null, new EllipseGeometry(new Point(8, 8), 3.6, 3.6)));
        var image = new DrawingImage(group);
        image.Freeze();
        return image;
    }

    protected override void OnExit(ExitEventArgs e)
    {
        _overlaySession?.CloseAll();
        _commandPaletteWindow?.Close();
        _clipboardWindow?.Close();
        _fileStagingWindow?.Close();
        _textToolsWindow?.Close();
        _aiHubWindow?.Close();
        _networkCaptureWindow?.Close();
        _localIntelligenceWindow?.Close();
        _systemStatusWindow?.Close();
        _todoCalendarWindow?.Close();
        _gatewayWindow?.Close();
        _themeStudioWindow?.Close();

        if (_host is not null)
        {
            var restored = _host.NetworkCapture.ProxyLease.ReleaseLease();
            if (restored is not null)
            {
                WinInetProxyConfigurator.RestoreSnapshot(restored);
            }
        }

        _hotkeys?.Dispose();
        _trayIcon?.Dispose();
        _host?.Clipboard.Dispose();
        if (_host is not null)
        {
            var host = _host;
            Task.Run(async () => await host.DisposeAsync().ConfigureAwait(false)).GetAwaiter().GetResult();
        }

        _singleInstance?.Dispose();
        base.OnExit(e);
    }

    private sealed record LaunchOptions(
        bool SampleBaseline,
        bool OpenOverlay,
        bool AutoExit,
        bool CleanupMitmCert,
        int? ExitAfterMs,
        string? OutputPath);

    private static LaunchOptions ParseArgs(string[] args)
    {
        bool sample = false;
        bool overlay = false;
        bool autoExit = false;
        bool cleanupMitmCert = false;
        int? exitAfterMs = null;
        string? outputPath = null;

        for (int i = 0; i < args.Length; i++)
        {
            switch (args[i])
            {
                case "--sample-baseline":
                    sample = true;
                    autoExit = true;
                    break;
                case "--open-overlay":
                    overlay = true;
                    break;
                case "--cleanup-mitm-cert":
                    cleanupMitmCert = true;
                    break;
                case "--output" when i + 1 < args.Length:
                    outputPath = args[++i];
                    break;
                case "--exit-after-ms" when i + 1 < args.Length && int.TryParse(args[i + 1], out var ms):
                    exitAfterMs = ms;
                    i++;
                    break;
            }
        }

        return new LaunchOptions(sample, overlay, autoExit, cleanupMitmCert, exitAfterMs, outputPath);
    }
}

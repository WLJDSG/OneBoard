using System.IO;
using OneBoard.App.Modules.AiHub;
using OneBoard.App.Modules.Clipboard;
using OneBoard.App.Modules.FileStaging;
using OneBoard.App.Modules.Gateway;
using OneBoard.App.Modules.Launcher;
using OneBoard.App.Modules.LocalIntelligence;
using OneBoard.App.Modules.NetworkCapture;
using OneBoard.App.Modules.Screenshot;
using OneBoard.App.Modules.SystemStatus;
using OneBoard.App.Modules.TextTools;
using OneBoard.App.Modules.ThemeStudio;
using OneBoard.App.Modules.TodoCalendar;
using OneBoard.Data.Database;
using OneBoard.Data.Search;
using OneBoard.Data.Storage;
using OneBoard.PluginSDK;
using OneBoard.Runtime.EventBus;
using OneBoard.Runtime.Plugins;
using OneBoard.Runtime.Resources;

namespace OneBoard.App.Services;

/// <summary>
/// 宿主微内核组装根：统一初始化 ResourceManager、SQLite WAL、BlobStorage、FTS5、
/// 三级插件运行时以及 Windows 1.0 全量 12 个通用插件（严格排除 5 个纯 macOS 模块）。
/// </summary>
public sealed class HostBootstrap : IAsyncDisposable
{
    public const string HostVersion = "0.4.0";

    public string DataRoot { get; }
    public DomainEventBus EventBus { get; }
    public ResourceManager Resources { get; }
    public SqliteConnectionManager Database { get; }
    public BlobStorage Blobs { get; }
    public FullTextSearchService Search { get; }
    public TieredPluginRuntime PluginRuntime { get; }

    public ClipboardHistoryService Clipboard { get; }
    public LauncherCommandService Launcher { get; }
    public ScreenshotCaptureService Screenshot { get; }
    public FileStagingService FileStaging { get; }
    public TextToolsService TextTools { get; }
    public AiHubProxyService AiHub { get; }

    public NetworkCaptureService NetworkCapture { get; }
    public LocalIntelligenceService LocalIntelligence { get; }
    public HardwareAndModelManager LocalModels { get; }
    public SystemStatusService SystemStatus { get; }
    public TodoCalendarService TodoCalendar { get; }
    public GatewayProfileService Gateway { get; }
    public ThemeStudioService ThemeStudio { get; }

    public HostBootstrap(string? dataRoot = null)
    {
        DataRoot = string.IsNullOrWhiteSpace(dataRoot)
            ? Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "OneBoard")
            : Path.GetFullPath(dataRoot);
        Directory.CreateDirectory(DataRoot);

        EventBus = new DomainEventBus();
        Resources = new ResourceManager(EventBus);
        Database = new SqliteConnectionManager(Path.Combine(DataRoot, "oneboard.db"));
        Blobs = new BlobStorage(Path.Combine(DataRoot, "blobs"));
        Search = new FullTextSearchService(Database);
        PluginRuntime = new TieredPluginRuntime(EventBus, HostVersion);

        Clipboard = new ClipboardHistoryService(Database, Blobs, Search, EventBus);
        Launcher = new LauncherCommandService();
        Screenshot = new ScreenshotCaptureService(Blobs, EventBus);
        FileStaging = new FileStagingService();
        TextTools = new TextToolsService();
        AiHub = new AiHubProxyService(Resources, PluginRuntime);

        NetworkCapture = new NetworkCaptureService(Resources, PluginRuntime, DataRoot);
        LocalIntelligence = new LocalIntelligenceService(Resources, PluginRuntime);
        LocalModels = new HardwareAndModelManager(Path.Combine(DataRoot, "models"));
        SystemStatus = new SystemStatusService();
        TodoCalendar = new TodoCalendarService(Database);
        Gateway = new GatewayProfileService();
        ThemeStudio = new ThemeStudioService();
    }

    public async Task InitializeAsync(CancellationToken cancellationToken = default)
    {
        await MigrationManager.ApplyCoreMigrationsAsync(Database, cancellationToken);
        await TodoCalendar.InitializeSchemaAsync(cancellationToken);
        RegisterWindowsBuiltinManifests();
        RegisterDefaultLauncherCommands();
    }

    private void RegisterWindowsBuiltinManifests()
    {
        var specs = new (string Json, string[] Grants)[]
        {
            (
                """
                {
                  "id": "com.oneboard.plugin.clipboard",
                  "name": "Clipboard",
                  "version": "0.4.0",
                  "pluginApiVersion": 2,
                  "kind": "builtin",
                  "tier": "hot",
                  "resourceBudget": { "maxMemoryMB": 32, "idleTimeoutSec": 60, "maxConcurrentTasks": 2 },
                  "platforms": { "windows": { "entry": "OneBoard.App.Modules.Clipboard" } },
                  "permissions": ["clipboard.read", "clipboard.write"]
                }
                """,
                [PluginPermissions.ClipboardRead, PluginPermissions.ClipboardWrite]
            ),
            (
                """
                {
                  "id": "com.oneboard.plugin.launcher",
                  "name": "Launcher",
                  "version": "0.4.0",
                  "pluginApiVersion": 2,
                  "kind": "builtin",
                  "tier": "hot",
                  "resourceBudget": { "maxMemoryMB": 32, "idleTimeoutSec": 60, "maxConcurrentTasks": 2 },
                  "platforms": { "windows": { "entry": "OneBoard.App.Modules.Launcher" } },
                  "permissions": ["launcher.commands"]
                }
                """,
                [PluginPermissions.LauncherCommands]
            ),
            (
                """
                {
                  "id": "com.oneboard.plugin.screenshot",
                  "name": "Screenshot",
                  "version": "0.4.0",
                  "pluginApiVersion": 2,
                  "kind": "builtin",
                  "tier": "hot",
                  "resourceBudget": { "maxMemoryMB": 48, "idleTimeoutSec": 60, "maxConcurrentTasks": 2 },
                  "platforms": { "windows": { "entry": "OneBoard.App.Modules.Screenshot" } },
                  "permissions": ["screenRecording", "clipboard.write"]
                }
                """,
                [PluginPermissions.ScreenRecording, PluginPermissions.ClipboardWrite]
            ),
            (
                """
                {
                  "id": "com.oneboard.plugin.file-staging",
                  "name": "File Staging",
                  "version": "0.4.0",
                  "pluginApiVersion": 2,
                  "kind": "builtin",
                  "tier": "lazy",
                  "resourceBudget": { "maxMemoryMB": 32, "idleTimeoutSec": 60, "maxConcurrentTasks": 2 },
                  "platforms": { "windows": { "entry": "OneBoard.App.Modules.FileStaging" } },
                  "permissions": ["filesystem.selected"]
                }
                """,
                [PluginPermissions.FilesystemSelected]
            ),
            (
                """
                {
                  "id": "com.oneboard.plugin.text-tools",
                  "name": "Text Tools",
                  "version": "0.4.0",
                  "pluginApiVersion": 2,
                  "kind": "builtin",
                  "tier": "lazy",
                  "resourceBudget": { "maxMemoryMB": 32, "idleTimeoutSec": 60, "maxConcurrentTasks": 2 },
                  "platforms": { "windows": { "entry": "OneBoard.App.Modules.TextTools" } },
                  "permissions": ["clipboard.read", "clipboard.write"]
                }
                """,
                [PluginPermissions.ClipboardRead, PluginPermissions.ClipboardWrite]
            ),
            (
                """
                {
                  "id": "com.oneboard.plugin.ai-hub",
                  "name": "AI Hub",
                  "version": "0.4.0",
                  "pluginApiVersion": 2,
                  "kind": "builtin",
                  "tier": "isolatedProcess",
                  "resourceBudget": { "maxMemoryMB": 64, "idleTimeoutSec": 180, "maxConcurrentTasks": 4 },
                  "platforms": { "windows": { "entry": "engines/oneboard-proxy.exe" } },
                  "permissions": ["network", "localNetwork"]
                }
                """,
                [PluginPermissions.Network, PluginPermissions.LocalNetwork]
            ),
            (
                """
                {
                  "id": "com.oneboard.plugin.network-capture",
                  "name": "Network Capture",
                  "version": "0.4.0",
                  "pluginApiVersion": 2,
                  "kind": "builtin",
                  "tier": "isolatedProcess",
                  "resourceBudget": { "maxMemoryMB": 24, "idleTimeoutSec": 60, "maxConcurrentTasks": 4 },
                  "platforms": { "windows": { "entry": "engines/oneboard-capture.exe" } },
                  "permissions": ["network", "localNetwork"]
                }
                """,
                [PluginPermissions.Network, PluginPermissions.LocalNetwork]
            ),
            (
                """
                {
                  "id": "com.oneboard.plugin.local-intelligence",
                  "name": "Local Intelligence",
                  "version": "0.4.0",
                  "pluginApiVersion": 2,
                  "kind": "builtin",
                  "tier": "isolatedProcess",
                  "resourceBudget": { "maxMemoryMB": 128, "idleTimeoutSec": 120, "maxConcurrentTasks": 2 },
                  "platforms": { "windows": { "entry": "engines/oneboard-indexer.exe" } },
                  "permissions": ["filesystem.selected", "screenRecording"]
                }
                """,
                [PluginPermissions.FilesystemSelected, PluginPermissions.ScreenRecording]
            ),
            (
                """
                {
                  "id": "com.oneboard.plugin.system-status",
                  "name": "System Status",
                  "version": "0.4.0",
                  "pluginApiVersion": 2,
                  "kind": "builtin",
                  "tier": "lazy",
                  "resourceBudget": { "maxMemoryMB": 24, "idleTimeoutSec": 60, "maxConcurrentTasks": 2 },
                  "platforms": { "windows": { "entry": "OneBoard.App.Modules.SystemStatus" } },
                  "permissions": ["localNetwork"]
                }
                """,
                [PluginPermissions.LocalNetwork]
            ),
            (
                """
                {
                  "id": "com.oneboard.plugin.todo-calendar",
                  "name": "Todo & Calendar",
                  "version": "0.4.0",
                  "pluginApiVersion": 2,
                  "kind": "builtin",
                  "tier": "lazy",
                  "resourceBudget": { "maxMemoryMB": 24, "idleTimeoutSec": 60, "maxConcurrentTasks": 2 },
                  "platforms": { "windows": { "entry": "OneBoard.App.Modules.TodoCalendar" } },
                  "permissions": ["notifications"]
                }
                """,
                [PluginPermissions.Notifications]
            ),
            (
                """
                {
                  "id": "com.oneboard.plugin.gateway",
                  "name": "Gateway",
                  "version": "0.4.0",
                  "pluginApiVersion": 2,
                  "kind": "builtin",
                  "tier": "lazy",
                  "resourceBudget": { "maxMemoryMB": 16, "idleTimeoutSec": 60, "maxConcurrentTasks": 1 },
                  "platforms": { "windows": { "entry": "OneBoard.App.Modules.Gateway" } },
                  "permissions": ["localNetwork"]
                }
                """,
                [PluginPermissions.LocalNetwork]
            ),
            (
                """
                {
                  "id": "com.oneboard.plugin.theme-studio",
                  "name": "Theme Studio",
                  "version": "0.4.0",
                  "pluginApiVersion": 2,
                  "kind": "theme",
                  "tier": "lazy",
                  "resourceBudget": { "maxMemoryMB": 16, "idleTimeoutSec": 60, "maxConcurrentTasks": 1 },
                  "platforms": { "windows": { "entry": "OneBoard.App.Modules.ThemeStudio" } },
                  "permissions": ["filesystem.selected"]
                }
                """,
                [PluginPermissions.FilesystemSelected]
            )
        };

        foreach (var (json, grants) in specs)
        {
            var result = PluginRuntime.RegisterFromManifestJson(json, grants, isTrustedOfficial: true);
            if (!result.IsValid)
            {
                throw new InvalidOperationException($"Builtin manifest registration failed: {result.ErrorMessage}");
            }
        }
    }

    private void RegisterDefaultLauncherCommands()
    {
        Launcher.RegisterCommand(new LauncherCommand(
            Id: "cmd.clipboard",
            Title: "剪贴板历史",
            Subtitle: "检索与回填最近剪贴板记录 (Alt+V)",
            Keywords: "clipboard history paste 剪贴板",
            Category: "高频工具"));

        Launcher.RegisterCommand(new LauncherCommand(
            Id: "cmd.screenshot",
            Title: "区域截图与标注",
            Subtitle: "Per-Monitor V2 DPI 物理像素截图 (Alt+A)",
            Keywords: "screenshot capture ocr 截图",
            Category: "高频工具"));

        Launcher.RegisterCommand(new LauncherCommand(
            Id: "cmd.file-staging",
            Title: "文件暂存磁吸抽屉",
            Subtitle: "在屏幕左/右边缘打开拖放暂存抽屉",
            Keywords: "file staging drawer drop 文件暂存",
            Category: "高频工具"));

        Launcher.RegisterCommand(new LauncherCommand(
            Id: "cmd.text-tools",
            Title: "文本工具箱 (CoreRust)",
            Subtitle: "JSON 格式化/压缩、隐私脱敏、CSV 转 Markdown 表格",
            Keywords: "text json markdown redact 文本工具",
            Category: "开发工具"));

        Launcher.RegisterCommand(new LauncherCommand(
            Id: "cmd.ai-hub",
            Title: "AI Hub 代理控制台",
            Subtitle: "按需启停 oneboard-proxy 独立引擎与供应商配置",
            Keywords: "ai hub proxy llm ollama 代理",
            Category: "AI 工具"));
    }

    public async ValueTask DisposeAsync()
    {
        AiHub.StopProxy();
        NetworkCapture.StopCapture();
        LocalIntelligence.StopAllLocalEngines();
        Resources.Dispose();
        await Database.DisposeAsync().ConfigureAwait(false);
    }
}

//! OneBoard 跨平台共享契约：DTO、错误码、插件三级加载枚举、权限风险分级、
//! v2 清单向后兼容模型与基础去重原语。

pub mod automation;
pub mod mcp;
pub mod mcp_config;

use serde::{Deserialize, Deserializer, Serialize};
use std::cmp::Ordering;
use std::fmt;

/// 当前宿主微内核支持的插件 API 主版本（与 macOS `OneBoardPluginAPIVersion` 对齐）。
pub const ONEBOARD_PLUGIN_API_VERSION: u32 = 2;

/// FFI 契约版本号。
pub const ONEBOARD_CONTRACT_ABI_VERSION: u32 = 1;

/// 跨平台统一错误码（`#[repr(i32)]` 供 C-ABI / Swift / C# P/Invoke 共享）。
#[repr(i32)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum ErrorCode {
    Ok = 0,
    InvalidArgument = 1,
    InvalidPluginId = 2,
    EmptyField = 3,
    UnsafeEntryPath = 4,
    UnsupportedPluginApi = 5,
    UnsupportedHostVersion = 6,
    PermissionDenied = 7,
    ResourceBudgetExceeded = 8,
    SerializationError = 9,
    InternalError = 100,
}

/// 插件三级按需加载模型（`hot` / `lazy` / `isolatedProcess`）。
#[repr(u8)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum PluginTier {
    /// 高频轻量监听预热，关闭窗口即销毁 UI 树。
    Hot = 0,
    /// 启动仅扫 manifest.json 零动态库加载，首次触发加载，关闭窗口释放视图与缓存。
    #[default]
    Lazy = 1,
    /// 重型引擎（LLM/OCR/抓包/索引）及高危或第三方插件强制独立子进程，空闲超时退出归零。
    IsolatedProcess = 2,
}

/// 插件运行轨道类型（与 `OneBoard/Core/Plugins/PluginManifest.swift` 保持一致）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum PluginKind {
    Builtin,
    NativeBundle,
    #[default]
    Js,
    Helper,
    Theme,
}

/// 权限风险等级。
#[repr(u8)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PermissionRiskLevel {
    Low = 0,
    Medium = 1,
    High = 2,
}

/// 插件声明权限枚举（与 `OneBoardPluginPermission` 13 项完全对齐）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum PluginPermission {
    #[serde(rename = "clipboard.read")]
    ClipboardRead,
    #[serde(rename = "clipboard.write")]
    ClipboardWrite,
    #[serde(rename = "network")]
    Network,
    #[serde(rename = "filesystem.selected")]
    FilesystemSelected,
    #[serde(rename = "shell")]
    Shell,
    #[serde(rename = "notifications")]
    Notifications,
    #[serde(rename = "launcher.commands")]
    LauncherCommands,
    #[serde(rename = "accessibility")]
    Accessibility,
    #[serde(rename = "pasteboard")]
    Pasteboard,
    #[serde(rename = "screenRecording")]
    ScreenRecording,
    #[serde(rename = "fullDiskAccess")]
    FullDiskAccess,
    #[serde(rename = "automation")]
    Automation,
    #[serde(rename = "localNetwork")]
    LocalNetwork,
}

impl PluginPermission {
    /// 返回权限风险等级，与跨平台插件 SDK 规范一致。
    pub const fn risk_level(self) -> PermissionRiskLevel {
        match self {
            Self::Notifications | Self::LauncherCommands => PermissionRiskLevel::Low,
            Self::ClipboardRead
            | Self::ClipboardWrite
            | Self::Pasteboard
            | Self::Network
            | Self::FilesystemSelected
            | Self::LocalNetwork => PermissionRiskLevel::Medium,
            Self::Shell
            | Self::Accessibility
            | Self::ScreenRecording
            | Self::FullDiskAccess
            | Self::Automation => PermissionRiskLevel::High,
        }
    }

    /// 高危系统控制/磁盘/脚本权限在不可信或重型插件下要求独立进程隔离。
    pub const fn requires_isolation_for_untrusted(self) -> bool {
        matches!(self, Self::Shell | Self::FullDiskAccess | Self::Automation)
    }
}

/// 前向兼容数组反序列化器：忽略未知权限或未来枚举值，不阻断老客户端解码。
fn deserialize_lossy_vec<'de, D, T>(deserializer: D) -> Result<Vec<T>, D::Error>
where
    D: Deserializer<'de>,
    T: for<'a> Deserialize<'a>,
{
    let raw_items = Option::<Vec<serde_json::Value>>::deserialize(deserializer)?;
    let Some(items) = raw_items else {
        return Ok(Vec::new());
    };
    let mut out = Vec::with_capacity(items.len());
    for item in items {
        if let Ok(parsed) = serde_json::from_value::<T>(item) {
            out.push(parsed);
        }
    }
    Ok(out)
}

/// 插件资源预算配置（禁止无界缓存与无界并发）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ResourceBudget {
    /// 单插件内存上限（MB），必须 > 0。
    #[serde(rename = "maxMemoryMB")]
    pub max_memory_mb: u32,
    /// 空闲回收超时（秒），必须 > 0。
    pub idle_timeout_sec: u32,
    /// 最大并发任务数，必须 > 0。
    pub max_concurrent_tasks: u32,
}

impl Default for ResourceBudget {
    fn default() -> Self {
        Self {
            max_memory_mb: 64,
            idle_timeout_sec: 60,
            max_concurrent_tasks: 2,
        }
    }
}

/// 单平台二进制入口与最低系统版本声明。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlatformEntry {
    pub entry: String,
    #[serde(default)]
    pub min_os_version: Option<String>,
}

/// 跨平台入口映射（若某平台缺失，则插件市场索引自动过滤隐藏）。
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlatformEntries {
    #[serde(default)]
    pub macos: Option<PlatformEntry>,
    #[serde(default)]
    pub windows: Option<PlatformEntry>,
}

/// 向后兼容的 v2 插件清单结构（兼容 macOS 存量 `manifest.json`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginManifestV2 {
    pub id: String,
    pub name: String,
    pub version: String,
    #[serde(default)]
    pub plugin_api_version: Option<u32>,
    #[serde(default)]
    pub min_host_version: Option<String>,
    #[serde(default)]
    pub kind: PluginKind,
    #[serde(default)]
    pub entry: Option<String>,
    #[serde(default)]
    pub helper_entry: Option<String>,
    #[serde(default)]
    pub tier: PluginTier,
    #[serde(default)]
    pub resource_budget: Option<ResourceBudget>,
    #[serde(default)]
    pub platforms: Option<PlatformEntries>,
    #[serde(default, deserialize_with = "deserialize_lossy_vec")]
    pub permissions: Vec<PluginPermission>,
    #[serde(default)]
    pub data_subdirectories: Option<Vec<String>>,
}

/// 跨平台统一领域事件名称。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum DomainEventKind {
    ClipboardChanged,
    ScreenshotCaptured,
    PluginActivated,
    ResourcePressure,
    NetworkCaptured,
    TaskCompleted,
}

/// 宿主六维内存分账快照 DTO（与《跨平台性能与资源管理规范》2.2 对齐）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HostMemorySnapshot {
    pub host_private_bytes: u64,
    pub host_working_set_bytes: u64,
    pub plugin_bytes: u64,
    pub engine_subprocess_bytes: u64,
    pub gpu_dedicated_bytes: u64,
    pub sqlite_page_cache_bytes: u64,
    pub blob_cache_bytes: u64,
}

impl HostMemorySnapshot {
    pub const fn host_private_mb(&self) -> f64 {
        self.host_private_bytes as f64 / (1024.0 * 1024.0)
    }

    pub const fn total_attributed_bytes(&self) -> u64 {
        self.host_private_bytes
            .saturating_add(self.engine_subprocess_bytes)
            .saturating_add(self.gpu_dedicated_bytes)
    }
}

/// 契约校验错误。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ContractError {
    pub code: ErrorCode,
    pub message: String,
}

impl ContractError {
    pub fn new(code: ErrorCode, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }
}

impl fmt::Display for ContractError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "[{:?}] {}", self.code, self.message)
    }
}

impl std::error::Error for ContractError {}

/// 校验 Reverse-DNS 插件 ID（`^[a-z0-9]+(\.[a-z0-9-]+){2,}$`）。
pub fn is_valid_plugin_id(id: &str) -> bool {
    let trimmed = id.trim();
    let segments: Vec<&str> = trimmed.split('.').collect();
    if segments.len() < 3 {
        return false;
    }
    let first = segments[0];
    if first.is_empty()
        || !first
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit())
    {
        return false;
    }
    segments[1..].iter().all(|seg| {
        !seg.is_empty()
            && seg
                .bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
    })
}

/// 校验相对入口路径，阻断绝对路径与目录穿越。
pub fn validate_relative_path(path: &str, field: &str) -> Result<(), ContractError> {
    let trimmed = path.trim();
    if trimmed.is_empty() {
        return Err(ContractError::new(
            ErrorCode::EmptyField,
            format!("Required path field is empty: {field}"),
        ));
    }
    if trimmed.starts_with('/') || trimmed.starts_with('~') || trimmed.contains('\\') {
        return Err(ContractError::new(
            ErrorCode::UnsafeEntryPath,
            format!("Unsafe plugin path in {field}: {trimmed}"),
        ));
    }
    for component in trimmed.split('/') {
        if component == ".." || component == "." {
            return Err(ContractError::new(
                ErrorCode::UnsafeEntryPath,
                format!("Path traversal rejected in {field}: {trimmed}"),
            ));
        }
    }
    Ok(())
}

/// 语义化版本比较（忽略 `-prerelease` 后缀，与 Swift 端 `compareSemVer` 一致）。
pub fn compare_semver(lhs: &str, rhs: &str) -> Ordering {
    fn parse(v: &str) -> Vec<u64> {
        let core = v.trim().split('-').next().unwrap_or("");
        core.split('.')
            .map(|part| part.parse::<u64>().unwrap_or(0))
            .collect()
    }
    let a = parse(lhs);
    let b = parse(rhs);
    let len = a.len().max(b.len());
    for i in 0..len {
        let av = a.get(i).copied().unwrap_or(0);
        let bv = b.get(i).copied().unwrap_or(0);
        match av.cmp(&bv) {
            Ordering::Equal => continue,
            non_eq => return non_eq,
        }
    }
    Ordering::Equal
}

/// 校验 v2 插件清单合法性。
pub fn validate_manifest(
    manifest: &PluginManifestV2,
    current_host_version: Option<&str>,
) -> Result<(), ContractError> {
    if !is_valid_plugin_id(&manifest.id) {
        return Err(ContractError::new(
            ErrorCode::InvalidPluginId,
            format!("Invalid plugin ID: {}", manifest.id),
        ));
    }
    if manifest.name.trim().is_empty() {
        return Err(ContractError::new(
            ErrorCode::EmptyField,
            "Required manifest field is empty: name",
        ));
    }
    if manifest.version.trim().is_empty() {
        return Err(ContractError::new(
            ErrorCode::EmptyField,
            "Required manifest field is empty: version",
        ));
    }
    if let Some(api_ver) = manifest.plugin_api_version {
        if api_ver > ONEBOARD_PLUGIN_API_VERSION {
            return Err(ContractError::new(
                ErrorCode::UnsupportedPluginApi,
                format!(
                    "Plugin requires API v{api_ver} (host supports up to v{ONEBOARD_PLUGIN_API_VERSION})"
                ),
            ));
        }
    }
    if let (Some(required), Some(current)) = (
        manifest
            .min_host_version
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty()),
        current_host_version
            .map(str::trim)
            .filter(|s| !s.is_empty()),
    ) {
        if compare_semver(current, required) == Ordering::Less {
            return Err(ContractError::new(
                ErrorCode::UnsupportedHostVersion,
                format!("Plugin requires OneBoard >= {required} (current: {current})"),
            ));
        }
    }

    let has_platform_entries = manifest
        .platforms
        .as_ref()
        .is_some_and(|p| p.macos.is_some() || p.windows.is_some());

    if let Some(entry) = manifest.entry.as_deref() {
        validate_relative_path(entry, "entry")?;
    } else if !has_platform_entries {
        return Err(ContractError::new(
            ErrorCode::EmptyField,
            "Manifest must specify entry or platforms.{macos,windows}",
        ));
    }

    if let Some(platforms) = &manifest.platforms {
        if let Some(mac) = &platforms.macos {
            validate_relative_path(&mac.entry, "platforms.macos.entry")?;
        }
        if let Some(win) = &platforms.windows {
            validate_relative_path(&win.entry, "platforms.windows.entry")?;
        }
    }

    if let Some(helper) = manifest
        .helper_entry
        .as_deref()
        .filter(|s| !s.trim().is_empty())
    {
        validate_relative_path(helper, "helperEntry")?;
    }

    if let Some(dirs) = &manifest.data_subdirectories {
        for dir in dirs {
            validate_relative_path(dir, "dataSubdirectories")?;
        }
    }

    if let Some(budget) = &manifest.resource_budget {
        if budget.max_memory_mb == 0
            || budget.idle_timeout_sec == 0
            || budget.max_concurrent_tasks == 0
        {
            return Err(ContractError::new(
                ErrorCode::ResourceBudgetExceeded,
                "ResourceBudget fields must all be greater than 0 (unbounded budgets are forbidden)",
            ));
        }
    }

    Ok(())
}

/// 快速确定性 64 位 FNV-1a 哈希，用于剪贴板与帧去重基线验证。
pub fn fnv1a_64_hash(bytes: &[u8]) -> u64 {
    const OFFSET_BASIS: u64 = 0xcbf2_9ce4_8422_2325;
    const PRIME: u64 = 0x0100_0000_01b3;
    let mut hash = OFFSET_BASIS;
    for &byte in bytes {
        hash ^= u64::from(byte);
        hash = hash.wrapping_mul(PRIME);
    }
    hash
}

/// 剪贴板文本归一化（统一换行符并裁剪首尾空白），供去重与检索共用。
pub fn normalize_clipboard_text(input: &str) -> String {
    let trimmed = input.trim();
    if !trimmed.contains('\r') {
        return trimmed.to_owned();
    }
    let mut out = String::with_capacity(trimmed.len());
    let mut chars = trimmed.chars().peekable();
    while let Some(ch) = chars.next() {
        if ch == '\r' {
            if chars.peek() == Some(&'\n') {
                chars.next();
            }
            out.push('\n');
        } else {
            out.push(ch);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_cross_platform_v2_manifest() {
        let raw = r#"{
            "id": "com.oneboard.plugin.screenshot",
            "name": "截图与标注",
            "version": "1.2.0",
            "pluginApiVersion": 2,
            "minHostVersion": "1.2.0",
            "kind": "nativeBundle",
            "tier": "hot",
            "resourceBudget": {
                "maxMemoryMB": 80,
                "idleTimeoutSec": 60,
                "maxConcurrentTasks": 2
            },
            "platforms": {
                "macos": { "entry": "Screenshot.bundle", "minOsVersion": "15.0" },
                "windows": { "entry": "OneBoard.Plugin.Screenshot.dll", "minOsVersion": "10.0.22000" }
            },
            "permissions": ["screenRecording", "clipboard.write", "future.unknown.permission"]
        }"#;

        let manifest: PluginManifestV2 = serde_json::from_str(raw).expect("valid v2 manifest");
        assert_eq!(manifest.tier, PluginTier::Hot);
        assert_eq!(manifest.permissions.len(), 2);
        assert!(validate_manifest(&manifest, Some("1.2.0")).is_ok());
    }

    #[test]
    fn remains_backward_compatible_with_legacy_macos_manifest() {
        let raw = r#"{
            "id": "com.oneboard.plugin.text-tools",
            "name": "文本工具",
            "version": "1.0.0",
            "kind": "nativeBundle",
            "entry": "TextTools.bundle"
        }"#;

        let manifest: PluginManifestV2 = serde_json::from_str(raw).expect("legacy manifest");
        assert_eq!(manifest.tier, PluginTier::Lazy);
        assert!(manifest.platforms.is_none());
        assert!(validate_manifest(&manifest, Some("1.0.0")).is_ok());
    }

    #[test]
    fn rejects_path_traversal_and_unbounded_budget() {
        let raw = r#"{
            "id": "com.oneboard.plugin.bad",
            "name": "Bad",
            "version": "1.0.0",
            "entry": "../escape.dll"
        }"#;
        let manifest: PluginManifestV2 = serde_json::from_str(raw).unwrap();
        let err = validate_manifest(&manifest, None).unwrap_err();
        assert_eq!(err.code, ErrorCode::UnsafeEntryPath);

        let raw_budget = r#"{
            "id": "com.oneboard.plugin.unbounded",
            "name": "Unbounded",
            "version": "1.0.0",
            "entry": "ok.dll",
            "resourceBudget": { "maxMemoryMB": 0, "idleTimeoutSec": 60, "maxConcurrentTasks": 1 }
        }"#;
        let manifest_budget: PluginManifestV2 = serde_json::from_str(raw_budget).unwrap();
        let err_budget = validate_manifest(&manifest_budget, None).unwrap_err();
        assert_eq!(err_budget.code, ErrorCode::ResourceBudgetExceeded);
    }

    #[test]
    fn normalizes_crlf_and_hashes_deterministically() {
        let normalized = normalize_clipboard_text("  hello\r\nworld\rfoo  ");
        assert_eq!(normalized, "hello\nworld\nfoo");
        assert_eq!(
            fnv1a_64_hash(normalized.as_bytes()),
            fnv1a_64_hash(b"hello\nworld\nfoo")
        );
    }
}

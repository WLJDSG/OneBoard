//! OneBoard 跨平台共享数据领域核心：有界缓存原语、剪贴板指纹去重、
//! 命令/历史搜索评分排序与统一 SQLite WAL 迁移基线。

use oneboard_contracts::{fnv1a_64_hash, normalize_clipboard_text};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet, VecDeque};
use std::hash::Hash;

/// 统一 SQLite 强制配置基线（与《跨平台性能与资源管理规范》第 4 节完全对齐）。
pub const SQLITE_PRAGMA_BASELINE: &[&str] = &[
    "PRAGMA journal_mode = WAL;",
    "PRAGMA synchronous = NORMAL;",
    "PRAGMA busy_timeout = 5000;",
    "PRAGMA cache_size = -16384;",
    "PRAGMA temp_store = MEMORY;",
];

/// 单大对象入驻内存缓存的上限阈值（256 KB，超过必须落盘 BlobStorage）。
pub const MAX_IN_MEMORY_BLOB_BYTES: usize = 256 * 1024;

/// 跨平台统一 SQLite 版本化迁移定义。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SchemaMigration {
    pub version: u32,
    pub name: &'static str,
    pub sql: &'static str,
}

pub const CORE_MIGRATIONS: &[SchemaMigration] = &[
    SchemaMigration {
        version: 1,
        name: "create_clipboard_and_fts5",
        sql: r#"
            CREATE TABLE IF NOT EXISTS clipboard_items (
                id TEXT PRIMARY KEY,
                kind TEXT NOT NULL,
                fingerprint INTEGER NOT NULL,
                preview_text TEXT NOT NULL,
                blob_sha256 TEXT,
                byte_size INTEGER NOT NULL,
                source_app TEXT,
                pinned INTEGER NOT NULL DEFAULT 0,
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_clipboard_fingerprint ON clipboard_items(fingerprint);
            CREATE INDEX IF NOT EXISTS idx_clipboard_updated_at ON clipboard_items(updated_at_ms DESC);
            CREATE VIRTUAL TABLE IF NOT EXISTS clipboard_fts USING fts5(
                id UNINDEXED,
                preview_text,
                source_app
            );
        "#,
    },
    SchemaMigration {
        version: 2,
        name: "create_blob_and_sync_state",
        sql: r#"
            CREATE TABLE IF NOT EXISTS blob_objects (
                sha256 TEXT PRIMARY KEY,
                byte_size INTEGER NOT NULL,
                ref_count INTEGER NOT NULL DEFAULT 1,
                created_at_ms INTEGER NOT NULL
            );
            CREATE TABLE IF NOT EXISTS sync_state (
                item_key TEXT PRIMARY KEY,
                etag TEXT,
                content_sha256 TEXT NOT NULL,
                modified_at_ms INTEGER NOT NULL,
                deleted INTEGER NOT NULL DEFAULT 0
            );
        "#,
    },
];

/// 严格有界内存缓存（同时约束条目数、字节数与 TTL，零容忍无界缓存）。
#[derive(Debug)]
pub struct BoundedCache<K, V> {
    max_entries: usize,
    max_bytes: usize,
    ttl_ms: u64,
    current_bytes: usize,
    entries: HashMap<K, CacheEntry<V>>,
    order: VecDeque<K>,
}

#[derive(Debug)]
struct CacheEntry<V> {
    value: V,
    byte_size: usize,
    expires_at_ms: u64,
}

impl<K, V> BoundedCache<K, V>
where
    K: Eq + Hash + Clone,
{
    pub fn new(max_entries: usize, max_bytes: usize, ttl_ms: u64) -> Self {
        assert!(max_entries > 0, "BoundedCache max_entries must be > 0");
        assert!(max_bytes > 0, "BoundedCache max_bytes must be > 0");
        assert!(ttl_ms > 0, "BoundedCache ttl_ms must be > 0");
        Self {
            max_entries,
            max_bytes,
            ttl_ms,
            current_bytes: 0,
            entries: HashMap::new(),
            order: VecDeque::new(),
        }
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    pub fn current_bytes(&self) -> usize {
        self.current_bytes
    }

    /// 插入缓存项；若单对象超过 `max_bytes`（例如 >256KB 大图），直接拒绝入驻常驻缓存并返回 `false`。
    pub fn insert(&mut self, key: K, value: V, byte_size: usize, now_ms: u64) -> bool {
        if byte_size > self.max_bytes {
            return false;
        }
        self.evict_expired(now_ms);
        if let Some(old) = self.entries.remove(&key) {
            self.current_bytes = self.current_bytes.saturating_sub(old.byte_size);
            self.order.retain(|k| k != &key);
        }

        while self.entries.len() >= self.max_entries
            || self.current_bytes.saturating_add(byte_size) > self.max_bytes
        {
            if let Some(oldest_key) = self.order.pop_front() {
                if let Some(removed) = self.entries.remove(&oldest_key) {
                    self.current_bytes = self.current_bytes.saturating_sub(removed.byte_size);
                }
            } else {
                break;
            }
        }

        self.entries.insert(
            key.clone(),
            CacheEntry {
                value,
                byte_size,
                expires_at_ms: now_ms.saturating_add(self.ttl_ms),
            },
        );
        self.order.push_back(key);
        self.current_bytes = self.current_bytes.saturating_add(byte_size);
        true
    }

    pub fn get(&mut self, key: &K, now_ms: u64) -> Option<&V> {
        let expired = self
            .entries
            .get(key)
            .is_some_and(|entry| entry.expires_at_ms <= now_ms);
        if expired {
            if let Some(removed) = self.entries.remove(key) {
                self.current_bytes = self.current_bytes.saturating_sub(removed.byte_size);
                self.order.retain(|k| k != key);
            }
            return None;
        }
        self.entries.get(key).map(|entry| &entry.value)
    }

    pub fn evict_expired(&mut self, now_ms: u64) -> usize {
        let mut removed_count = 0usize;
        let expired_keys: Vec<K> = self
            .entries
            .iter()
            .filter_map(|(k, v)| (v.expires_at_ms <= now_ms).then(|| k.clone()))
            .collect();
        for key in expired_keys {
            if let Some(entry) = self.entries.remove(&key) {
                self.current_bytes = self.current_bytes.saturating_sub(entry.byte_size);
                removed_count += 1;
            }
            self.order.retain(|k| k != &key);
        }
        removed_count
    }

    pub fn clear(&mut self) {
        self.entries.clear();
        self.order.clear();
        self.current_bytes = 0;
    }
}

/// 剪贴板条目类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ClipboardContentKind {
    PlainText,
    RichText,
    Image,
    Files,
    Color,
    Link,
}

/// 剪贴板记录 DTO（供双端剪贴板去重与检索复用）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClipboardRecord {
    pub id: String,
    pub kind: ClipboardContentKind,
    pub content: String,
    pub source_app: Option<String>,
    pub updated_at_ms: i64,
    pub pinned: bool,
}

/// 计算剪贴板去重指纹：文本先归一化换行与首尾空白，避免跨平台 CRLF/LF 重复入库。
pub fn compute_clipboard_fingerprint(kind: ClipboardContentKind, content: &str) -> u64 {
    let normalized = match kind {
        ClipboardContentKind::PlainText | ClipboardContentKind::Link | ClipboardContentKind::Color => {
            normalize_clipboard_text(content)
        }
        _ => content.to_owned(),
    };
    let mut buf = Vec::with_capacity(normalized.len() + 2);
    buf.push(kind as u8);
    buf.push(b':');
    buf.extend_from_slice(normalized.as_bytes());
    fnv1a_64_hash(&buf)
}

/// 按指纹去重并按 `pinned DESC, updated_at_ms DESC` 稳定排序。
pub fn deduplicate_clipboard_records(mut records: Vec<ClipboardRecord>) -> Vec<ClipboardRecord> {
    records.sort_by(|a, b| {
        b.pinned
            .cmp(&a.pinned)
            .then_with(|| b.updated_at_ms.cmp(&a.updated_at_ms))
            .then_with(|| a.id.cmp(&b.id))
    });
    let mut seen = HashSet::with_capacity(records.len());
    records.retain(|rec| seen.insert(compute_clipboard_fingerprint(rec.kind, &rec.content)));
    records
}

/// 跨平台命令面板 / 剪贴板模糊匹配评分器（返回 0..=1000，0 表示未命中）。
/// 规则：完全匹配(1000) > 前缀匹配(800+) > 词边界子串(650+) > 普通子串(500+) > 有序子序列(100..450)。
pub fn score_search_match(query: &str, candidate: &str) -> i32 {
    let q = query.trim().to_lowercase();
    let c = candidate.trim().to_lowercase();
    if q.is_empty() || c.is_empty() {
        return 0;
    }
    if q == c {
        return 1000;
    }
    if c.starts_with(&q) {
        let len_bonus = ((q.len() * 120) / c.len().max(1)) as i32;
        return (800 + len_bonus).min(950);
    }
    if let Some(pos) = c.find(&q) {
        let is_boundary = pos == 0
            || c[..pos]
                .chars()
                .next_back()
                .is_some_and(|ch| !ch.is_alphanumeric());
        let base = if is_boundary { 680 } else { 520 };
        let penalty = (pos.min(100) as i32) * 2;
        return (base - penalty).max(100);
    }

    // 有序子序列模糊匹配
    let q_chars: Vec<char> = q.chars().collect();
    let mut qi = 0usize;
    let mut consecutive = 0i32;
    let mut max_consecutive = 0i32;
    let mut first_hit: Option<usize> = None;

    for (ci, ch) in c.chars().enumerate() {
        if qi < q_chars.len() && ch == q_chars[qi] {
            if first_hit.is_none() {
                first_hit = Some(ci);
            }
            qi += 1;
            consecutive += 1;
            max_consecutive = max_consecutive.max(consecutive);
        } else {
            consecutive = 0;
        }
    }

    if qi == q_chars.len() {
        let start_penalty = first_hit.unwrap_or(0).min(50) as i32;
        (220 + max_consecutive * 25 - start_penalty * 2).clamp(80, 450)
    } else {
        0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bounded_cache_enforces_capacity_bytes_and_ttl() {
        let mut cache = BoundedCache::new(2, 100, 1000);
        assert!(!cache.insert("too_big", 0, 101, 0));
        assert!(cache.insert("k1", 1, 40, 0));
        assert!(cache.insert("k2", 2, 50, 100));
        assert_eq!(cache.len(), 2);
        // k3 triggers eviction of oldest k1
        assert!(cache.insert("k3", 3, 50, 200));
        assert_eq!(cache.get(&"k1", 200), None);
        assert_eq!(cache.get(&"k3", 200), Some(&3));
        // TTL expiration
        assert_eq!(cache.get(&"k3", 1201), None);
        assert_eq!(cache.evict_expired(1201), 1);
        assert_eq!(cache.current_bytes(), 0);
    }

    #[test]
    fn deduplicates_clipboard_across_crlf_and_lf() {
        let records = vec![
            ClipboardRecord {
                id: "1".into(),
                kind: ClipboardContentKind::PlainText,
                content: "hello\r\nworld".into(),
                source_app: Some("Code".into()),
                updated_at_ms: 100,
                pinned: false,
            },
            ClipboardRecord {
                id: "2".into(),
                kind: ClipboardContentKind::PlainText,
                content: "hello\nworld".into(),
                source_app: Some("Terminal".into()),
                updated_at_ms: 200,
                pinned: false,
            },
        ];
        let deduped = deduplicate_clipboard_records(records);
        assert_eq!(deduped.len(), 1);
        assert_eq!(deduped[0].id, "2");
    }

    #[test]
    fn scores_search_matches_in_priority_order() {
        let exact = score_search_match("screenshot", "screenshot");
        let prefix = score_search_match("screen", "screenshot");
        let boundary = score_search_match("shot", "quick-shot");
        let subseq = score_search_match("scsh", "screenshot");
        let miss = score_search_match("xyz", "screenshot");

        assert!(exact > prefix);
        assert!(prefix > boundary);
        assert!(boundary > subseq);
        assert!(subseq > 0);
        assert_eq!(miss, 0);
    }
}

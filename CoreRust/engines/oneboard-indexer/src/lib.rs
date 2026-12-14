//! 低优先级全盘文件扫描与增量索引 Worker：
//! - 默认跳过 `.git`、`node_modules`、`target`、`bin`、`obj`、`.build` 等构建产物目录；
//! - 严格有界扫描（单次批处理上限与单文件大小上限），输出 JSONL 供宿主写入统一 SQLite FTS5。

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::fs;
use std::path::{Path, PathBuf};

pub const DEFAULT_IGNORED_DIRS: &[&str] = &[
    ".git",
    ".svn",
    "node_modules",
    "target",
    "bin",
    "obj",
    ".build",
    "__pycache__",
];

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct IndexedFileRecord {
    pub path: String,
    pub file_name: String,
    pub extension: String,
    pub byte_size: u64,
    pub content_sha256: Option<String>,
}

#[derive(Debug, Clone)]
pub struct ScanOptions {
    pub max_files: usize,
    pub max_hash_file_bytes: u64,
}

impl Default for ScanOptions {
    fn default() -> Self {
        Self {
            max_files: 5_000,
            max_hash_file_bytes: 256 * 1024,
        }
    }
}

pub fn should_ignore_dir(name: &str) -> bool {
    DEFAULT_IGNORED_DIRS
        .iter()
        .any(|ignored| ignored.eq_ignore_ascii_case(name))
}

pub fn scan_directory(root: &Path, options: &ScanOptions) -> Vec<IndexedFileRecord> {
    let mut results = Vec::new();
    let mut stack: Vec<PathBuf> = vec![root.to_path_buf()];

    while let Some(dir) = stack.pop() {
        if results.len() >= options.max_files {
            break;
        }

        let Ok(entries) = fs::read_dir(&dir) else {
            continue;
        };

        for entry in entries.flatten() {
            if results.len() >= options.max_files {
                break;
            }

            let path = entry.path();
            let file_name = entry.file_name().to_string_lossy().to_string();

            if path.is_dir() {
                if !should_ignore_dir(&file_name) {
                    stack.push(path);
                }
                continue;
            }

            let Ok(meta) = entry.metadata() else {
                continue;
            };
            let byte_size = meta.len();
            let extension = path
                .extension()
                .map(|e| e.to_string_lossy().to_lowercase())
                .unwrap_or_default();

            let content_sha256 = if byte_size <= options.max_hash_file_bytes {
                fs::read(&path).ok().map(|bytes| {
                    let mut hasher = Sha256::new();
                    hasher.update(&bytes);
                    format!("{:x}", hasher.finalize())
                })
            } else {
                None
            };

            results.push(IndexedFileRecord {
                path: path.to_string_lossy().to_string(),
                file_name,
                extension,
                byte_size,
                content_sha256,
            });
        }
    }

    results
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{SystemTime, UNIX_EPOCH};

    #[test]
    fn scans_files_and_skips_ignored_directories() {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let root = std::env::temp_dir().join(format!("oneboard-indexer-test-{nanos}"));
        let ignored = root.join("node_modules");
        let docs = root.join("docs");
        fs::create_dir_all(&ignored).unwrap();
        fs::create_dir_all(&docs).unwrap();

        fs::write(ignored.join("skip.js"), "ignored").unwrap();
        fs::write(docs.join("notes.md"), "hello oneboard").unwrap();

        let records = scan_directory(&root, &ScanOptions::default());
        assert_eq!(records.len(), 1);
        assert_eq!(records[0].file_name, "notes.md");
        assert_eq!(records[0].extension, "md");
        assert!(records[0].content_sha256.is_some());

        let _ = fs::remove_dir_all(&root);
    }
}

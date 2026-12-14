//! OneBoard 跨平台同步与加密备份核心：
//! - 加密 `.obbackup` v1 容器（PBKDF2-HMAC-SHA256 + AES-256-GCM）
//! - WebDAV 增量同步差异规划与冲突解决（LastWriteWins / KeepBoth / PreferLocal / PreferRemote）
//! - 断点续传分片状态机（受控分片上限）

use aes_gcm::aead::{Aead, KeyInit};
use aes_gcm::{Aes256Gcm, Nonce};
use hmac::Hmac;
use oneboard_contracts::{ContractError, ErrorCode};
use pbkdf2::pbkdf2;
use rand::RngCore;
use serde::{Deserialize, Serialize};
use sha2::Sha256;
use std::collections::{BTreeMap, BTreeSet};

/// `.obbackup` 二进制文件魔数与格式版本。
pub const OBBACKUP_MAGIC: &[u8; 4] = b"OBBK";
pub const OBBACKUP_FORMAT_VERSION: u16 = 1;
pub const OBBACKUP_SALT_LEN: usize = 16;
pub const OBBACKUP_NONCE_LEN: usize = 12;
pub const OBBACKUP_KDF_ITERATIONS: u32 = 120_000;
const OBBACKUP_HEADER_LEN: usize = 4 + 2 + 4 + OBBACKUP_SALT_LEN + OBBACKUP_NONCE_LEN;

/// 使用口令加密明文为跨平台 `.obbackup` v1 二进制容器（AES-256-GCM + PBKDF2-HMAC-SHA256）。
pub fn encrypt_obbackup(plaintext: &[u8], passphrase: &str) -> Result<Vec<u8>, ContractError> {
    if passphrase.is_empty() {
        return Err(ContractError::new(
            ErrorCode::InvalidArgument,
            "Passphrase cannot be empty for .obbackup encryption",
        ));
    }

    let mut salt = [0u8; OBBACKUP_SALT_LEN];
    let mut nonce_bytes = [0u8; OBBACKUP_NONCE_LEN];
    let mut rng = rand::thread_rng();
    rng.fill_bytes(&mut salt);
    rng.fill_bytes(&mut nonce_bytes);

    let key = derive_key(passphrase, &salt, OBBACKUP_KDF_ITERATIONS)?;
    let cipher = Aes256Gcm::new_from_slice(&key)
        .map_err(|_| ContractError::new(ErrorCode::InternalError, "Failed to init AES-256-GCM"))?;
    let nonce = Nonce::from_slice(&nonce_bytes);
    let ciphertext = cipher
        .encrypt(nonce, plaintext)
        .map_err(|_| ContractError::new(ErrorCode::InternalError, "AES-256-GCM encryption failed"))?;

    let mut out = Vec::with_capacity(OBBACKUP_HEADER_LEN + ciphertext.len());
    out.extend_from_slice(OBBACKUP_MAGIC);
    out.extend_from_slice(&OBBACKUP_FORMAT_VERSION.to_le_bytes());
    out.extend_from_slice(&OBBACKUP_KDF_ITERATIONS.to_le_bytes());
    out.extend_from_slice(&salt);
    out.extend_from_slice(&nonce_bytes);
    out.extend_from_slice(&ciphertext);
    Ok(out)
}

/// 解密并校验 `.obbackup` v1 容器；口令错误或密文被篡改时返回 `PermissionDenied`。
pub fn decrypt_obbackup(container: &[u8], passphrase: &str) -> Result<Vec<u8>, ContractError> {
    if passphrase.is_empty() {
        return Err(ContractError::new(
            ErrorCode::InvalidArgument,
            "Passphrase cannot be empty for .obbackup decryption",
        ));
    }
    if container.len() < OBBACKUP_HEADER_LEN + 16 {
        return Err(ContractError::new(
            ErrorCode::SerializationError,
            "Truncated .obbackup container",
        ));
    }
    if &container[0..4] != OBBACKUP_MAGIC {
        return Err(ContractError::new(
            ErrorCode::SerializationError,
            "Invalid .obbackup magic header",
        ));
    }

    let version = u16::from_le_bytes([container[4], container[5]]);
    if version != OBBACKUP_FORMAT_VERSION {
        return Err(ContractError::new(
            ErrorCode::UnsupportedPluginApi,
            format!("Unsupported .obbackup format version: {version}"),
        ));
    }

    let iterations = u32::from_le_bytes([container[6], container[7], container[8], container[9]]);
    if !(10_000..=2_000_000).contains(&iterations) {
        return Err(ContractError::new(
            ErrorCode::InvalidArgument,
            format!("Invalid KDF iteration count: {iterations}"),
        ));
    }

    let salt = &container[10..10 + OBBACKUP_SALT_LEN];
    let nonce_bytes = &container[10 + OBBACKUP_SALT_LEN..OBBACKUP_HEADER_LEN];
    let ciphertext = &container[OBBACKUP_HEADER_LEN..];

    let key = derive_key(passphrase, salt, iterations)?;
    let cipher = Aes256Gcm::new_from_slice(&key)
        .map_err(|_| ContractError::new(ErrorCode::InternalError, "Failed to init AES-256-GCM"))?;
    cipher
        .decrypt(Nonce::from_slice(nonce_bytes), ciphertext)
        .map_err(|_| {
            ContractError::new(
                ErrorCode::PermissionDenied,
                "Decryption failed: wrong passphrase or corrupted .obbackup payload",
            )
        })
}

fn derive_key(passphrase: &str, salt: &[u8], iterations: u32) -> Result<[u8; 32], ContractError> {
    let mut key = [0u8; 32];
    pbkdf2::<Hmac<Sha256>>(passphrase.as_bytes(), salt, iterations, &mut key)
        .map_err(|_| ContractError::new(ErrorCode::InternalError, "PBKDF2 derivation failed"))?;
    Ok(key)
}

/// WebDAV 增量同步条目元数据。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SyncItemMeta {
    pub key: String,
    pub content_sha256: String,
    pub modified_at_ms: i64,
    pub byte_size: u64,
    #[serde(default)]
    pub deleted: bool,
}

/// 冲突解决策略。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SyncConflictPolicy {
    LastWriteWins,
    KeepBoth,
    PreferLocal,
    PreferRemote,
}

/// 增量同步规划动作。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SyncActionKind {
    Upload,
    Download,
    DeleteRemote,
    DeleteLocal,
    KeepBothConflict,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SyncPlanStep {
    pub key: String,
    pub action: SyncActionKind,
    pub reason: String,
}

/// 规划本地、远端与上次同步基线之间的增量同步动作（三路合并）。
pub fn plan_incremental_sync(
    local: &[SyncItemMeta],
    remote: &[SyncItemMeta],
    baseline: &[SyncItemMeta],
    policy: SyncConflictPolicy,
) -> Vec<SyncPlanStep> {
    let local_map: BTreeMap<&str, &SyncItemMeta> = local.iter().map(|i| (i.key.as_str(), i)).collect();
    let remote_map: BTreeMap<&str, &SyncItemMeta> = remote.iter().map(|i| (i.key.as_str(), i)).collect();
    let base_map: BTreeMap<&str, &SyncItemMeta> = baseline.iter().map(|i| (i.key.as_str(), i)).collect();

    let mut all_keys = BTreeSet::new();
    all_keys.extend(local_map.keys().copied());
    all_keys.extend(remote_map.keys().copied());
    all_keys.extend(base_map.keys().copied());

    let mut steps = Vec::new();
    for key in all_keys {
        let l = local_map.get(key).copied();
        let r = remote_map.get(key).copied();
        let b = base_map.get(key).copied();

        match (l, r, b) {
            (Some(li), Some(ri), base) => {
                if li.content_sha256 == ri.content_sha256 && li.deleted == ri.deleted {
                    continue;
                }
                let local_changed = base.is_none_or(|bi| {
                    bi.content_sha256 != li.content_sha256 || bi.deleted != li.deleted
                });
                let remote_changed = base.is_none_or(|bi| {
                    bi.content_sha256 != ri.content_sha256 || bi.deleted != ri.deleted
                });

                match (local_changed, remote_changed) {
                    (true, false) => steps.push(SyncPlanStep {
                        key: key.to_owned(),
                        action: if li.deleted {
                            SyncActionKind::DeleteRemote
                        } else {
                            SyncActionKind::Upload
                        },
                        reason: "local_changed_only".into(),
                    }),
                    (false, true) => steps.push(SyncPlanStep {
                        key: key.to_owned(),
                        action: if ri.deleted {
                            SyncActionKind::DeleteLocal
                        } else {
                            SyncActionKind::Download
                        },
                        reason: "remote_changed_only".into(),
                    }),
                    (true, true) => {
                        let action = match policy {
                            SyncConflictPolicy::PreferLocal => SyncActionKind::Upload,
                            SyncConflictPolicy::PreferRemote => SyncActionKind::Download,
                            SyncConflictPolicy::KeepBoth => SyncActionKind::KeepBothConflict,
                            SyncConflictPolicy::LastWriteWins => {
                                if li.modified_at_ms >= ri.modified_at_ms {
                                    SyncActionKind::Upload
                                } else {
                                    SyncActionKind::Download
                                }
                            }
                        };
                        steps.push(SyncPlanStep {
                            key: key.to_owned(),
                            action,
                            reason: "both_changed_conflict".into(),
                        });
                    }
                    (false, false) => {}
                }
            }
            (Some(li), None, None) if !li.deleted => steps.push(SyncPlanStep {
                key: key.to_owned(),
                action: SyncActionKind::Upload,
                reason: "new_local_item".into(),
            }),
            (None, Some(ri), None) if !ri.deleted => steps.push(SyncPlanStep {
                key: key.to_owned(),
                action: SyncActionKind::Download,
                reason: "new_remote_item".into(),
            }),
            (Some(_), None, Some(_)) => steps.push(SyncPlanStep {
                key: key.to_owned(),
                action: SyncActionKind::DeleteLocal,
                reason: "deleted_on_remote".into(),
            }),
            (None, Some(_), Some(_)) => steps.push(SyncPlanStep {
                key: key.to_owned(),
                action: SyncActionKind::DeleteRemote,
                reason: "deleted_on_local".into(),
            }),
            _ => {}
        }
    }
    steps
}

/// 断点续传分片状态机（默认分片 256 KB，最大 4 MB，避免大文件整块驻留内存）。
pub const DEFAULT_RESUME_CHUNK_BYTES: u64 = 256 * 1024;
pub const MAX_RESUME_CHUNK_BYTES: u64 = 4 * 1024 * 1024;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChunkRange {
    pub index: u32,
    pub offset: u64,
    pub length: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ResumableTransferState {
    pub transfer_id: String,
    pub total_bytes: u64,
    pub chunk_size: u64,
    pub completed_chunks: BTreeSet<u32>,
}

impl ResumableTransferState {
    pub fn new(
        transfer_id: impl Into<String>,
        total_bytes: u64,
        chunk_size: u64,
    ) -> Result<Self, ContractError> {
        if chunk_size == 0 || chunk_size > MAX_RESUME_CHUNK_BYTES {
            return Err(ContractError::new(
                ErrorCode::ResourceBudgetExceeded,
                format!("chunk_size must be in 1..={MAX_RESUME_CHUNK_BYTES}"),
            ));
        }
        Ok(Self {
            transfer_id: transfer_id.into(),
            total_bytes,
            chunk_size,
            completed_chunks: BTreeSet::new(),
        })
    }

    pub fn total_chunks(&self) -> u32 {
        if self.total_bytes == 0 {
            return 0;
        }
        self.total_bytes.div_ceil(self.chunk_size) as u32
    }

    pub fn mark_completed(&mut self, index: u32) {
        if index < self.total_chunks() {
            self.completed_chunks.insert(index);
        }
    }

    pub fn pending_chunks(&self) -> Vec<ChunkRange> {
        let total = self.total_chunks();
        let mut pending = Vec::new();
        for index in 0..total {
            if self.completed_chunks.contains(&index) {
                continue;
            }
            let offset = u64::from(index) * self.chunk_size;
            let length = (self.total_bytes - offset).min(self.chunk_size);
            pending.push(ChunkRange {
                index,
                offset,
                length,
            });
        }
        pending
    }

    pub fn is_complete(&self) -> bool {
        self.completed_chunks.len() == self.total_chunks() as usize
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn obbackup_encrypt_decrypt_roundtrip_and_tamper_detection() {
        let payload = br#"{"schema":1,"theme":"dark","plugins":["clipboard","screenshot"]}"#;
        let encrypted = encrypt_obbackup(payload, "StrongPass#2026").unwrap();
        assert_eq!(&encrypted[0..4], OBBACKUP_MAGIC);

        let decrypted = decrypt_obbackup(&encrypted, "StrongPass#2026").unwrap();
        assert_eq!(decrypted, payload);

        let wrong_pass = decrypt_obbackup(&encrypted, "WrongPass").unwrap_err();
        assert_eq!(wrong_pass.code, ErrorCode::PermissionDenied);

        let mut tampered = encrypted.clone();
        let last = tampered.len() - 1;
        tampered[last] ^= 0xFF;
        assert_eq!(
            decrypt_obbackup(&tampered, "StrongPass#2026").unwrap_err().code,
            ErrorCode::PermissionDenied
        );
    }

    #[test]
    fn plans_three_way_webdav_incremental_sync_with_conflicts() {
        let base = vec![
            SyncItemMeta {
                key: "settings.json".into(),
                content_sha256: "v1".into(),
                modified_at_ms: 100,
                byte_size: 120,
                deleted: false,
            },
            SyncItemMeta {
                key: "snippets.json".into(),
                content_sha256: "s1".into(),
                modified_at_ms: 100,
                byte_size: 200,
                deleted: false,
            },
        ];
        let local = vec![
            SyncItemMeta {
                key: "settings.json".into(),
                content_sha256: "v2-local".into(),
                modified_at_ms: 300,
                byte_size: 130,
                deleted: false,
            },
            SyncItemMeta {
                key: "snippets.json".into(),
                content_sha256: "s1".into(),
                modified_at_ms: 100,
                byte_size: 200,
                deleted: false,
            },
        ];
        let remote = vec![
            SyncItemMeta {
                key: "settings.json".into(),
                content_sha256: "v2-remote".into(),
                modified_at_ms: 250,
                byte_size: 125,
                deleted: false,
            },
            SyncItemMeta {
                key: "snippets.json".into(),
                content_sha256: "s2-remote".into(),
                modified_at_ms: 220,
                byte_size: 210,
                deleted: false,
            },
        ];

        let plan = plan_incremental_sync(&local, &remote, &base, SyncConflictPolicy::LastWriteWins);
        assert_eq!(plan.len(), 2);
        assert_eq!(plan[0].key, "settings.json");
        assert_eq!(plan[0].action, SyncActionKind::Upload);
        assert_eq!(plan[1].key, "snippets.json");
        assert_eq!(plan[1].action, SyncActionKind::Download);
    }

    #[test]
    fn resumable_transfer_tracks_pending_chunks() {
        let mut state = ResumableTransferState::new("tx-1", 600_000, DEFAULT_RESUME_CHUNK_BYTES).unwrap();
        assert_eq!(state.total_chunks(), 3);
        state.mark_completed(0);
        let pending = state.pending_chunks();
        assert_eq!(pending.len(), 2);
        assert_eq!(pending[0].index, 1);
        assert_eq!(pending[1].index, 2);
        state.mark_completed(1);
        state.mark_completed(2);
        assert!(state.is_complete());
    }
}

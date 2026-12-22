#ifndef ONEBOARD_FFI_H
#define ONEBOARD_FFI_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/** 返回当前 C-ABI 契约版本号。 */
uint32_t oneboard_ffi_abi_version(void);

/** 返回宿主支持的插件 API 主版本（v2）。 */
uint32_t oneboard_ffi_plugin_api_version(void);

/**
 * 校验 UTF-8 JSON 格式的 v2 插件清单。
 * 返回值对应 oneboard_contracts::ErrorCode（0 表示校验通过）。
 */
int32_t oneboard_ffi_validate_manifest_json(const uint8_t *json_ptr, size_t json_len);

/** 纯函数自动化契约和 JSON 格式化。返回缓冲用 oneboard_ffi_free_bytes 释放。 */
int32_t oneboard_ffi_automation(const uint8_t *input, size_t len, uint8_t **out_ptr, size_t *out_len);

/** 计算字节切片的 64 位 FNV-1a 哈希。 */
uint64_t oneboard_ffi_hash_bytes(const uint8_t *data_ptr, size_t data_len);

/** 格式化或压缩 JSON 文本；调用方须通过 oneboard_ffi_free_bytes 释放输出缓冲。 */
int32_t oneboard_ffi_format_json(
    const uint8_t *json_ptr,
    size_t json_len,
    bool compact,
    uint8_t **out_ptr,
    size_t *out_len
);

/** 离线隐私脱敏，输出 JSON 序列化的 RedactionResult；须通过 oneboard_ffi_free_bytes 释放。 */
int32_t oneboard_ffi_redact_text(
    const uint8_t *text_ptr,
    size_t text_len,
    uint32_t mask_flags,
    uint8_t **out_ptr,
    size_t *out_len
);

/** 将 CSV/TSV/KV/多空格文本清洗为 Markdown 表格；须通过 oneboard_ffi_free_bytes 释放。 */
int32_t oneboard_ffi_to_markdown_table(
    const uint8_t *text_ptr,
    size_t text_len,
    uint8_t **out_ptr,
    size_t *out_len
);

/** 计算跨平台命令/剪贴板搜索匹配分（0..=1000）。 */
int32_t oneboard_ffi_score_search(
    const uint8_t *query_ptr,
    size_t query_len,
    const uint8_t *candidate_ptr,
    size_t candidate_len
);

/** 加密 .obbackup v1 容器（PBKDF2-HMAC-SHA256 + AES-256-GCM）；须通过 oneboard_ffi_free_bytes 释放。 */
int32_t oneboard_ffi_encrypt_obbackup(
    const uint8_t *plain_ptr,
    size_t plain_len,
    const uint8_t *pass_ptr,
    size_t pass_len,
    uint8_t **out_ptr,
    size_t *out_len
);

/** 解密 .obbackup v1 容器；须通过 oneboard_ffi_free_bytes 释放。 */
int32_t oneboard_ffi_decrypt_obbackup(
    const uint8_t *cipher_ptr,
    size_t cipher_len,
    const uint8_t *pass_ptr,
    size_t pass_len,
    uint8_t **out_ptr,
    size_t *out_len
);

/** 释放由 oneboard_ffi_* 写出的字节切片缓冲区。 */
void oneboard_ffi_free_bytes(uint8_t *ptr, size_t len);

/** 返回 oneboard-ffi 版本号字符串；调用方须通过 oneboard_ffi_free_string 释放。 */
char *oneboard_ffi_version_string(void);

/** 释放由 oneboard_ffi_* 返回的堆分配 C 字符串。 */
void oneboard_ffi_free_string(char *ptr);

#ifdef __cplusplus
}
#endif

#endif /* ONEBOARD_FFI_H */

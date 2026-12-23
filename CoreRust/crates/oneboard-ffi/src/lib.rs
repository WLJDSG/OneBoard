//! OneBoard 跨平台 C-ABI 导出层：供 Windows (C# P/Invoke via csbindgen) 与 macOS (Swift C Header) 共用。

mod automation;

use oneboard_contracts::{
    fnv1a_64_hash, validate_manifest, ErrorCode, PluginManifestV2, ONEBOARD_CONTRACT_ABI_VERSION,
    ONEBOARD_PLUGIN_API_VERSION,
};
use oneboard_data_core::score_search_match;
use oneboard_sync_core::{decrypt_obbackup, encrypt_obbackup};
use oneboard_text_core::{
    format_json, format_xml, redact_privacy_text, to_markdown_table, RedactionOptions,
};
use std::ffi::{c_char, CString};
use std::slice;

unsafe fn write_owned_bytes(bytes: Vec<u8>, out_ptr: *mut *mut u8, out_len: *mut usize) -> i32 {
    if out_ptr.is_null() || out_len.is_null() {
        return ErrorCode::InvalidArgument as i32;
    }
    let boxed: Box<[u8]> = bytes.into_boxed_slice();
    let len = boxed.len();
    let ptr = Box::into_raw(boxed) as *mut u8;
    unsafe {
        *out_ptr = ptr;
        *out_len = len;
    }
    ErrorCode::Ok as i32
}

/// 返回当前 C-ABI 契约版本。
#[no_mangle]
pub extern "C" fn oneboard_ffi_abi_version() -> u32 {
    ONEBOARD_CONTRACT_ABI_VERSION
}

/// 返回宿主支持的插件 API 主版本（v2）。
#[no_mangle]
pub extern "C" fn oneboard_ffi_plugin_api_version() -> u32 {
    ONEBOARD_PLUGIN_API_VERSION
}

/// 校验 UTF-8 JSON 格式的 v2 插件清单，返回 `ErrorCode` 对应的 `i32` 值（0 表示通过）。
///
/// # Safety
/// 当 `json_len > 0` 时，`json_ptr` 必须指向至少 `json_len` 字节的有效可读内存。
#[no_mangle]
pub unsafe extern "C" fn oneboard_ffi_validate_manifest_json(
    json_ptr: *const u8,
    json_len: usize,
) -> i32 {
    if json_ptr.is_null() || json_len == 0 {
        return ErrorCode::InvalidArgument as i32;
    }
    let bytes = unsafe { slice::from_raw_parts(json_ptr, json_len) };
    let Ok(text) = std::str::from_utf8(bytes) else {
        return ErrorCode::SerializationError as i32;
    };
    let Ok(manifest) = serde_json::from_str::<PluginManifestV2>(text) else {
        return ErrorCode::SerializationError as i32;
    };
    match validate_manifest(&manifest, None) {
        Ok(()) => ErrorCode::Ok as i32,
        Err(err) => err.code as i32,
    }
}

/// Validate an automation request or response, describe the host contract, or format supplied JSON.
/// No command can initiate I/O. Returned bytes must be released with oneboard_ffi_free_bytes.
///
/// # Safety
/// `input` must point to `len` readable bytes. Both output addresses must be writable.
#[no_mangle]
pub unsafe extern "C" fn oneboard_ffi_automation(
    input: *const u8,
    len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    if input.is_null() || len == 0 || len > 2 * oneboard_contracts::automation::MAX_FRAME_BYTES {
        return ErrorCode::InvalidArgument as i32;
    }
    let bytes = unsafe { slice::from_raw_parts(input, len) };
    let answer = automation::run(bytes);
    let Ok(output) = serde_json::to_vec(&answer) else {
        return ErrorCode::SerializationError as i32;
    };
    unsafe { write_owned_bytes(output, out_ptr, out_len) }
}

/// 计算字节切片的 64 位 FNV-1a 哈希，供去重与内容指纹使用。
///
/// # Safety
/// 当 `data_len > 0` 时，`data_ptr` 必须指向至少 `data_len` 字节的有效可读内存。
#[no_mangle]
pub unsafe extern "C" fn oneboard_ffi_hash_bytes(data_ptr: *const u8, data_len: usize) -> u64 {
    if data_ptr.is_null() || data_len == 0 {
        return fnv1a_64_hash(&[]);
    }
    let bytes = unsafe { slice::from_raw_parts(data_ptr, data_len) };
    fnv1a_64_hash(bytes)
}

/// 格式化或压缩 JSON 文本（保留数字精度与键顺序）；输出缓冲须由 `oneboard_ffi_free_bytes` 释放。
///
/// # Safety
/// `json_ptr` 须指向有效可读 UTF-8 字节，`out_ptr` / `out_len` 须为有效可写指针。
#[no_mangle]
pub unsafe extern "C" fn oneboard_ffi_format_json(
    json_ptr: *const u8,
    json_len: usize,
    compact: bool,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    if json_ptr.is_null() || out_ptr.is_null() || out_len.is_null() {
        return ErrorCode::InvalidArgument as i32;
    }
    let bytes = unsafe { slice::from_raw_parts(json_ptr, json_len) };
    let Ok(text) = std::str::from_utf8(bytes) else {
        return ErrorCode::SerializationError as i32;
    };
    match format_json(text, compact) {
        Ok(formatted) => unsafe { write_owned_bytes(formatted.into_bytes(), out_ptr, out_len) },
        Err(err) => err.code as i32,
    }
}

/// 校验并格式化或压缩 XML 文本（支持自动去转义）；输出缓冲须由 `oneboard_ffi_free_bytes` 释放。
///
/// # Safety
/// `xml_ptr` 须指向有效可读 UTF-8 字节，`out_ptr` / `out_len` 须为有效可写指针。
#[no_mangle]
pub unsafe extern "C" fn oneboard_ffi_format_xml(
    xml_ptr: *const u8,
    xml_len: usize,
    compact: bool,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    if xml_ptr.is_null() || out_ptr.is_null() || out_len.is_null() {
        return ErrorCode::InvalidArgument as i32;
    }
    let bytes = unsafe { slice::from_raw_parts(xml_ptr, xml_len) };
    let Ok(text) = std::str::from_utf8(bytes) else {
        return ErrorCode::SerializationError as i32;
    };
    match format_xml(text, compact) {
        Ok(formatted) => unsafe { write_owned_bytes(formatted.into_bytes(), out_ptr, out_len) },
        Err(err) => err.code as i32,
    }
}

/// 离线隐私脱敏，输出 JSON 序列化的 `RedactionResult`（含 `output`、`hitCount`、`categoryCounts`）。
///
/// # Safety
/// `text_ptr` 须指向有效可读 UTF-8 字节，`out_ptr` / `out_len` 须为有效可写指针。
#[no_mangle]
pub unsafe extern "C" fn oneboard_ffi_redact_text(
    text_ptr: *const u8,
    text_len: usize,
    mask_flags: u32,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    if out_ptr.is_null() || out_len.is_null() || (text_len > 0 && text_ptr.is_null()) {
        return ErrorCode::InvalidArgument as i32;
    }
    let bytes = if text_len == 0 {
        &[]
    } else {
        unsafe { slice::from_raw_parts(text_ptr, text_len) }
    };
    let Ok(text) = std::str::from_utf8(bytes) else {
        return ErrorCode::SerializationError as i32;
    };
    match redact_privacy_text(text, RedactionOptions::from_flags(mask_flags)) {
        Ok(res) => match serde_json::to_vec(&res) {
            Ok(json_bytes) => unsafe { write_owned_bytes(json_bytes, out_ptr, out_len) },
            Err(_) => ErrorCode::SerializationError as i32,
        },
        Err(err) => err.code as i32,
    }
}

/// 将 CSV/TSV/KV/空白对齐文本清洗为标准 Markdown 表格。
///
/// # Safety
/// `text_ptr` 须指向有效可读 UTF-8 字节，`out_ptr` / `out_len` 须为有效可写指针。
#[no_mangle]
pub unsafe extern "C" fn oneboard_ffi_to_markdown_table(
    text_ptr: *const u8,
    text_len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    if out_ptr.is_null() || out_len.is_null() || (text_len > 0 && text_ptr.is_null()) {
        return ErrorCode::InvalidArgument as i32;
    }
    let bytes = if text_len == 0 {
        &[]
    } else {
        unsafe { slice::from_raw_parts(text_ptr, text_len) }
    };
    let Ok(text) = std::str::from_utf8(bytes) else {
        return ErrorCode::SerializationError as i32;
    };
    match to_markdown_table(text) {
        Ok(md) => unsafe { write_owned_bytes(md.into_bytes(), out_ptr, out_len) },
        Err(err) => err.code as i32,
    }
}

/// 计算跨平台命令/剪贴板搜索匹配分（0..=1000）。
///
/// # Safety
/// 当长度 > 0 时，对应指针必须有效可读。
#[no_mangle]
pub unsafe extern "C" fn oneboard_ffi_score_search(
    query_ptr: *const u8,
    query_len: usize,
    candidate_ptr: *const u8,
    candidate_len: usize,
) -> i32 {
    if query_ptr.is_null() || candidate_ptr.is_null() || query_len == 0 || candidate_len == 0 {
        return 0;
    }
    let Ok(q) = std::str::from_utf8(unsafe { slice::from_raw_parts(query_ptr, query_len) }) else {
        return 0;
    };
    let Ok(c) = std::str::from_utf8(unsafe { slice::from_raw_parts(candidate_ptr, candidate_len) }) else {
        return 0;
    };
    score_search_match(q, c)
}

/// 加密 `.obbackup` v1 容器（PBKDF2-HMAC-SHA256 + AES-256-GCM）。
///
/// # Safety
/// 所有输入/输出指针须满足对应长度的有效内存约束。
#[no_mangle]
pub unsafe extern "C" fn oneboard_ffi_encrypt_obbackup(
    plain_ptr: *const u8,
    plain_len: usize,
    pass_ptr: *const u8,
    pass_len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    if pass_ptr.is_null()
        || pass_len == 0
        || out_ptr.is_null()
        || out_len.is_null()
        || (plain_len > 0 && plain_ptr.is_null())
    {
        return ErrorCode::InvalidArgument as i32;
    }
    let plain = if plain_len == 0 {
        &[]
    } else {
        unsafe { slice::from_raw_parts(plain_ptr, plain_len) }
    };
    let Ok(pass) = std::str::from_utf8(unsafe { slice::from_raw_parts(pass_ptr, pass_len) }) else {
        return ErrorCode::SerializationError as i32;
    };
    match encrypt_obbackup(plain, pass) {
        Ok(encrypted) => unsafe { write_owned_bytes(encrypted, out_ptr, out_len) },
        Err(err) => err.code as i32,
    }
}

/// 解密 `.obbackup` v1 容器；口令错误或密文损坏返回 `ErrorCode::PermissionDenied`。
///
/// # Safety
/// 所有输入/输出指针须满足对应长度的有效内存约束。
#[no_mangle]
pub unsafe extern "C" fn oneboard_ffi_decrypt_obbackup(
    cipher_ptr: *const u8,
    cipher_len: usize,
    pass_ptr: *const u8,
    pass_len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    if cipher_ptr.is_null()
        || cipher_len == 0
        || pass_ptr.is_null()
        || pass_len == 0
        || out_ptr.is_null()
        || out_len.is_null()
    {
        return ErrorCode::InvalidArgument as i32;
    }
    let cipher = unsafe { slice::from_raw_parts(cipher_ptr, cipher_len) };
    let Ok(pass) = std::str::from_utf8(unsafe { slice::from_raw_parts(pass_ptr, pass_len) }) else {
        return ErrorCode::SerializationError as i32;
    };
    match decrypt_obbackup(cipher, pass) {
        Ok(plain) => unsafe { write_owned_bytes(plain, out_ptr, out_len) },
        Err(err) => err.code as i32,
    }
}

/// 释放由 `oneboard_ffi_*` 写出的字节切片缓冲区。
///
/// # Safety
/// `ptr` 与 `len` 必须配对来自本库返回的未释放缓冲区。
#[no_mangle]
pub unsafe extern "C" fn oneboard_ffi_free_bytes(ptr: *mut u8, len: usize) {
    if !ptr.is_null() {
        let slice_ptr = std::ptr::slice_from_raw_parts_mut(ptr, len);
        let _ = unsafe { Box::from_raw(slice_ptr) };
    }
}

/// 返回堆分配的 `oneboard-ffi` 版本 C 字符串；调用方必须使用 `oneboard_ffi_free_string` 释放。
#[no_mangle]
pub extern "C" fn oneboard_ffi_version_string() -> *mut c_char {
    let version = CString::new(env!("CARGO_PKG_VERSION")).expect("cargo version has no NUL");
    version.into_raw()
}

/// 释放由 `oneboard_ffi_*` 返回的堆分配 C 字符串。
///
/// # Safety
/// `ptr` 必须为空指针或来自本库返回的未释放字符串指针。
#[no_mangle]
pub unsafe extern "C" fn oneboard_ffi_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        let _ = unsafe { CString::from_raw(ptr) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use oneboard_text_core::REDACT_FLAG_ALL;
    use std::ffi::CStr;
    use std::ptr;

    #[test]
    fn abi_and_version_roundtrip() {
        assert_eq!(oneboard_ffi_abi_version(), 1);
        assert_eq!(oneboard_ffi_plugin_api_version(), 2);

        let ptr = oneboard_ffi_version_string();
        assert!(!ptr.is_null());
        unsafe {
            let text = CStr::from_ptr(ptr).to_str().unwrap();
            assert_eq!(text, env!("CARGO_PKG_VERSION"));
            oneboard_ffi_free_string(ptr);
        }
    }

    #[test]
    fn validates_manifest_across_c_abi() {
        let ok_json = br#"{"id":"com.oneboard.plugin.demo","name":"Demo","version":"1.0.0","entry":"demo.dll"}"#;
        let code = unsafe { oneboard_ffi_validate_manifest_json(ok_json.as_ptr(), ok_json.len()) };
        assert_eq!(code, ErrorCode::Ok as i32);

        let bad_json = br#"{"id":"bad","name":"Demo","version":"1.0.0","entry":"demo.dll"}"#;
        let bad_code =
            unsafe { oneboard_ffi_validate_manifest_json(bad_json.as_ptr(), bad_json.len()) };
        assert_eq!(bad_code, ErrorCode::InvalidPluginId as i32);
    }

    #[test]
    fn text_and_obbackup_roundtrip_across_c_abi() {
        let mut out_ptr: *mut u8 = ptr::null_mut();
        let mut out_len: usize = 0;

        let raw_json = br#"{"b":1,"a":2}"#;
        let code = unsafe {
            oneboard_ffi_format_json(raw_json.as_ptr(), raw_json.len(), false, &mut out_ptr, &mut out_len)
        };
        assert_eq!(code, ErrorCode::Ok as i32);
        let formatted = unsafe { std::str::from_utf8(slice::from_raw_parts(out_ptr, out_len)).unwrap().to_owned() };
        unsafe { oneboard_ffi_free_bytes(out_ptr, out_len) };
        assert!(formatted.contains("\"b\": 1"));

        let raw_xml = br#"<root><a>1</a></root>"#;
        let xml_code = unsafe {
            oneboard_ffi_format_xml(raw_xml.as_ptr(), raw_xml.len(), false, &mut out_ptr, &mut out_len)
        };
        assert_eq!(xml_code, ErrorCode::Ok as i32);
        let formatted_xml =
            unsafe { std::str::from_utf8(slice::from_raw_parts(out_ptr, out_len)).unwrap().to_owned() };
        unsafe { oneboard_ffi_free_bytes(out_ptr, out_len) };
        assert!(formatted_xml.contains("  <a>1</a>"));

        let sample = "电话 13812345678 邮箱 bob@example.com".as_bytes();
        let redact_code = unsafe {
            oneboard_ffi_redact_text(sample.as_ptr(), sample.len(), REDACT_FLAG_ALL, &mut out_ptr, &mut out_len)
        };
        assert_eq!(redact_code, ErrorCode::Ok as i32);
        let redact_json = unsafe { std::str::from_utf8(slice::from_raw_parts(out_ptr, out_len)).unwrap().to_owned() };
        unsafe { oneboard_ffi_free_bytes(out_ptr, out_len) };
        assert!(redact_json.contains("138****5678"));

        let pass = b"Phase1Secret";
        let plain = b"{\"sync\":true}";
        let enc_code = unsafe {
            oneboard_ffi_encrypt_obbackup(plain.as_ptr(), plain.len(), pass.as_ptr(), pass.len(), &mut out_ptr, &mut out_len)
        };
        assert_eq!(enc_code, ErrorCode::Ok as i32);
        let encrypted = unsafe { slice::from_raw_parts(out_ptr, out_len).to_vec() };
        unsafe { oneboard_ffi_free_bytes(out_ptr, out_len) };

        let dec_code = unsafe {
            oneboard_ffi_decrypt_obbackup(encrypted.as_ptr(), encrypted.len(), pass.as_ptr(), pass.len(), &mut out_ptr, &mut out_len)
        };
        assert_eq!(dec_code, ErrorCode::Ok as i32);
        let decrypted = unsafe { slice::from_raw_parts(out_ptr, out_len).to_vec() };
        unsafe { oneboard_ffi_free_bytes(out_ptr, out_len) };
        assert_eq!(decrypted, plain);
    }

    #[test]
    fn hashes_and_scores_across_c_abi() {
        let payload = b"oneboard-phase1";
        let hash = unsafe { oneboard_ffi_hash_bytes(payload.as_ptr(), payload.len()) };
        assert_eq!(hash, fnv1a_64_hash(payload));

        let q = b"screen";
        let c = b"screenshot";
        let score = unsafe { oneboard_ffi_score_search(q.as_ptr(), q.len(), c.as_ptr(), c.len()) };
        assert!(score >= 800);
    }
}

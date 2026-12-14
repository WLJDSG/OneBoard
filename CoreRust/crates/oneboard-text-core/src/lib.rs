//! OneBoard 跨平台共享文本、编码、哈希、JWT、隐私脱敏与模板引擎。
//! 业务规则在此单点实现，macOS 与 Windows 端均通过 `oneboard-ffi` 调用。

use base64::engine::general_purpose::{STANDARD as BASE64_STD, URL_SAFE_NO_PAD as BASE64_URL};
use base64::Engine;
use hmac::{Hmac, Mac};
use oneboard_contracts::{ContractError, ErrorCode};
use regex::Regex;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256, Sha512};
use std::collections::{BTreeMap, HashMap};
use std::sync::OnceLock;

/// 与 macOS `TextToolService.maxInputBytes` 对齐：单次文本处理上限 1 MB，防止大输入引发 OOM。
pub const MAX_TEXT_INPUT_BYTES: usize = 1_000_000;

fn validate_input_len(input: &str) -> Result<(), ContractError> {
    if input.len() > MAX_TEXT_INPUT_BYTES {
        return Err(ContractError::new(
            ErrorCode::ResourceBudgetExceeded,
            format!("Input exceeds {} bytes limit", MAX_TEXT_INPUT_BYTES),
        ));
    }
    Ok(())
}

/// 仅重排 JSON 空白，严格保留数字精度、键顺序与字符串转义（与 macOS `TextToolService.formatJSON` 一致）。
pub fn format_json(input: &str, compact: bool) -> Result<String, ContractError> {
    validate_input_len(input)?;
    serde_json::from_str::<serde_json::Value>(input).map_err(|err| {
        ContractError::new(ErrorCode::SerializationError, format!("Invalid JSON: {err}"))
    })?;

    let chars: Vec<char> = input.chars().collect();
    let mut output = String::with_capacity(input.len() + input.len() / 4);
    let mut depth: usize = 0;
    let mut quoted = false;
    let mut escaped = false;

    let push_newline = |out: &mut String, d: usize| {
        if !compact {
            out.push('\n');
            for _ in 0..d {
                out.push_str("  ");
            }
        }
    };

    for (idx, &ch) in chars.iter().enumerate() {
        if quoted {
            output.push(ch);
            if escaped {
                escaped = false;
            } else if ch == '\\' {
                escaped = true;
            } else if ch == '"' {
                quoted = false;
            }
            continue;
        }
        if ch.is_whitespace() {
            continue;
        }
        match ch {
            '"' => {
                quoted = true;
                output.push(ch);
            }
            '{' | '[' => {
                output.push(ch);
                depth += 1;
                let next_non_ws = chars[idx + 1..].iter().copied().find(|c| !c.is_whitespace());
                if next_non_ws != Some('}') && next_non_ws != Some(']') {
                    push_newline(&mut output, depth);
                }
            }
            '}' | ']' => {
                depth = depth.saturating_sub(1);
                if !output.ends_with('{') && !output.ends_with('[') {
                    push_newline(&mut output, depth);
                }
                output.push(ch);
            }
            ',' => {
                output.push(ch);
                push_newline(&mut output, depth);
            }
            ':' => {
                if compact {
                    output.push(':');
                } else {
                    output.push_str(": ");
                }
            }
            _ => output.push(ch),
        }
    }

    Ok(output)
}

/// 隐私脱敏选项位掩码（供 C-ABI 跨语言传递）。
pub const REDACT_FLAG_PHONE_AND_EMAIL: u32 = 1 << 0;
pub const REDACT_FLAG_SECRETS_AND_TOKENS: u32 = 1 << 1;
pub const REDACT_FLAG_IP_ADDRESSES: u32 = 1 << 2;
pub const REDACT_FLAG_ID_CARDS: u32 = 1 << 3;
pub const REDACT_FLAG_ALL: u32 = REDACT_FLAG_PHONE_AND_EMAIL
    | REDACT_FLAG_SECRETS_AND_TOKENS
    | REDACT_FLAG_IP_ADDRESSES
    | REDACT_FLAG_ID_CARDS;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RedactionOptions {
    pub mask_phone_and_email: bool,
    pub mask_secrets_and_tokens: bool,
    pub mask_ip_addresses: bool,
    pub mask_id_and_bank_cards: bool,
}

impl Default for RedactionOptions {
    fn default() -> Self {
        Self::from_flags(REDACT_FLAG_ALL)
    }
}

impl RedactionOptions {
    pub const fn from_flags(flags: u32) -> Self {
        Self {
            mask_phone_and_email: (flags & REDACT_FLAG_PHONE_AND_EMAIL) != 0,
            mask_secrets_and_tokens: (flags & REDACT_FLAG_SECRETS_AND_TOKENS) != 0,
            mask_ip_addresses: (flags & REDACT_FLAG_IP_ADDRESSES) != 0,
            mask_id_and_bank_cards: (flags & REDACT_FLAG_ID_CARDS) != 0,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RedactionResult {
    pub output: String,
    pub hit_count: usize,
    pub category_counts: BTreeMap<String, usize>,
}

fn compiled_regex(cell: &'static OnceLock<Regex>, pattern: &str) -> &'static Regex {
    cell.get_or_init(|| Regex::new(pattern).expect("built-in regex must compile"))
}

/// 离线隐私脱敏（与 macOS `LocalTextTransformService.redact` 规则完全对齐）。
pub fn redact_privacy_text(input: &str, options: RedactionOptions) -> Result<RedactionResult, ContractError> {
    validate_input_len(input)?;
    if input.is_empty() {
        return Ok(RedactionResult {
            output: String::new(),
            hit_count: 0,
            category_counts: BTreeMap::new(),
        });
    }

    static RE_JWT: OnceLock<Regex> = OnceLock::new();
    static RE_API_KEY: OnceLock<Regex> = OnceLock::new();
    static RE_BEARER: OnceLock<Regex> = OnceLock::new();
    static RE_CN_ID: OnceLock<Regex> = OnceLock::new();
    static RE_PHONE: OnceLock<Regex> = OnceLock::new();
    static RE_EMAIL: OnceLock<Regex> = OnceLock::new();
    static RE_IPV4: OnceLock<Regex> = OnceLock::new();

    let mut working = input.to_owned();
    let mut hit_count: usize = 0;
    let mut counts: BTreeMap<String, usize> = BTreeMap::new();

    let mut apply = |re: &Regex, category: &str, mut replacer: Box<dyn FnMut(&str) -> String>| {
        let mut local_hits = 0usize;
        let replaced = re.replace_all(&working, |caps: &regex::Captures<'_>| {
            local_hits += 1;
            replacer(caps.get(0).map_or("", |m| m.as_str()))
        });
        if local_hits > 0 {
            working = replaced.into_owned();
            hit_count += local_hits;
            *counts.entry(category.to_owned()).or_insert(0) += local_hits;
        }
    };

    if options.mask_secrets_and_tokens {
        apply(
            compiled_regex(
                &RE_JWT,
                r"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b",
            ),
            "JWT",
            Box::new(|_| "[JWT_REDACTED]".to_owned()),
        );
        apply(
            compiled_regex(
                &RE_API_KEY,
                r"\b(?:sk-[A-Za-z0-9_-]{12,}|ghp_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{20,})\b",
            ),
            "API Key",
            Box::new(|_| "[KEY_REDACTED]".to_owned()),
        );
        apply(
            compiled_regex(&RE_BEARER, r"(?i)Bearer\s+[A-Za-z0-9._~+/-]{12,}"),
            "Token",
            Box::new(|_| "Bearer [TOKEN_REDACTED]".to_owned()),
        );
    }

    if options.mask_id_and_bank_cards {
        apply(
            compiled_regex(
                &RE_CN_ID,
                r"\b[1-9]\d{5}(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[\dXx]\b",
            ),
            "身份证",
            Box::new(|raw| {
                let head: String = raw.chars().take(3).collect();
                let tail: String = raw.chars().rev().take(4).collect::<Vec<_>>().into_iter().rev().collect();
                format!("{head}***********{tail}")
            }),
        );
    }

    if options.mask_phone_and_email {
        apply(
            compiled_regex(&RE_PHONE, r"\b1[3-9]\d{9}\b"),
            "手机号",
            Box::new(|raw| {
                let head = &raw[..3];
                let tail = &raw[raw.len() - 4..];
                format!("{head}****{tail}")
            }),
        );
        apply(
            compiled_regex(
                &RE_EMAIL,
                r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b",
            ),
            "邮箱",
            Box::new(|raw| match raw.split_once('@') {
                Some((user, domain)) => {
                    let first: String = user.chars().take(1).collect();
                    format!("{first}***@{domain}")
                }
                None => "[EMAIL_REDACTED]".to_owned(),
            }),
        );
    }

    if options.mask_ip_addresses {
        let mut ip_index = 0usize;
        let mut ip_map: HashMap<String, String> = HashMap::new();
        apply(
            compiled_regex(
                &RE_IPV4,
                r"\b(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\b",
            ),
            "IP",
            Box::new(move |raw| {
                if raw == "127.0.0.1" || raw == "0.0.0.0" {
                    return raw.to_owned();
                }
                if let Some(existing) = ip_map.get(raw) {
                    return existing.clone();
                }
                ip_index += 1;
                let label = format!("[IP_{ip_index}]");
                ip_map.insert(raw.to_owned(), label.clone());
                label
            }),
        );
    }

    Ok(RedactionResult {
        output: working,
        hit_count,
        category_counts: counts,
    })
}

/// 将 CSV / TSV / Key-Value / 多空格对齐文本清洗为标准 Markdown 表格（与 macOS 端一致）。
pub fn to_markdown_table(input: &str) -> Result<String, ContractError> {
    validate_input_len(input)?;
    let raw_lines: Vec<&str> = input
        .lines()
        .map(str::trim)
        .filter(|line| !line.is_empty())
        .collect();
    if raw_lines.is_empty() {
        return Ok(String::new());
    }

    static RE_MULTI_SPACE: OnceLock<Regex> = OnceLock::new();
    let rows: Vec<Vec<String>> = if raw_lines.iter().all(|l| l.contains('\t')) {
        raw_lines
            .iter()
            .map(|l| l.split('\t').map(|c| c.trim().to_owned()).collect())
            .collect()
    } else if raw_lines.len() >= 2 && raw_lines.iter().all(|l| l.contains(',')) {
        raw_lines.iter().map(|l| split_csv_line(l)).collect()
    } else if raw_lines
        .iter()
        .all(|l| l.contains(':') || l.contains('：'))
    {
        let mut kv_rows = vec![vec!["字段".to_owned(), "值".to_owned()]];
        for line in &raw_lines {
            let normalized = line.replace('：', ":");
            if let Some((k, v)) = normalized.split_once(':') {
                kv_rows.push(vec![k.trim().to_owned(), v.trim().to_owned()]);
            }
        }
        kv_rows
    } else {
        let re = compiled_regex(&RE_MULTI_SPACE, r"\s{2,}");
        raw_lines
            .iter()
            .map(|l| re.split(l).map(|c| c.trim().to_owned()).collect())
            .collect()
    };

    let col_count = rows.iter().map(Vec::len).max().unwrap_or(0);
    if col_count == 0 {
        return Ok(input.to_owned());
    }

    let padded: Vec<Vec<String>> = rows
        .into_iter()
        .map(|row| {
            let mut copy: Vec<String> = row.into_iter().map(|c| c.replace('|', "\\|")).collect();
            copy.resize(col_count, String::new());
            copy
        })
        .collect();

    let mut out_lines = Vec::with_capacity(padded.len() + 1);
    out_lines.push(format!("| {} |", padded[0].join(" | ")));
    out_lines.push(format!("| {} |", vec!["---"; col_count].join(" | ")));
    for row in padded.iter().skip(1) {
        out_lines.push(format!("| {} |", row.join(" | ")));
    }
    Ok(out_lines.join("\n"))
}

fn split_csv_line(line: &str) -> Vec<String> {
    let mut result = Vec::new();
    let mut current = String::new();
    let mut in_quotes = false;
    for ch in line.chars() {
        if ch == '"' {
            in_quotes = !in_quotes;
        } else if ch == ',' && !in_quotes {
            result.push(current.trim().to_owned());
            current.clear();
        } else {
            current.push(ch);
        }
    }
    result.push(current.trim().to_owned());
    result
}

/// Base64 编解码。
pub fn base64_encode(bytes: &[u8]) -> String {
    BASE64_STD.encode(bytes)
}

pub fn base64_decode(input: &str) -> Result<Vec<u8>, ContractError> {
    BASE64_STD
        .decode(input.trim())
        .map_err(|err| ContractError::new(ErrorCode::InvalidArgument, format!("Invalid Base64: {err}")))
}

pub fn base64url_encode(bytes: &[u8]) -> String {
    BASE64_URL.encode(bytes)
}

pub fn base64url_decode(input: &str) -> Result<Vec<u8>, ContractError> {
    BASE64_URL
        .decode(input.trim().trim_end_matches('='))
        .map_err(|err| ContractError::new(ErrorCode::InvalidArgument, format!("Invalid Base64URL: {err}")))
}

/// Hex 编解码。
pub fn hex_encode(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0f) as usize] as char);
    }
    out
}

pub fn hex_decode(input: &str) -> Result<Vec<u8>, ContractError> {
    let clean: String = input.chars().filter(|c| !c.is_whitespace()).collect();
    if clean.len() % 2 != 0 {
        return Err(ContractError::new(
            ErrorCode::InvalidArgument,
            "Hex string must have even length",
        ));
    }
    let mut out = Vec::with_capacity(clean.len() / 2);
    let bytes = clean.as_bytes();
    for pair in bytes.chunks_exact(2) {
        let hi = hex_nibble(pair[0])?;
        let lo = hex_nibble(pair[1])?;
        out.push((hi << 4) | lo);
    }
    Ok(out)
}

fn hex_nibble(b: u8) -> Result<u8, ContractError> {
    match b {
        b'0'..=b'9' => Ok(b - b'0'),
        b'a'..=b'f' => Ok(b - b'a' + 10),
        b'A'..=b'F' => Ok(b - b'A' + 10),
        _ => Err(ContractError::new(
            ErrorCode::InvalidArgument,
            format!("Invalid hex character: {}", b as char),
        )),
    }
}

/// SHA-256 / SHA-512 / HMAC-SHA256 摘要（小写 Hex）。
pub fn sha256_hex(bytes: &[u8]) -> String {
    let digest = Sha256::digest(bytes);
    hex_encode(&digest)
}

pub fn sha512_hex(bytes: &[u8]) -> String {
    let digest = Sha512::digest(bytes);
    hex_encode(&digest)
}

pub fn hmac_sha256_hex(key: &[u8], data: &[u8]) -> Result<String, ContractError> {
    type HmacSha256 = Hmac<Sha256>;
    let mut mac = HmacSha256::new_from_slice(key)
        .map_err(|err| ContractError::new(ErrorCode::InvalidArgument, err.to_string()))?;
    mac.update(data);
    Ok(hex_encode(&mac.finalize().into_bytes()))
}

/// 解码 JWT 的 Header 与 Payload（不做签名验证，仅用于工具面板检查）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DecodedJwt {
    pub header_json: String,
    pub payload_json: String,
    pub signature_b64url: String,
}

pub fn decode_jwt_unverified(token: &str) -> Result<DecodedJwt, ContractError> {
    let trimmed = token.trim();
    let parts: Vec<&str> = trimmed.split('.').collect();
    if parts.len() != 3 {
        return Err(ContractError::new(
            ErrorCode::InvalidArgument,
            "JWT must contain 3 dot-separated segments",
        ));
    }
    let header_raw = String::from_utf8(base64url_decode(parts[0])?).map_err(|_| {
        ContractError::new(ErrorCode::SerializationError, "JWT header is not valid UTF-8")
    })?;
    let payload_raw = String::from_utf8(base64url_decode(parts[1])?).map_err(|_| {
        ContractError::new(
            ErrorCode::SerializationError,
            "JWT payload is not valid UTF-8",
        )
    })?;
    Ok(DecodedJwt {
        header_json: format_json(&header_raw, false)?,
        payload_json: format_json(&payload_raw, false)?,
        signature_b64url: parts[2].to_owned(),
    })
}

/// 模板变量渲染（支持 `{{key}}` 替换，单遍扫描无递归展开）。
pub fn render_template(template: &str, vars: &HashMap<String, String>) -> Result<String, ContractError> {
    validate_input_len(template)?;
    let mut out = String::with_capacity(template.len());
    let mut rest = template;
    while let Some(start) = rest.find("{{") {
        out.push_str(&rest[..start]);
        let after_start = &rest[start + 2..];
        if let Some(end) = after_start.find("}}") {
            let key = after_start[..end].trim();
            if let Some(val) = vars.get(key) {
                out.push_str(val);
            } else {
                out.push_str("{{");
                out.push_str(&after_start[..end]);
                out.push_str("}}");
            }
            rest = &after_start[end + 2..];
        } else {
            out.push_str("{{");
            rest = after_start;
        }
    }
    out.push_str(rest);
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_and_compacts_json_preserving_key_order_and_numbers() {
        let input = r#"{"z":1.000,"a":[1,2,{}],"empty":[]}"#;
        let pretty = format_json(input, false).unwrap();
        assert!(pretty.contains("\"z\": 1.000"));
        assert!(pretty.find("\"z\"").unwrap() < pretty.find("\"a\"").unwrap());
        assert_eq!(format_json(&pretty, true).unwrap(), input);
    }

    #[test]
    fn redacts_secrets_phones_emails_and_ips_consistently() {
        let sample = "Bearer abcdefghijklmnop 13812345678 alice@example.com 192.168.1.10 127.0.0.1 192.168.1.10";
        let res = redact_privacy_text(sample, RedactionOptions::default()).unwrap();
        assert!(res.output.contains("Bearer [TOKEN_REDACTED]"));
        assert!(res.output.contains("138****5678"));
        assert!(res.output.contains("a***@example.com"));
        assert!(res.output.contains("[IP_1] 127.0.0.1 [IP_1]"));
        assert!(res.hit_count >= 5);
    }

    #[test]
    fn converts_csv_and_kv_to_markdown_table() {
        let csv = "name,role\nAlice,Dev\nBob,PM";
        let md = to_markdown_table(csv).unwrap();
        assert_eq!(md, "| name | role |\n| --- | --- |\n| Alice | Dev |\n| Bob | PM |");

        let kv = "主机：10.0.0.1\n端口: 8080";
        let kv_md = to_markdown_table(kv).unwrap();
        assert!(kv_md.starts_with("| 字段 | 值 |"));
        assert!(kv_md.contains("| 主机 | 10.0.0.1 |"));
    }

    #[test]
    fn decodes_jwt_and_computes_hashes() {
        let header = base64url_encode(br#"{"alg":"HS256","typ":"JWT"}"#);
        let payload = base64url_encode(br#"{"sub":"oneboard"}"#);
        let jwt = format!("{header}.{payload}.sig123");
        let decoded = decode_jwt_unverified(&jwt).unwrap();
        assert!(decoded.header_json.contains("\"alg\": \"HS256\""));
        assert!(decoded.payload_json.contains("\"sub\": \"oneboard\""));
        assert_eq!(
            sha256_hex(b"abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
        assert_eq!(hmac_sha256_hex(b"secret", b"msg").unwrap().len(), 64);
    }

    #[test]
    fn renders_template_single_pass() {
        let mut vars = HashMap::new();
        vars.insert("name".into(), "OneBoard".into());
        vars.insert("ver".into(), "{{name}}".into());
        let rendered = render_template("Hello {{ name }} ({{ver}} / {{missing}})", &vars).unwrap();
        assert_eq!(rendered, "Hello OneBoard ({{name}} / {{missing}})");
    }
}

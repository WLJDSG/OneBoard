//! 纯 Rust 独立抓包、Mock 与断点引擎核心（替代 mitmproxy/Python）：
//! - 严格有界环形缓冲区（绝不无界增长内存），抓包态常驻目标 10–15 MB，停止即退出归零；
//! - 支持路径/Host Mock 规则匹配、HAR 1.2 导出与 cURL 命令生成。

use base64::{engine::general_purpose::STANDARD as BASE64_STANDARD, Engine as _};
use serde::{Deserialize, Serialize};
use std::collections::VecDeque;

pub const DEFAULT_MAX_CAPTURED_ENTRIES: usize = 512;
pub const MAX_CAPTURED_BODY_BYTES: usize = 256 * 1024;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct CapturedEntry {
    pub id: u64,
    pub method: String,
    pub url: String,
    pub status_code: u16,
    pub request_headers: Vec<(String, String)>,
    pub response_headers: Vec<(String, String)>,
    pub request_body_preview: String,
    pub response_body_preview: String,
    pub response_bytes: usize,
    pub duration_ms: u64,
    pub mocked: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct MockRule {
    pub id: String,
    pub url_contains: String,
    pub method: Option<String>,
    pub status_code: u16,
    pub content_type: String,
    pub body: String,
    pub enabled: bool,
}

#[derive(Debug, Clone)]
pub struct CaptureSession {
    max_entries: usize,
    next_id: u64,
    entries: VecDeque<CapturedEntry>,
    mock_rules: Vec<MockRule>,
}

impl CaptureSession {
    pub fn new(max_entries: usize) -> Self {
        Self {
            max_entries: max_entries.clamp(16, 4096),
            next_id: 1,
            entries: VecDeque::new(),
            mock_rules: Vec::new(),
        }
    }

    pub fn add_mock_rule(&mut self, rule: MockRule) {
        self.mock_rules.retain(|r| r.id != rule.id);
        self.mock_rules.push(rule);
    }

    pub fn match_mock(&self, method: &str, url: &str) -> Option<&MockRule> {
        self.mock_rules.iter().find(|rule| {
            rule.enabled
                && url.contains(&rule.url_contains)
                && rule
                    .method
                    .as_deref()
                    .map(|m| m.eq_ignore_ascii_case(method))
                    .unwrap_or(true)
        })
    }

    pub fn record(&mut self, mut entry: CapturedEntry) -> u64 {
        let id = self.next_id;
        self.next_id += 1;
        entry.id = id;

        if entry.request_body_preview.len() > MAX_CAPTURED_BODY_BYTES {
            entry.request_body_preview.truncate(MAX_CAPTURED_BODY_BYTES);
        }
        if entry.response_body_preview.len() > MAX_CAPTURED_BODY_BYTES {
            entry
                .response_body_preview
                .truncate(MAX_CAPTURED_BODY_BYTES);
        }

        while self.entries.len() >= self.max_entries {
            self.entries.pop_front();
        }
        self.entries.push_back(entry);
        id
    }

    pub fn entries(&self) -> &VecDeque<CapturedEntry> {
        &self.entries
    }

    pub fn clear(&mut self) {
        self.entries.clear();
    }

    /// 导出标准 HAR 1.2 JSON，供外部抓包工具或回放系统复用。
    pub fn export_har_json(&self) -> Result<String, serde_json::Error> {
        let har_entries: Vec<serde_json::Value> = self
            .entries
            .iter()
            .map(|e| {
                serde_json::json!({
                    "time": e.duration_ms,
                    "request": {
                        "method": e.method,
                        "url": e.url,
                        "headers": e.request_headers.iter().map(|(k, v)| serde_json::json!({"name": k, "value": v})).collect::<Vec<_>>(),
                    },
                    "response": {
                        "status": e.status_code,
                        "headers": e.response_headers.iter().map(|(k, v)| serde_json::json!({"name": k, "value": v})).collect::<Vec<_>>(),
                        "content": {
                            "size": e.response_bytes,
                            "text": e.response_body_preview
                        }
                    }
                })
            })
            .collect();

        let root = serde_json::json!({
            "log": {
                "version": "1.2",
                "creator": { "name": "oneboard-capture", "version": env!("CARGO_PKG_VERSION") },
                "entries": har_entries
            }
        });
        serde_json::to_string_pretty(&root)
    }
}

/// 生成单条抓包记录的可复现 cURL 命令。
pub fn to_curl_command(entry: &CapturedEntry) -> String {
    let mut parts = vec![format!("curl -X {}", entry.method)];
    for (k, v) in &entry.request_headers {
        let escaped_v = v.replace('\'', "'\\''");
        parts.push(format!("-H '{k}: {escaped_v}'"));
    }
    if !entry.request_body_preview.is_empty() {
        let escaped_body = entry.request_body_preview.replace('\'', "'\\''");
        parts.push(format!("--data-raw '{escaped_body}'"));
    }
    let escaped_url = entry.url.replace('\'', "'\\''");
    parts.push(format!("'{escaped_url}'"));
    parts.join(" ")
}

/// 解析 HTTP/1.x 首行，返回 (METHOD, TARGET, VERSION)。
pub fn parse_http_request_line(line: &str) -> Option<(String, String, String)> {
    let mut parts = line.trim().split_whitespace();
    let method = parts.next()?.to_string();
    let target = parts.next()?.to_string();
    let version = parts.next()?.to_string();
    if parts.next().is_some() {
        return None;
    }
    Some((method, target, version))
}

/// 拆分 HTTP/1.x 原始响应报文，返回 `(status_code, response_headers, body_slice)`。
pub fn parse_http_response(raw: &[u8]) -> (u16, Vec<(String, String)>, &[u8]) {
    let (head_end, sep_len) = if let Some(pos) = raw.windows(4).position(|w| w == b"\r\n\r\n") {
        (pos, 4)
    } else if let Some(pos) = raw.windows(2).position(|w| w == b"\n\n") {
        (pos, 2)
    } else {
        (raw.len(), 0)
    };

    let head = String::from_utf8_lossy(&raw[..head_end]);
    let mut lines = head.lines();
    let status_code = lines
        .next()
        .and_then(|line| line.split_whitespace().nth(1))
        .and_then(|code| code.parse::<u16>().ok())
        .unwrap_or(200);

    let mut headers = Vec::new();
    for line in lines {
        if let Some((k, v)) = line.split_once(':') {
            headers.push((k.trim().to_string(), v.trim().to_string()));
        }
    }

    let body = if sep_len > 0 && head_end + sep_len <= raw.len() {
        &raw[head_end + sep_len..]
    } else {
        &[][..]
    };
    (status_code, headers, body)
}

impl CapturedEntry {
    /// 生成与 macOS `CaptureModels.swift` 中 `CaptureFlow` 1:1 对齐的 `{"event":"flow","flow":{...}}` JSON 载荷。
    pub fn to_capture_flow_envelope(
        &self,
        timestamp_sec: f64,
        request_body: &[u8],
        response_body: &[u8],
        request_bytes: usize,
        protocol: &str,
        error: &str,
    ) -> serde_json::Value {
        let req_cut = request_bytes > MAX_CAPTURED_BODY_BYTES;
        let res_cut = self.response_bytes > MAX_CAPTURED_BODY_BYTES;
        let req_slice = &request_body[..request_body.len().min(MAX_CAPTURED_BODY_BYTES)];
        let res_slice = &response_body[..response_body.len().min(MAX_CAPTURED_BODY_BYTES)];

        let req_headers: Vec<serde_json::Value> = self
            .request_headers
            .iter()
            .map(|(k, v)| serde_json::json!({ "name": k, "value": v }))
            .collect();
        let res_headers: Vec<serde_json::Value> = self
            .response_headers
            .iter()
            .map(|(k, v)| serde_json::json!({ "name": k, "value": v }))
            .collect();

        serde_json::json!({
            "event": "flow",
            "flow": {
                "id": format!("rust-{}", self.id),
                "sessionID": "",
                "method": self.method,
                "url": self.url,
                "status": self.status_code,
                "duration": self.duration_ms as f64,
                "timestamp": timestamp_sec,
                "requestHeaders": req_headers,
                "responseHeaders": res_headers,
                "requestBody": BASE64_STANDARD.encode(req_slice),
                "responseBody": BASE64_STANDARD.encode(res_slice),
                "requestBytes": request_bytes,
                "responseBytes": self.response_bytes,
                "truncated": req_cut || res_cut,
                "requestTruncated": req_cut,
                "responseTruncated": res_cut,
                "error": error,
                "protocol": protocol,
                "completed": true,
                "favorite": false
            }
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_entry(url: &str) -> CapturedEntry {
        CapturedEntry {
            id: 0,
            method: "POST".into(),
            url: url.into(),
            status_code: 200,
            request_headers: vec![("Content-Type".into(), "application/json".into())],
            response_headers: vec![("Content-Type".into(), "application/json".into())],
            request_body_preview: r#"{"hello":"world"}"#.into(),
            response_body_preview: r#"{"ok":true}"#.into(),
            response_bytes: 11,
            duration_ms: 14,
            mocked: false,
        }
    }

    #[test]
    fn enforces_bounded_ring_buffer_capacity() {
        let mut session = CaptureSession::new(16);
        for i in 0..40 {
            session.record(sample_entry(&format!("https://api.example.com/item/{i}")));
        }
        assert_eq!(session.entries().len(), 16);
        assert!(session.entries().front().unwrap().url.ends_with("/24"));
        assert!(session.entries().back().unwrap().url.ends_with("/39"));
    }

    #[test]
    fn matches_mock_rules_and_exports_har_and_curl() {
        let mut session = CaptureSession::new(32);
        session.add_mock_rule(MockRule {
            id: "r1".into(),
            url_contains: "/v1/health".into(),
            method: Some("GET".into()),
            status_code: 200,
            content_type: "application/json".into(),
            body: r#"{"status":"mocked"}"#.into(),
            enabled: true,
        });

        assert!(session
            .match_mock("GET", "https://api.example.com/v1/health")
            .is_some());
        assert!(session
            .match_mock("POST", "https://api.example.com/v1/health")
            .is_none());

        let entry = sample_entry("https://api.example.com/v1/items");
        let curl = to_curl_command(&entry);
        assert!(curl.contains("curl -X POST"));
        assert!(curl.contains("Content-Type: application/json"));

        session.record(entry);
        let har = session.export_har_json().unwrap();
        assert!(har.contains("\"version\": \"1.2\""));
        assert!(har.contains("oneboard-capture"));
    }

    #[test]
    fn parses_http_request_lines() {
        let parsed = parse_http_request_line("CONNECT example.com:443 HTTP/1.1\r\n").unwrap();
        assert_eq!(parsed.0, "CONNECT");
        assert_eq!(parsed.1, "example.com:443");
        assert_eq!(parsed.2, "HTTP/1.1");
    }

    #[test]
    fn parses_http_response_and_builds_capture_flow_envelope() {
        let raw = b"HTTP/1.1 201 Created\r\nContent-Type: application/json\r\nX-Test: 1\r\n\r\n{\"id\":42}";
        let (status, headers, body) = parse_http_response(raw);
        assert_eq!(status, 201);
        assert_eq!(headers.len(), 2);
        assert_eq!(headers[0], ("Content-Type".into(), "application/json".into()));
        assert_eq!(body, br#"{"id":42}"#);

        let mut entry = sample_entry("https://api.example.com/v1/items");
        entry.id = 7;
        entry.status_code = status;
        entry.response_headers = headers;
        entry.response_bytes = body.len();

        let envelope = entry.to_capture_flow_envelope(
            1_700_000_000.5,
            br#"{"hello":"world"}"#,
            body,
            17,
            "HTTP/1.1",
            "",
        );
        assert_eq!(envelope["event"], "flow");
        assert_eq!(envelope["flow"]["id"], "rust-7");
        assert_eq!(envelope["flow"]["status"], 201);
        assert_eq!(envelope["flow"]["requestBytes"], 17);
        assert_eq!(envelope["flow"]["responseBytes"], 9);
        assert_eq!(envelope["flow"]["protocol"], "HTTP/1.1");
        assert_eq!(envelope["flow"]["completed"], true);
        assert_eq!(
            envelope["flow"]["responseHeaders"][0]["name"],
            "Content-Type"
        );
        assert_eq!(
            envelope["flow"]["responseBody"],
            BASE64_STANDARD.encode(br#"{"id":42}"#)
        );
    }
}

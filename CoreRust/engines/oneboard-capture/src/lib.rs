//! 纯 Rust 独立抓包、Mock 与断点引擎核心（替代 mitmproxy/Python）：
//! - 严格有界环形缓冲区（绝不无界增长内存），抓包态常驻目标 10–15 MB，停止即退出归零；
//! - 支持路径/Host Mock 规则匹配、HAR 1.2 导出与 cURL 命令生成。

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
}

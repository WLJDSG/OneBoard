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

/// 单遍反转义常见的反斜杠序列（`\"`, `\'`, `\\`, `\/`, `\n`, `\r`, `\t`, `\b`, `\f`, `\uXXXX` 含 UTF-16 代理对）。
/// 未知的 `\x` 序列原样保留。
pub fn unescape_backslash_sequences(input: &str) -> String {
    let chars: Vec<char> = input.chars().collect();
    let mut out = String::with_capacity(input.len());
    let mut i = 0;

    let parse_hex4 = |start: usize| -> Option<u16> {
        if start + 4 > chars.len() {
            return None;
        }
        let mut val: u16 = 0;
        for j in 0..4 {
            let d = chars[start + j].to_digit(16)? as u16;
            val = (val << 4) | d;
        }
        Some(val)
    };

    while i < chars.len() {
        let ch = chars[i];
        if ch == '\\' && i + 1 < chars.len() {
            match chars[i + 1] {
                '"' => {
                    out.push('"');
                    i += 2;
                }
                '\'' => {
                    out.push('\'');
                    i += 2;
                }
                '\\' => {
                    out.push('\\');
                    i += 2;
                }
                '/' => {
                    out.push('/');
                    i += 2;
                }
                'n' => {
                    out.push('\n');
                    i += 2;
                }
                'r' => {
                    out.push('\r');
                    i += 2;
                }
                't' => {
                    out.push('\t');
                    i += 2;
                }
                'b' => {
                    out.push('\u{0008}');
                    i += 2;
                }
                'f' => {
                    out.push('\u{000C}');
                    i += 2;
                }
                'u' => {
                    if let Some(first) = parse_hex4(i + 2) {
                        if (0xD800..=0xDBFF).contains(&first)
                            && i + 12 <= chars.len()
                            && chars[i + 6] == '\\'
                            && chars[i + 7] == 'u'
                        {
                            if let Some(second) = parse_hex4(i + 8) {
                                if (0xDC00..=0xDFFF).contains(&second) {
                                    let code_point = 0x10000
                                        + (((first - 0xD800) as u32) << 10)
                                        + ((second - 0xDC00) as u32);
                                    if let Some(decoded) = char::from_u32(code_point) {
                                        out.push(decoded);
                                        i += 12;
                                        continue;
                                    }
                                }
                            }
                        }
                        if let Some(decoded) = char::from_u32(first as u32) {
                            out.push(decoded);
                            i += 6;
                            continue;
                        }
                    }
                    out.push('\\');
                    out.push('u');
                    i += 2;
                }
                other => {
                    out.push('\\');
                    out.push(other);
                    i += 2;
                }
            }
        } else {
            out.push(ch);
            i += 1;
        }
    }

    out
}

fn contains_backslash_escape(input: &str) -> bool {
    let bytes = input.as_bytes();
    let mut i = 0;
    while i + 1 < bytes.len() {
        if bytes[i] == b'\\' {
            match bytes[i + 1] {
                b'"' | b'\'' | b'\\' | b'/' | b'n' | b'r' | b't' | b'b' | b'f' | b'u' => {
                    return true;
                }
                _ => {}
            }
        }
        i += 1;
    }
    false
}

/// 单遍反转义 XML/HTML 预定义实体及等价数字实体（`&lt;`, `&gt;`, `&quot;`, `&apos;`, `&amp;`）。
/// 单遍扫描保证 `&amp;amp;` 只还原为 `&amp;`，不会破坏 XML 结构。
pub fn unescape_xml_entities(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut rest = input;
    while let Some(amp) = rest.find('&') {
        out.push_str(&rest[..amp]);
        let after = &rest[amp..];
        if let Some(semi) = after.find(';') {
            if semi > 1 && semi <= 10 {
                let entity = &after[1..semi];
                let decoded = match entity.to_ascii_lowercase().as_str() {
                    "lt" | "#60" | "#x3c" => Some('<'),
                    "gt" | "#62" | "#x3e" => Some('>'),
                    "quot" | "#34" | "#x22" => Some('"'),
                    "apos" | "#39" | "#x27" => Some('\''),
                    "amp" | "#38" | "#x26" => Some('&'),
                    _ => None,
                };
                if let Some(ch) = decoded {
                    out.push(ch);
                    rest = &after[semi + 1..];
                    continue;
                }
            }
        }
        out.push('&');
        rest = &after[1..];
    }
    out.push_str(rest);
    out
}

fn starts_with_escaped_xml(input: &str) -> bool {
    let trimmed = input.trim_start();
    let lower = trimmed
        .chars()
        .take(6)
        .collect::<String>()
        .to_ascii_lowercase();
    lower.starts_with("&lt;") || lower.starts_with("&#60;") || lower.starts_with("&#x3c;")
}

fn prepare_json_input(input: &str) -> Result<String, ContractError> {
    if let Ok(value) = serde_json::from_str::<serde_json::Value>(input) {
        if let serde_json::Value::String(inner) = value {
            let trimmed_inner = inner.trim();
            let looks_nested = trimmed_inner.starts_with('{')
                || trimmed_inner.starts_with('[')
                || trimmed_inner.starts_with('"')
                || contains_backslash_escape(trimmed_inner);
            if looks_nested {
                let mut current = inner;
                let mut first_unwrap_err: Option<serde_json::Error> = None;
                for pass in 0..4 {
                    match serde_json::from_str::<serde_json::Value>(&current) {
                        Ok(serde_json::Value::Object(_)) | Ok(serde_json::Value::Array(_)) => {
                            return Ok(current);
                        }
                        Ok(serde_json::Value::String(next)) => {
                            let next_trimmed = next.trim();
                            if next_trimmed.starts_with('{')
                                || next_trimmed.starts_with('[')
                                || next_trimmed.starts_with('"')
                                || contains_backslash_escape(next_trimmed)
                            {
                                current = next;
                                continue;
                            }
                            break;
                        }
                        Ok(_) => break,
                        Err(err) => {
                            if pass == 0 {
                                let t = current.trim();
                                if t.starts_with('{') || t.starts_with('[') {
                                    first_unwrap_err = Some(err);
                                }
                            }
                            if contains_backslash_escape(&current) {
                                let next = unescape_backslash_sequences(&current);
                                if next != current {
                                    current = next;
                                    continue;
                                }
                            }
                            break;
                        }
                    }
                }
                if let Some(err) = first_unwrap_err {
                    return Err(ContractError::new(
                        ErrorCode::SerializationError,
                        format!(
                            "Invalid JSON (line {}, column {}): {err}",
                            err.line(),
                            err.column()
                        ),
                    ));
                }
            }
        }
        return Ok(input.to_owned());
    }

    let original_err = serde_json::from_str::<serde_json::Value>(input).unwrap_err();
    let mut best_unescaped_err: Option<serde_json::Error> = None;
    if contains_backslash_escape(input) {
        let mut candidate = input.to_owned();
        for _ in 0..4 {
            let unescaped = unescape_backslash_sequences(&candidate);
            if unescaped == candidate {
                break;
            }
            candidate = unescaped;
            match serde_json::from_str::<serde_json::Value>(&candidate) {
                Ok(val) => {
                    if let serde_json::Value::String(inner) = val {
                        let t = inner.trim();
                        if t.starts_with('{') || t.starts_with('[') {
                            if matches!(
                                serde_json::from_str::<serde_json::Value>(&inner),
                                Ok(serde_json::Value::Object(_)) | Ok(serde_json::Value::Array(_))
                            ) {
                                return Ok(inner);
                            }
                            candidate = inner;
                            continue;
                        }
                    }
                    return Ok(candidate);
                }
                Err(err) => {
                    let t = candidate.trim();
                    if (t.starts_with('{') || t.starts_with('[')) && best_unescaped_err.is_none() {
                        best_unescaped_err = Some(err);
                    }
                }
            }
        }
    }

    let report_err = best_unescaped_err.as_ref().unwrap_or(&original_err);
    Err(ContractError::new(
        ErrorCode::SerializationError,
        format!(
            "Invalid JSON (line {}, column {}): {report_err}",
            report_err.line(),
            report_err.column()
        ),
    ))
}

/// 仅重排 JSON 空白，严格保留数字精度、键顺序与字符串转义（与 macOS `TextToolService.formatJSON` 一致）。
/// 支持自动去除转义（带引号 JSON 字符串或未加引号的 `\"` / `\n` 转义 JSON）。
pub fn format_json(input: &str, compact: bool) -> Result<String, ContractError> {
    validate_input_len(input)?;
    let prepared = prepare_json_input(input)?;

    let chars: Vec<char> = prepared.chars().collect();
    let mut output = String::with_capacity(prepared.len() + prepared.len() / 4);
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

#[derive(Debug, Clone)]
enum XmlNode {
    Declaration(String),
    ProcessingInstruction(String),
    Comment(String),
    Doctype(String),
    CData(String),
    Text(String),
    Element {
        name: String,
        attrs: String,
        children: Vec<XmlNode>,
        self_closing: bool,
    },
}

struct XmlCursor<'a> {
    chars: Vec<char>,
    pos: usize,
    line: usize,
    col: usize,
    _raw: &'a str,
}

impl<'a> XmlCursor<'a> {
    fn new(raw: &'a str) -> Self {
        Self {
            chars: raw.chars().collect(),
            pos: 0,
            line: 1,
            col: 1,
            _raw: raw,
        }
    }

    fn is_eof(&self) -> bool {
        self.pos >= self.chars.len()
    }

    fn peek(&self) -> Option<char> {
        self.chars.get(self.pos).copied()
    }

    fn starts_with(&self, s: &str) -> bool {
        let target: Vec<char> = s.chars().collect();
        if self.pos + target.len() > self.chars.len() {
            return false;
        }
        self.chars[self.pos..self.pos + target.len()] == target[..]
    }

    fn advance(&mut self) -> Option<char> {
        let ch = self.chars.get(self.pos).copied()?;
        self.pos += 1;
        if ch == '\n' {
            self.line += 1;
            self.col = 1;
        } else if ch == '\r' {
            if self.peek() == Some('\n') {
                self.pos += 1;
            }
            self.line += 1;
            self.col = 1;
        } else {
            self.col += 1;
        }
        Some(ch)
    }

    fn err(&self, line: usize, col: usize, msg: impl Into<String>) -> ContractError {
        ContractError::new(
            ErrorCode::SerializationError,
            format!("Invalid XML (line {line}, column {col}): {}", msg.into()),
        )
    }

    fn read_until(&mut self, delimiter: &str, kind: &str, start_line: usize, start_col: usize) -> Result<String, ContractError> {
        let mut out = String::new();
        while !self.is_eof() {
            if self.starts_with(delimiter) {
                for _ in delimiter.chars() {
                    self.advance();
                }
                return Ok(out);
            }
            if let Some(ch) = self.advance() {
                out.push(ch);
            }
        }
        Err(self.err(
            start_line,
            start_col,
            format!("unclosed {kind}, expected \"{delimiter}\""),
        ))
    }

    fn is_name_start(ch: char) -> bool {
        ch.is_alphabetic() || ch == '_' || ch == ':'
    }

    fn is_name_char(ch: char) -> bool {
        ch.is_alphanumeric() || ch == '_' || ch == ':' || ch == '-' || ch == '.'
    }

    fn read_name(&mut self) -> Result<String, ContractError> {
        let line = self.line;
        let col = self.col;
        let Some(first) = self.peek() else {
            return Err(self.err(line, col, "expected tag or attribute name"));
        };
        if !Self::is_name_start(first) {
            return Err(self.err(line, col, format!("invalid name start character '{first}'")));
        }
        let mut name = String::new();
        while let Some(ch) = self.peek() {
            if Self::is_name_char(ch) {
                name.push(self.advance().unwrap());
            } else {
                break;
            }
        }
        Ok(name)
    }

    fn skip_ws(&mut self) {
        while let Some(ch) = self.peek() {
            if ch.is_whitespace() {
                self.advance();
            } else {
                break;
            }
        }
    }

    fn read_attributes(&mut self) -> Result<(String, bool), ContractError> {
        let mut attrs = String::new();
        loop {
            let had_ws = self.peek().is_some_and(char::is_whitespace);
            self.skip_ws();
            if self.is_eof() {
                return Err(self.err(self.line, self.col, "unclosed start tag, expected '>'"));
            }
            if self.starts_with("/>") {
                self.advance();
                self.advance();
                return Ok((attrs, true));
            }
            if self.peek() == Some('>') {
                self.advance();
                return Ok((attrs, false));
            }
            if !had_ws {
                return Err(self.err(
                    self.line,
                    self.col,
                    "missing whitespace before attribute name",
                ));
            }
            let attr_name = self.read_name()?;
            self.skip_ws();
            if self.peek() != Some('=') {
                return Err(self.err(
                    self.line,
                    self.col,
                    format!("attribute '{attr_name}' is missing '='"),
                ));
            }
            self.advance();
            self.skip_ws();
            let Some(quote) = self.peek() else {
                return Err(self.err(
                    self.line,
                    self.col,
                    format!("attribute '{attr_name}' is missing value"),
                ));
            };
            if quote != '"' && quote != '\'' {
                return Err(self.err(
                    self.line,
                    self.col,
                    format!("attribute '{attr_name}' value must be enclosed in quotes"),
                ));
            }
            let q_line = self.line;
            let q_col = self.col;
            self.advance();
            let mut val = String::new();
            let mut closed = false;
            while let Some(ch) = self.peek() {
                if ch == quote {
                    self.advance();
                    closed = true;
                    break;
                }
                if ch == '<' {
                    return Err(self.err(
                        self.line,
                        self.col,
                        format!("unescaped '<' in attribute '{attr_name}' value"),
                    ));
                }
                val.push(self.advance().unwrap());
            }
            if !closed {
                return Err(self.err(
                    q_line,
                    q_col,
                    format!("unclosed quote for attribute '{attr_name}'"),
                ));
            }
            attrs.push(' ');
            attrs.push_str(&attr_name);
            attrs.push('=');
            attrs.push(quote);
            attrs.push_str(&val);
            attrs.push(quote);
        }
    }

    fn read_doctype(&mut self, start_line: usize, start_col: usize) -> Result<String, ContractError> {
        let mut out = String::new();
        let mut bracket_depth = 0usize;
        let mut quote: Option<char> = None;
        while let Some(ch) = self.advance() {
            if let Some(q) = quote {
                out.push(ch);
                if ch == q {
                    quote = None;
                }
                continue;
            }
            match ch {
                '"' | '\'' => {
                    quote = Some(ch);
                    out.push(ch);
                }
                '[' => {
                    bracket_depth += 1;
                    out.push(ch);
                }
                ']' => {
                    if bracket_depth > 0 {
                        bracket_depth -= 1;
                    }
                    out.push(ch);
                }
                '>' if bracket_depth == 0 => {
                    return Ok(out);
                }
                _ => out.push(ch),
            }
        }
        Err(self.err(start_line, start_col, "unclosed DOCTYPE declaration, expected '>'"))
    }
}

fn parse_xml_nodes(input: &str) -> Result<Vec<XmlNode>, ContractError> {
    let mut cursor = XmlCursor::new(input);
    let mut roots: Vec<XmlNode> = Vec::new();
    let mut stack: Vec<(String, String, Vec<XmlNode>, usize, usize)> = Vec::new();
    let mut seen_root = false;

    while !cursor.is_eof() {
        let start_line = cursor.line;
        let start_col = cursor.col;
        if cursor.starts_with("<!--") {
            for _ in 0..4 {
                cursor.advance();
            }
            let body = cursor.read_until("-->", "comment", start_line, start_col)?;
            let node = XmlNode::Comment(body);
            if let Some(top) = stack.last_mut() {
                top.2.push(node);
            } else {
                roots.push(node);
            }
        } else if cursor.starts_with("<![CDATA[") {
            if stack.is_empty() {
                return Err(cursor.err(start_line, start_col, "CDATA section is not allowed outside root element"));
            }
            for _ in 0..9 {
                cursor.advance();
            }
            let body = cursor.read_until("]]>", "CDATA section", start_line, start_col)?;
            stack.last_mut().unwrap().2.push(XmlNode::CData(body));
        } else if cursor.starts_with("<?") {
            cursor.advance();
            cursor.advance();
            let body = cursor.read_until("?>", "processing instruction", start_line, start_col)?;
            let is_decl = body.len() >= 3
                && body[..3].eq_ignore_ascii_case("xml")
                && body
                    .chars()
                    .nth(3)
                    .is_none_or(char::is_whitespace);
            let node = if is_decl && stack.is_empty() {
                XmlNode::Declaration(body)
            } else {
                XmlNode::ProcessingInstruction(body)
            };
            if let Some(top) = stack.last_mut() {
                top.2.push(node);
            } else {
                roots.push(node);
            }
        } else if cursor.starts_with("<!DOCTYPE") || cursor.starts_with("<!doctype") {
            if !stack.is_empty() {
                return Err(cursor.err(start_line, start_col, "DOCTYPE declaration is not allowed inside an element"));
            }
            for _ in 0..9 {
                cursor.advance();
            }
            let body = cursor.read_doctype(start_line, start_col)?;
            roots.push(XmlNode::Doctype(body));
        } else if cursor.starts_with("</") {
            cursor.advance();
            cursor.advance();
            let close_name = cursor.read_name()?;
            cursor.skip_ws();
            if cursor.peek() != Some('>') {
                return Err(cursor.err(
                    cursor.line,
                    cursor.col,
                    format!("unclosed end tag '</{close_name}'"),
                ));
            }
            cursor.advance();
            let Some((open_name, attrs, children, _, _)) = stack.pop() else {
                return Err(cursor.err(
                    start_line,
                    start_col,
                    format!("unexpected closing tag '</{close_name}>'"),
                ));
            };
            if open_name != close_name {
                return Err(cursor.err(
                    start_line,
                    start_col,
                    format!("mismatched closing tag '</{close_name}>', expected '</{open_name}>'"),
                ));
            }
            let element = XmlNode::Element {
                name: open_name,
                attrs,
                children,
                self_closing: false,
            };
            if let Some(parent) = stack.last_mut() {
                parent.2.push(element);
            } else {
                roots.push(element);
            }
        } else if cursor.peek() == Some('<') {
            cursor.advance();
            let name = cursor.read_name()?;
            let (attrs, self_closing) = cursor.read_attributes()?;
            if stack.is_empty() {
                if seen_root {
                    return Err(cursor.err(
                        start_line,
                        start_col,
                        format!("multiple root elements found ('<{name}>')"),
                    ));
                }
                seen_root = true;
            }
            if self_closing {
                let element = XmlNode::Element {
                    name,
                    attrs,
                    children: Vec::new(),
                    self_closing: true,
                };
                if let Some(parent) = stack.last_mut() {
                    parent.2.push(element);
                } else {
                    roots.push(element);
                }
            } else {
                stack.push((name, attrs, Vec::new(), start_line, start_col));
            }
        } else {
            let mut text = String::new();
            while let Some(ch) = cursor.peek() {
                if ch == '<' {
                    break;
                }
                if cursor.starts_with("]]>") {
                    return Err(cursor.err(cursor.line, cursor.col, "unexpected ']]>' in text content"));
                }
                text.push(cursor.advance().unwrap());
            }
            if stack.is_empty() {
                if !text.trim().is_empty() {
                    return Err(cursor.err(
                        start_line,
                        start_col,
                        "unexpected text content outside root element",
                    ));
                }
            } else {
                stack.last_mut().unwrap().2.push(XmlNode::Text(text));
            }
        }
    }

    if let Some((open_name, _, _, line, col)) = stack.last() {
        return Err(cursor.err(
            *line,
            *col,
            format!("unclosed tag '<{open_name}>'"),
        ));
    }
    if !seen_root {
        return Err(cursor.err(1, 1, "missing root element"));
    }
    Ok(roots)
}

fn write_xml_nodes(nodes: &[XmlNode], depth: usize, compact: bool, out: &mut String) {
    let push_indent = |buf: &mut String, d: usize| {
        if !compact {
            for _ in 0..d {
                buf.push_str("  ");
            }
        }
    };
    let push_sep = |buf: &mut String| {
        if !compact && !buf.is_empty() && !buf.ends_with('\n') {
            buf.push('\n');
        }
    };

    for node in nodes {
        match node {
            XmlNode::Declaration(body) => {
                push_sep(out);
                out.push_str("<?");
                out.push_str(body);
                out.push_str("?>");
            }
            XmlNode::ProcessingInstruction(body) => {
                push_sep(out);
                push_indent(out, depth);
                out.push_str("<?");
                out.push_str(body);
                out.push_str("?>");
            }
            XmlNode::Comment(body) => {
                push_sep(out);
                push_indent(out, depth);
                out.push_str("<!--");
                out.push_str(body);
                out.push_str("-->");
            }
            XmlNode::Doctype(body) => {
                push_sep(out);
                out.push_str("<!DOCTYPE");
                out.push_str(body);
                out.push('>');
            }
            XmlNode::CData(body) => {
                push_sep(out);
                push_indent(out, depth);
                out.push_str("<![CDATA[");
                out.push_str(body);
                out.push_str("]]>");
            }
            XmlNode::Text(text) => {
                if !text.trim().is_empty() {
                    out.push_str(text);
                }
            }
            XmlNode::Element {
                name,
                attrs,
                children,
                self_closing,
            } => {
                push_sep(out);
                push_indent(out, depth);
                out.push('<');
                out.push_str(name);
                out.push_str(attrs);
                if *self_closing {
                    out.push_str("/>");
                    continue;
                }
                out.push('>');

                let meaningful: Vec<&XmlNode> = children
                    .iter()
                    .filter(|c| !matches!(c, XmlNode::Text(t) if t.trim().is_empty()))
                    .collect();

                if meaningful.is_empty() {
                    out.push_str("</");
                    out.push_str(name);
                    out.push('>');
                    continue;
                }

                if meaningful.len() == 1 {
                    if let XmlNode::Text(t) = meaningful[0] {
                        let content = if compact { t.trim() } else { t.as_str() };
                        if compact || !t.contains('\n') {
                            out.push_str(content.trim());
                            out.push_str("</");
                            out.push_str(name);
                            out.push('>');
                            continue;
                        }
                    } else if let XmlNode::CData(body) = meaningful[0] {
                        if compact || !body.contains('\n') {
                            out.push_str("<![CDATA[");
                            out.push_str(body);
                            out.push_str("]]></");
                            out.push_str(name);
                            out.push('>');
                            continue;
                        }
                    }
                }

                let has_non_ws_text = meaningful.iter().any(|c| matches!(c, XmlNode::Text(_)));
                let has_non_text = meaningful.iter().any(|c| !matches!(c, XmlNode::Text(_)));

                if has_non_ws_text && has_non_text {
                    // Mixed content: preserve inline children without injecting extra indentation.
                    for child in children {
                        write_xml_nodes(std::slice::from_ref(child), depth + 1, true, out);
                    }
                    out.push_str("</");
                    out.push_str(name);
                    out.push('>');
                    continue;
                }

                for child in meaningful {
                    if let XmlNode::Text(t) = child {
                        push_sep(out);
                        push_indent(out, depth + 1);
                        out.push_str(t.trim());
                    } else {
                        write_xml_nodes(std::slice::from_ref(child), depth + 1, compact, out);
                    }
                }
                push_sep(out);
                push_indent(out, depth);
                out.push_str("</");
                out.push_str(name);
                out.push('>');
            }
        }
    }
}

fn prepare_xml_input(input: &str) -> (String, bool) {
    let stripped = input.strip_prefix('\u{FEFF}').unwrap_or(input);
    let mut candidate = stripped.trim().to_owned();
    if candidate.is_empty() || parse_xml_nodes(&candidate).is_ok() {
        return (candidate, false);
    }

    let mut changed = false;
    for _ in 0..4 {
        let trimmed = candidate.trim();
        let next = if trimmed.starts_with('"')
            && trimmed.ends_with('"')
            && trimmed.len() >= 2
            && serde_json::from_str::<String>(trimmed).is_ok()
        {
            serde_json::from_str::<String>(trimmed).unwrap()
        } else if contains_backslash_escape(trimmed) {
            unescape_backslash_sequences(trimmed)
        } else if starts_with_escaped_xml(trimmed) {
            unescape_xml_entities(trimmed)
        } else {
            break;
        };
        let next_trimmed = next.trim().to_owned();
        if next_trimmed == candidate {
            break;
        }
        candidate = next_trimmed;
        changed = true;
        if parse_xml_nodes(&candidate).is_ok() {
            return (candidate, true);
        }
    }

    (candidate, changed)
}

/// 校验并格式化/压缩 XML 文本（支持自动去除转义：引号字符串、反斜杠转义、XML 实体转义）。
/// 格式错误时返回包含 1-based 行号与列号的错误描述。
pub fn format_xml(input: &str, compact: bool) -> Result<String, ContractError> {
    validate_input_len(input)?;
    let (prepared, _unescaped) = prepare_xml_input(input);
    if prepared.trim().is_empty() {
        return Err(ContractError::new(
            ErrorCode::SerializationError,
            "Invalid XML (line 1, column 1): input is empty",
        ));
    }
    let nodes = parse_xml_nodes(&prepared)?;
    let mut out = String::with_capacity(prepared.len() + prepared.len() / 4);
    write_xml_nodes(&nodes, 0, compact, &mut out);
    Ok(out)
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
        assert_eq!(format_json(r#""hello""#, false).unwrap(), r#""hello""#);
    }

    #[test]
    fn auto_unescapes_json_and_reports_error_location() {
        let quoted_escaped = r#""{\"a\":1,\"b\":[true,false]}""#;
        assert_eq!(
            format_json(quoted_escaped, true).unwrap(),
            r#"{"a":1,"b":[true,false]}"#
        );

        let unquoted_escaped = r#"{\"a\":1,\"msg\":\"hi\"}"#;
        assert_eq!(
            format_json(unquoted_escaped, true).unwrap(),
            r#"{"a":1,"msg":"hi"}"#
        );

        let double_escaped = r#""\"{\\\"x\\\":2}\"""#;
        assert_eq!(format_json(double_escaped, true).unwrap(), r#"{"x":2}"#);

        let err = format_json("{\n  \"a\":\n}", false).unwrap_err();
        assert!(err.message.contains("line 3"));
        assert!(err.message.contains("column"));

        let escaped_broken = r#"{\"marketingPolicy\":\"19"031709\"}"#;
        let err = format_json(escaped_broken, false).unwrap_err();
        assert!(err.message.contains("line 1"));
        // Error must point to the unescaped quote/digit near the end, not column 2 ('\').
        assert!(
            err.message.contains("column 24"),
            "unexpected error: {}",
            err.message
        );
    }

    #[test]
    fn formats_compacts_and_unescapes_xml() {
        let raw = r#"<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE root [<!ELEMENT root ANY>]><!--note--><root id="1"><item>hello</item><empty/><data><![CDATA[<raw>&]]></data><mixed>Hi <b>world</b>!</mixed></root>"#;
        let pretty = format_xml(raw, false).unwrap();
        assert!(pretty.contains("<?xml version=\"1.0\" encoding=\"UTF-8\"?>"));
        assert!(pretty.contains("  <item>hello</item>"));
        assert!(pretty.contains("  <empty/>"));
        assert!(pretty.contains("  <data><![CDATA[<raw>&]]></data>"));
        assert!(pretty.contains("  <mixed>Hi <b>world</b>!</mixed>"));
        let compact = format_xml(&pretty, true).unwrap();
        assert!(!compact.contains('\n'));
        assert!(compact.contains("<item>hello</item>"));

        let quoted_escaped = r#""<root>\n  <a id=\"1\">ok</a>\n</root>""#;
        assert_eq!(
            format_xml(quoted_escaped, true).unwrap(),
            r#"<root><a id="1">ok</a></root>"#
        );

        let unquoted_escaped = r#"<root><a id=\"1\">ok</a></root>"#;
        assert_eq!(
            format_xml(unquoted_escaped, true).unwrap(),
            r#"<root><a id="1">ok</a></root>"#
        );

        let entity_escaped = "&lt;root&gt;&lt;val&gt;a &amp;amp; b&lt;/val&gt;&lt;/root&gt;";
        assert_eq!(
            format_xml(entity_escaped, true).unwrap(),
            "<root><val>a &amp; b</val></root>"
        );

        let combined = r#""&lt;root&gt;&lt;x&gt;1&lt;/x&gt;&lt;/root&gt;""#;
        assert_eq!(format_xml(combined, true).unwrap(), "<root><x>1</x></root>");
    }

    #[test]
    fn reports_xml_error_locations() {
        let mismatch = "<root>\n  <a>text</b>\n</root>";
        let err = format_xml(mismatch, false).unwrap_err();
        assert!(err.message.contains("line 2"));
        assert!(err.message.contains("mismatched closing tag"));

        let unclosed = "<root>\n  <open>";
        let err = format_xml(unclosed, false).unwrap_err();
        assert!(err.message.contains("line 2"));
        assert!(err.message.contains("unclosed tag"));

        let bad_attr = "<root attr=\"oops></root>";
        let err = format_xml(bad_attr, false).unwrap_err();
        assert!(err.message.contains("unescaped '<'"));

        let unclosed_quote = "<root attr=\"oops";
        let err = format_xml(unclosed_quote, false).unwrap_err();
        assert!(err.message.contains("unclosed quote"));

        let multi_root = "<a/><b/>";
        let err = format_xml(multi_root, false).unwrap_err();
        assert!(err.message.contains("multiple root elements"));

        let empty = "   ";
        let err = format_xml(empty, false).unwrap_err();
        assert!(err.message.contains("empty"));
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

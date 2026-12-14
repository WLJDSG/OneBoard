use oneboard_capture::{
    parse_http_request_line, CaptureSession, CapturedEntry, MockRule, DEFAULT_MAX_CAPTURED_ENTRIES,
};
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

fn main() {
    let mut bind_host = String::from("127.0.0.1");
    let mut port: u16 = 18888;
    let mut parent_pid: Option<u32> = None;
    let mut max_entries = DEFAULT_MAX_CAPTURED_ENTRIES;
    let mut mock_file: Option<PathBuf> = None;

    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--port" => {
                if let Some(v) = args.next().and_then(|s| s.parse().ok()) {
                    port = v;
                }
            }
            "--listen" => {
                if let Some(addr) = args.next() {
                    if let Some((h, p)) = addr.rsplit_once(':') {
                        if let Ok(parsed_port) = p.parse::<u16>() {
                            if !h.is_empty() {
                                bind_host = h.to_string();
                            }
                            port = parsed_port;
                        }
                    }
                }
            }
            "--parent-pid" => {
                parent_pid = args.next().and_then(|s| s.parse().ok());
            }
            "--max-entries" => {
                if let Some(v) = args.next().and_then(|s| s.parse().ok()) {
                    max_entries = v;
                }
            }
            "--mock-file" => {
                mock_file = args.next().map(PathBuf::from);
            }
            "--version" => {
                println!("oneboard-capture {}", env!("CARGO_PKG_VERSION"));
                return;
            }
            _ => {}
        }
    }

    let running = Arc::new(AtomicBool::new(true));
    if let Some(pid) = parent_pid {
        spawn_parent_watchdog(pid, Arc::clone(&running));
    }
    spawn_stdin_command_listener(Arc::clone(&running));

    let mut initial_session = CaptureSession::new(max_entries);
    if let Some(path) = mock_file {
        if let Ok(raw) = std::fs::read_to_string(&path) {
            if let Ok(rules) = serde_json::from_str::<Vec<MockRule>>(&raw) {
                for rule in rules {
                    initial_session.add_mock_rule(rule);
                }
            }
        }
    }

    let session = Arc::new(Mutex::new(initial_session));
    let bind_addr = format!("{bind_host}:{port}");
    let listener = match TcpListener::bind(&bind_addr) {
        Ok(l) => l,
        Err(err) => {
            eprintln!("oneboard-capture failed to bind {bind_addr}: {err}");
            std::process::exit(1);
        }
    };
    let _ = listener.set_nonblocking(true);

    // 向宿主（macOS CaptureRuntime / Windows）发出结构化 ready 信号，避免启动超时误杀
    emit_stdout_event(&serde_json::json!({
        "event": "ready",
        "listen": bind_addr,
        "engine": "oneboard-capture",
        "maxEntries": max_entries
    }));
    eprintln!(
        "oneboard-capture listening on {bind_addr} (bounded_ring={max_entries}, python=none)"
    );

    while running.load(Ordering::Relaxed) {
        match listener.accept() {
            Ok((stream, _)) => {
                let _ = stream.set_nonblocking(false);
                let session_ref = Arc::clone(&session);
                thread::spawn(move || handle_client(stream, session_ref));
            }
            Err(err) if err.kind() == std::io::ErrorKind::WouldBlock => {
                thread::sleep(Duration::from_millis(25));
            }
            Err(_) => {
                thread::sleep(Duration::from_millis(25));
            }
        }
    }
}

fn emit_stdout_event(value: &serde_json::Value) {
    if let Ok(line) = serde_json::to_string(value) {
        let mut out = std::io::stdout().lock();
        let _ = writeln!(out, "{line}");
        let _ = out.flush();
    }
}

fn parse_http_status_code(response_bytes: &[u8]) -> u16 {
    let first_line_end = response_bytes
        .iter()
        .position(|&b| b == b'\n')
        .unwrap_or(response_bytes.len());
    let first_line = String::from_utf8_lossy(&response_bytes[..first_line_end]);
    first_line
        .split_whitespace()
        .nth(1)
        .and_then(|s| s.parse::<u16>().ok())
        .unwrap_or(200)
}

fn handle_client(mut client: TcpStream, session: Arc<Mutex<CaptureSession>>) {
    let started = Instant::now();
    let _ = client.set_read_timeout(Some(Duration::from_secs(10)));
    let mut reader = BufReader::new(match client.try_clone() {
        Ok(s) => s,
        Err(_) => return,
    });

    let mut request_line = String::new();
    if reader.read_line(&mut request_line).unwrap_or(0) == 0 {
        return;
    }

    let Some((method, target, version)) = parse_http_request_line(&request_line) else {
        return;
    };

    let mut headers: Vec<(String, String)> = Vec::new();
    let mut host_header: Option<String> = None;
    let mut content_length: usize = 0;
    let mut header_buf = String::new();
    loop {
        header_buf.clear();
        match reader.read_line(&mut header_buf) {
            Ok(0) | Err(_) => break,
            Ok(_) if header_buf == "\r\n" || header_buf == "\n" => break,
            Ok(_) => {
                if let Some((k, v)) = header_buf.trim().split_once(':') {
                    let key = k.trim().to_string();
                    let val = v.trim().to_string();
                    if key.eq_ignore_ascii_case("host") {
                        host_header = Some(val.clone());
                    } else if key.eq_ignore_ascii_case("content-length") {
                        content_length = val.parse::<usize>().unwrap_or(0).min(2 * 1024 * 1024);
                    }
                    headers.push((key, val));
                }
            }
        }
    }

    // 读取有界请求体（上限 2 MB，防止无界内存）
    let mut req_body = Vec::new();
    if content_length > 0 {
        req_body.resize(content_length, 0);
        if reader.read_exact(&mut req_body).is_err() {
            req_body.clear();
        }
    }
    let req_body_preview: String = String::from_utf8_lossy(&req_body).chars().take(1024).collect();

    // 1. 优先命中 Mock 规则，直接返回本地构造响应并记录到有界环形缓冲
    let matched_mock = session
        .lock()
        .ok()
        .and_then(|s| s.match_mock(&method, &target).cloned());
    if let Some(mock) = matched_mock {
        let resp = format!(
            "HTTP/1.1 {} OK\r\nContent-Type: {}\r\nContent-Length: {}\r\nX-OneBoard-Mock: true\r\nConnection: close\r\n\r\n{}",
            mock.status_code,
            mock.content_type,
            mock.body.len(),
            mock.body
        );
        let _ = client.write_all(resp.as_bytes());
        record_and_emit(
            &session,
            CapturedEntry {
                id: 0,
                method,
                url: target,
                status_code: mock.status_code,
                request_headers: headers,
                response_headers: vec![("Content-Type".into(), mock.content_type)],
                request_body_preview: req_body_preview,
                response_body_preview: mock.body.clone(),
                response_bytes: mock.body.len(),
                duration_ms: started.elapsed().as_millis() as u64,
                mocked: true,
            },
        );
        return;
    }

    // 2. HTTPS CONNECT 隧道转发
    if method.eq_ignore_ascii_case("CONNECT") {
        if let Ok(mut upstream) = TcpStream::connect(&target) {
            let _ = client.write_all(b"HTTP/1.1 200 Connection Established\r\n\r\n");
            let _ = client.flush();
            if let (Ok(mut c_read), Ok(mut u_write)) = (client.try_clone(), upstream.try_clone()) {
                let t1 = thread::spawn(move || {
                    let _ = std::io::copy(&mut c_read, &mut u_write);
                });
                let _ = std::io::copy(&mut upstream, &mut client);
                let _ = t1.join();
            }
            record_and_emit(
                &session,
                CapturedEntry {
                    id: 0,
                    method,
                    url: target,
                    status_code: 200,
                    request_headers: headers,
                    response_headers: Vec::new(),
                    request_body_preview: String::new(),
                    response_body_preview: String::new(),
                    response_bytes: 0,
                    duration_ms: started.elapsed().as_millis() as u64,
                    mocked: false,
                },
            );
        } else {
            let _ = client.write_all(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n");
        }
        return;
    }

    // 3. 普通 HTTP 明文代理转发（含请求体透传与真实状态码解析）
    let upstream_host = extract_upstream_host(&target, host_header.as_deref());
    if let Some((addr, path)) = upstream_host {
        if let Ok(mut upstream) = TcpStream::connect(&addr) {
            let _ = upstream.set_read_timeout(Some(Duration::from_secs(10)));
            let mut outbound = format!("{method} {path} {version}\r\n");
            for (k, v) in &headers {
                if !k.eq_ignore_ascii_case("proxy-connection") {
                    outbound.push_str(&format!("{k}: {v}\r\n"));
                }
            }
            outbound.push_str("Connection: close\r\n\r\n");
            let write_ok = upstream.write_all(outbound.as_bytes()).is_ok()
                && (req_body.is_empty() || upstream.write_all(&req_body).is_ok());
            if write_ok {
                let mut buf = Vec::new();
                let _ = upstream.take(256 * 1024).read_to_end(&mut buf);
                let _ = client.write_all(&buf);
                let status_code = parse_http_status_code(&buf);
                record_and_emit(
                    &session,
                    CapturedEntry {
                        id: 0,
                        method,
                        url: target,
                        status_code,
                        request_headers: headers,
                        response_headers: Vec::new(),
                        request_body_preview: req_body_preview,
                        response_body_preview: String::from_utf8_lossy(&buf)
                            .chars()
                            .take(1024)
                            .collect(),
                        response_bytes: buf.len(),
                        duration_ms: started.elapsed().as_millis() as u64,
                        mocked: false,
                    },
                );
                return;
            }
        }
    }

    let _ = client.write_all(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n");
}

fn record_and_emit(session: &Arc<Mutex<CaptureSession>>, entry: CapturedEntry) {
    let summary = serde_json::json!({
        "event": "entry",
        "method": entry.method,
        "url": entry.url,
        "statusCode": entry.status_code,
        "responseBytes": entry.response_bytes,
        "durationMs": entry.duration_ms,
        "mocked": entry.mocked
    });
    if let Ok(mut s) = session.lock() {
        s.record(entry);
    }
    emit_stdout_event(&summary);
}

fn extract_upstream_host(target: &str, host_header: Option<&str>) -> Option<(String, String)> {
    if let Some(rest) = target.strip_prefix("http://") {
        let (host_port, path) = match rest.find('/') {
            Some(idx) => (&rest[..idx], &rest[idx..]),
            None => (rest, "/"),
        };
        let addr = if host_port.contains(':') {
            host_port.to_string()
        } else {
            format!("{host_port}:80")
        };
        return Some((addr, path.to_string()));
    }

    let host = host_header?;
    let addr = if host.contains(':') {
        host.to_string()
    } else {
        format!("{host}:80")
    };
    Some((addr, target.to_string()))
}

fn spawn_stdin_command_listener(running: Arc<AtomicBool>) {
    thread::spawn(move || {
        let stdin = std::io::stdin();
        let mut line = String::new();
        loop {
            line.clear();
            match stdin.read_line(&mut line) {
                Ok(0) => {
                    // 仅当由父进程管道托管且管道断开时，退出循环
                    break;
                }
                Ok(_) => {
                    if let Ok(cmd) = serde_json::from_str::<serde_json::Value>(&line) {
                        if cmd.get("action").and_then(|v| v.as_str()) == Some("stop") {
                            running.store(false, Ordering::Relaxed);
                            break;
                        }
                    }
                }
                Err(_) => break,
            }
        }
    });
}

fn spawn_parent_watchdog(parent_pid: u32, running: Arc<AtomicBool>) {
    thread::spawn(move || {
        while running.load(Ordering::Relaxed) {
            thread::sleep(Duration::from_secs(2));
            if !is_process_alive(parent_pid) {
                running.store(false, Ordering::Relaxed);
                std::process::exit(0);
            }
        }
    });
}

#[cfg(unix)]
fn is_process_alive(pid: u32) -> bool {
    std::process::Command::new("kill")
        .args(["-0", &pid.to_string()])
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

#[cfg(windows)]
fn is_process_alive(_pid: u32) -> bool {
    // Windows 端由宿主 Job Object / ResourceManager.EngineProcessManager 托管，避免每 2s 拉起 tasklist.exe 造成抖动
    true
}

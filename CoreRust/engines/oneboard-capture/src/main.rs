mod mitm;

use mitm::MitmAuthority;
use oneboard_capture::{
    parse_http_request_line, parse_http_response, CaptureSession, CapturedEntry, MockRule,
    DEFAULT_MAX_CAPTURED_ENTRIES, MAX_CAPTURED_BODY_BYTES,
};
use rustls::pki_types::ServerName;
use rustls::{ClientConnection, ServerConnection, StreamOwned};
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const MAX_REQUEST_BODY_BYTES: usize = 2 * 1024 * 1024;

struct ParsedHttpRequest {
    method: String,
    target: String,
    version: String,
    headers: Vec<(String, String)>,
    host_header: Option<String>,
    body: Vec<u8>,
}

struct FlowEmitPayload {
    entry: CapturedEntry,
    request_body: Vec<u8>,
    response_body: Vec<u8>,
    request_bytes: usize,
    protocol: String,
    error: String,
}

fn main() {
    let mut bind_host = String::from("127.0.0.1");
    let mut port: u16 = 18888;
    let mut parent_pid: Option<u32> = None;
    let mut max_entries = DEFAULT_MAX_CAPTURED_ENTRIES;
    let mut mock_file: Option<PathBuf> = None;
    let mut mitm_ca_cert: Option<PathBuf> = None;
    let mut mitm_ca_key: Option<PathBuf> = None;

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
            "--mitm-ca-cert" => {
                mitm_ca_cert = args.next().map(PathBuf::from);
            }
            "--mitm-ca-key" => {
                mitm_ca_key = args.next().map(PathBuf::from);
            }
            "--version" => {
                println!("oneboard-capture {}", env!("CARGO_PKG_VERSION"));
                return;
            }
            _ => {}
        }
    }

    let mitm_authority: Arc<Mutex<Option<Arc<MitmAuthority>>>> = Arc::new(Mutex::new(None));
    if let (Some(cert_path), Some(key_path)) = (mitm_ca_cert, mitm_ca_key) {
        if let (Ok(cert_pem), Ok(key_pem)) = (
            std::fs::read_to_string(&cert_path),
            std::fs::read_to_string(&key_path),
        ) {
            match MitmAuthority::from_pem(&cert_pem, &key_pem) {
                Ok(auth) => {
                    if let Ok(mut guard) = mitm_authority.lock() {
                        *guard = Some(Arc::new(auth));
                    }
                }
                Err(err) => {
                    emit_stdout_event(&serde_json::json!({
                        "event": "error",
                        "message": format!("MITM CA load failed: {err}")
                    }));
                }
            }
        }
    }

    let running = Arc::new(AtomicBool::new(true));
    if let Some(pid) = parent_pid {
        spawn_parent_watchdog(pid, Arc::clone(&running));
    }
    spawn_stdin_command_listener(Arc::clone(&running), Arc::clone(&mitm_authority));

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
                let mitm_ref = Arc::clone(&mitm_authority);
                thread::spawn(move || handle_client(stream, session_ref, mitm_ref));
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

fn now_unix_seconds() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}

fn read_http_request<R: Read>(reader: &mut BufReader<R>) -> Option<ParsedHttpRequest> {
    let mut request_line = String::new();
    if reader.read_line(&mut request_line).unwrap_or(0) == 0 {
        return None;
    }

    let (method, target, version) = parse_http_request_line(&request_line)?;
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
                        content_length = val.parse::<usize>().unwrap_or(0).min(MAX_REQUEST_BODY_BYTES);
                    }
                    headers.push((key, val));
                }
            }
        }
    }

    let mut body = Vec::new();
    if content_length > 0 {
        body.resize(content_length, 0);
        if reader.read_exact(&mut body).is_err() {
            body.clear();
        }
    }

    Some(ParsedHttpRequest {
        method,
        target,
        version,
        headers,
        host_header,
        body,
    })
}

fn build_outbound_request_bytes(req: &ParsedHttpRequest, path: &str) -> Vec<u8> {
    let mut outbound = format!("{} {} {}\r\n", req.method, path, req.version).into_bytes();
    for (k, v) in &req.headers {
        if !k.eq_ignore_ascii_case("proxy-connection") && !k.eq_ignore_ascii_case("connection") {
            outbound.extend_from_slice(format!("{k}: {v}\r\n").as_bytes());
        }
    }
    outbound.extend_from_slice(b"Connection: close\r\n\r\n");
    outbound.extend_from_slice(&req.body);
    outbound
}

fn handle_client(
    mut client: TcpStream,
    session: Arc<Mutex<CaptureSession>>,
    mitm_authority: Arc<Mutex<Option<Arc<MitmAuthority>>>>,
) {
    let started = Instant::now();
    let _ = client.set_read_timeout(Some(Duration::from_secs(10)));
    let mut reader = BufReader::new(match client.try_clone() {
        Ok(s) => s,
        Err(_) => return,
    });

    let Some(req) = read_http_request(&mut reader) else {
        return;
    };

    // 1. HTTPS CONNECT（启用 MITM 时进行 TLS 终结与明文 HTTP 解析，否则透明隧道转发）
    if req.method.eq_ignore_ascii_case("CONNECT") {
        let authority = mitm_authority.lock().ok().and_then(|g| g.clone());
        if let Some(auth) = authority {
            handle_https_mitm(client, &req.target, session, auth);
            return;
        }

        if let Ok(mut upstream) = TcpStream::connect(&req.target) {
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
                FlowEmitPayload {
                    entry: CapturedEntry {
                        id: 0,
                        method: req.method,
                        url: format!("https://{}", req.target),
                        status_code: 200,
                        request_headers: req.headers,
                        response_headers: Vec::new(),
                        request_body_preview: String::new(),
                        response_body_preview: String::new(),
                        response_bytes: 0,
                        duration_ms: started.elapsed().as_millis() as u64,
                        mocked: false,
                    },
                    request_body: Vec::new(),
                    response_body: Vec::new(),
                    request_bytes: 0,
                    protocol: "HTTPS-Tunnel".into(),
                    error: String::new(),
                },
            );
        } else {
            let _ = client.write_all(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n");
        }
        return;
    }

    // 2. 优先命中 Mock 规则，直接返回本地构造响应并记录到有界环形缓冲
    if try_serve_mock(&mut client, &session, &req, &req.target, started) {
        return;
    }

    // 3. 普通 HTTP 明文代理转发（含请求体透传与响应头/体拆分）
    let upstream_host = extract_upstream_host(&req.target, req.host_header.as_deref());
    if let Some((addr, path)) = upstream_host {
        if let Ok(mut upstream) = TcpStream::connect(&addr) {
            let _ = upstream.set_read_timeout(Some(Duration::from_secs(10)));
            let outbound = build_outbound_request_bytes(&req, &path);
            if upstream.write_all(&outbound).is_ok() {
                let mut raw_resp = Vec::new();
                let _ = upstream.take(MAX_CAPTURED_BODY_BYTES as u64 + 64 * 1024).read_to_end(&mut raw_resp);
                let _ = client.write_all(&raw_resp);
                let (status_code, resp_headers, resp_body) = parse_http_response(&raw_resp);
                let req_len = req.body.len();
                let resp_len = resp_body.len();
                let req_preview: String = String::from_utf8_lossy(&req.body).chars().take(1024).collect();
                let resp_preview: String = String::from_utf8_lossy(resp_body).chars().take(1024).collect();
                record_and_emit(
                    &session,
                    FlowEmitPayload {
                        entry: CapturedEntry {
                            id: 0,
                            method: req.method,
                            url: req.target,
                            status_code,
                            request_headers: req.headers,
                            response_headers: resp_headers,
                            request_body_preview: req_preview,
                            response_body_preview: resp_preview,
                            response_bytes: resp_len,
                            duration_ms: started.elapsed().as_millis() as u64,
                            mocked: false,
                        },
                        request_body: req.body,
                        response_body: resp_body.to_vec(),
                        request_bytes: req_len,
                        protocol: req.version,
                        error: String::new(),
                    },
                );
                return;
            }
        }
    }

    let _ = client.write_all(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n");
}

fn try_serve_mock<W: Write>(
    client: &mut W,
    session: &Arc<Mutex<CaptureSession>>,
    req: &ParsedHttpRequest,
    full_url: &str,
    started: Instant,
) -> bool {
    let matched_mock = session
        .lock()
        .ok()
        .and_then(|s| s.match_mock(&req.method, full_url).cloned());
    let Some(mock) = matched_mock else {
        return false;
    };

    let resp = format!(
        "HTTP/1.1 {} OK\r\nContent-Type: {}\r\nContent-Length: {}\r\nX-OneBoard-Mock: true\r\nConnection: close\r\n\r\n{}",
        mock.status_code,
        mock.content_type,
        mock.body.len(),
        mock.body
    );
    let _ = client.write_all(resp.as_bytes());
    let _ = client.flush();

    let req_len = req.body.len();
    let req_preview: String = String::from_utf8_lossy(&req.body).chars().take(1024).collect();
    let resp_bytes = mock.body.as_bytes().to_vec();
    record_and_emit(
        session,
        FlowEmitPayload {
            entry: CapturedEntry {
                id: 0,
                method: req.method.clone(),
                url: full_url.to_string(),
                status_code: mock.status_code,
                request_headers: req.headers.clone(),
                response_headers: vec![
                    ("Content-Type".into(), mock.content_type),
                    ("X-OneBoard-Mock".into(), "true".into()),
                ],
                request_body_preview: req_preview,
                response_body_preview: mock.body.clone(),
                response_bytes: resp_bytes.len(),
                duration_ms: started.elapsed().as_millis() as u64,
                mocked: true,
            },
            request_body: req.body.clone(),
            response_body: resp_bytes,
            request_bytes: req_len,
            protocol: req.version.clone(),
            error: String::new(),
        },
    );
    true
}

fn handle_https_mitm(
    mut client: TcpStream,
    target: &str,
    session: Arc<Mutex<CaptureSession>>,
    authority: Arc<MitmAuthority>,
) {
    let (host, port_str) = target.rsplit_once(':').unwrap_or((target, "443"));
    let server_cfg = match authority.server_config_for_host(host) {
        Ok(cfg) => cfg,
        Err(_) => {
            let _ = client.write_all(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n");
            return;
        }
    };

    if client
        .write_all(b"HTTP/1.1 200 Connection Established\r\n\r\n")
        .is_err()
        || client.flush().is_err()
    {
        return;
    }

    let Ok(server_conn) = ServerConnection::new(server_cfg) else {
        return;
    };
    let mut tls_client = StreamOwned::new(server_conn, client);
    let mut tls_reader = BufReader::new(&mut tls_client);
    let started = Instant::now();
    let Some(req) = read_http_request(&mut tls_reader) else {
        return;
    };
    let tls_client = tls_reader.into_inner();

    let authority_host = req.host_header.as_deref().unwrap_or(host);
    let full_url = if req.target.starts_with("http://") || req.target.starts_with("https://") {
        req.target.clone()
    } else if port_str == "443" {
        format!("https://{authority_host}{}", req.target)
    } else {
        format!("https://{authority_host}:{port_str}{}", req.target)
    };

    if try_serve_mock(tls_client, &session, &req, &full_url, started) {
        return;
    }

    let upstream_addr = format!("{host}:{port_str}");
    let Ok(upstream_tcp) = TcpStream::connect(&upstream_addr) else {
        let _ = tls_client.write_all(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n");
        return;
    };
    let _ = upstream_tcp.set_read_timeout(Some(Duration::from_secs(10)));

    let Ok(server_name) = ServerName::try_from(host.to_string()) else {
        let _ = tls_client.write_all(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n");
        return;
    };
    let Ok(client_conn) = ClientConnection::new(authority.upstream_client_config(), server_name)
    else {
        return;
    };
    let mut tls_upstream = StreamOwned::new(client_conn, upstream_tcp);

    let outbound = build_outbound_request_bytes(&req, &req.target);
    if tls_upstream.write_all(&outbound).is_err() || tls_upstream.flush().is_err() {
        let _ = tls_client.write_all(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n");
        return;
    }

    let mut raw_resp = Vec::new();
    let _ = tls_upstream
        .take(MAX_CAPTURED_BODY_BYTES as u64 + 64 * 1024)
        .read_to_end(&mut raw_resp);
    let _ = tls_client.write_all(&raw_resp);
    let _ = tls_client.flush();

    let (status_code, resp_headers, resp_body) = parse_http_response(&raw_resp);
    let req_len = req.body.len();
    let resp_len = resp_body.len();
    let req_preview: String = String::from_utf8_lossy(&req.body).chars().take(1024).collect();
    let resp_preview: String = String::from_utf8_lossy(resp_body).chars().take(1024).collect();

    record_and_emit(
        &session,
        FlowEmitPayload {
            entry: CapturedEntry {
                id: 0,
                method: req.method,
                url: full_url,
                status_code,
                request_headers: req.headers,
                response_headers: resp_headers,
                request_body_preview: req_preview,
                response_body_preview: resp_preview,
                response_bytes: resp_len,
                duration_ms: started.elapsed().as_millis() as u64,
                mocked: false,
            },
            request_body: req.body,
            response_body: resp_body.to_vec(),
            request_bytes: req_len,
            protocol: req.version,
            error: String::new(),
        },
    );
}

fn record_and_emit(session: &Arc<Mutex<CaptureSession>>, mut payload: FlowEmitPayload) {
    let assigned_id = if let Ok(mut s) = session.lock() {
        s.record(payload.entry.clone())
    } else {
        0
    };
    payload.entry.id = assigned_id;

    let envelope = payload.entry.to_capture_flow_envelope(
        now_unix_seconds(),
        &payload.request_body,
        &payload.response_body,
        payload.request_bytes,
        &payload.protocol,
        &payload.error,
    );
    emit_stdout_event(&envelope);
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

fn spawn_stdin_command_listener(
    running: Arc<AtomicBool>,
    mitm_authority: Arc<Mutex<Option<Arc<MitmAuthority>>>>,
) {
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
                        match cmd.get("action").and_then(|v| v.as_str()) {
                            Some("stop") => {
                                running.store(false, Ordering::Relaxed);
                                break;
                            }
                            Some("loadMitmCa") => {
                                let cert_pem =
                                    cmd.get("certPem").and_then(|v| v.as_str()).unwrap_or("");
                                let key_pem =
                                    cmd.get("keyPem").and_then(|v| v.as_str()).unwrap_or("");
                                match MitmAuthority::from_pem(cert_pem, key_pem) {
                                    Ok(auth) => {
                                        if let Ok(mut guard) = mitm_authority.lock() {
                                            *guard = Some(Arc::new(auth));
                                        }
                                        emit_stdout_event(&serde_json::json!({
                                            "event": "mitmReady"
                                        }));
                                    }
                                    Err(err) => {
                                        emit_stdout_event(&serde_json::json!({
                                            "event": "error",
                                            "message": format!("loadMitmCa failed: {err}")
                                        }));
                                    }
                                }
                            }
                            _ => {}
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

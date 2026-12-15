//! `oneboard-capture` HTTPS MITM TLS 终结与动态证书签发模块：
//! - 仅在宿主显式传入 CA 证书与私钥（通过匿名 stdin 管道或受保护路径）时启用；
//! - 叶子证书 `ServerConfig` 采用严格有界 FIFO 缓存（上限 `MAX_MITM_CERT_CACHE = 128`），杜绝无界内存增长。

use rcgen::{Certificate, CertificateParams, DnType, KeyPair, SanType};
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use rustls::{ClientConfig, RootCertStore, ServerConfig};
use std::collections::{HashMap, VecDeque};
use std::net::IpAddr;
use std::sync::{Arc, Mutex};

pub const MAX_MITM_CERT_CACHE: usize = 128;

pub struct MitmAuthority {
    ca_cert: Certificate,
    ca_cert_der: CertificateDer<'static>,
    ca_key: KeyPair,
    upstream_client_config: Arc<ClientConfig>,
    leaf_cache: Mutex<LeafCertCache>,
}

struct LeafCertCache {
    order: VecDeque<String>,
    configs: HashMap<String, Arc<ServerConfig>>,
}

impl LeafCertCache {
    fn new() -> Self {
        Self {
            order: VecDeque::with_capacity(MAX_MITM_CERT_CACHE),
            configs: HashMap::with_capacity(MAX_MITM_CERT_CACHE),
        }
    }

    fn get(&self, host: &str) -> Option<Arc<ServerConfig>> {
        self.configs.get(host).cloned()
    }

    fn insert(&mut self, host: String, config: Arc<ServerConfig>) {
        if self.configs.contains_key(&host) {
            self.configs.insert(host, config);
            return;
        }
        while self.order.len() >= MAX_MITM_CERT_CACHE {
            if let Some(evicted) = self.order.pop_front() {
                self.configs.remove(&evicted);
            }
        }
        self.order.push_back(host.clone());
        self.configs.insert(host, config);
    }
}

#[allow(deprecated)]
fn ring_provider() -> Arc<rustls::crypto::CryptoProvider> {
    Arc::new(rustls::crypto::ring::default_provider())
}

fn ensure_crypto_provider() {
    #[allow(deprecated)]
    let _ = rustls::crypto::ring::default_provider().install_default();
}

impl MitmAuthority {
    /// 从 PEM 编码的根 CA 证书与私钥构建 MITM 签发器（私钥仅驻留内存，不落盘）。
    pub fn from_pem(cert_pem: &str, key_pem: &str) -> Result<Self, String> {
        ensure_crypto_provider();

        let ca_key = KeyPair::from_pem(key_pem).map_err(|e| format!("Invalid CA key PEM: {e}"))?;
        let ca_params = CertificateParams::from_ca_cert_pem(cert_pem)
            .map_err(|e| format!("Invalid CA cert PEM: {e}"))?;
        let ca_cert = ca_params
            .self_signed(&ca_key)
            .map_err(|e| format!("Failed to reconstruct CA cert: {e}"))?;

        let mut reader = std::io::Cursor::new(cert_pem.as_bytes());
        let ca_cert_der = rustls_pemfile::certs(&mut reader)
            .next()
            .transpose()
            .map_err(|e| format!("Failed to decode CA cert DER: {e}"))?
            .ok_or_else(|| "No CERTIFICATE block found in CA PEM".to_string())?;

        let mut root_store = RootCertStore::empty();
        root_store.extend(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
        let upstream_client_config = Arc::new(
            ClientConfig::builder_with_provider(ring_provider())
                .with_safe_default_protocol_versions()
                .map_err(|e| format!("Failed to configure TLS versions: {e}"))?
                .with_root_certificates(root_store)
                .with_no_client_auth(),
        );

        Ok(Self {
            ca_cert,
            ca_cert_der,
            ca_key,
            upstream_client_config,
            leaf_cache: Mutex::new(LeafCertCache::new()),
        })
    }

    pub fn upstream_client_config(&self) -> Arc<ClientConfig> {
        Arc::clone(&self.upstream_client_config)
    }

    /// 为目标主机（域名或 IP）动态签发并缓存叶子证书对应的 `rustls::ServerConfig`。
    pub fn server_config_for_host(&self, host: &str) -> Result<Arc<ServerConfig>, String> {
        let normalized = host.trim().to_ascii_lowercase();
        if normalized.is_empty() {
            return Err("Empty MITM target host".into());
        }

        if let Ok(cache) = self.leaf_cache.lock() {
            if let Some(hit) = cache.get(&normalized) {
                return Ok(hit);
            }
        }

        let mut params = CertificateParams::default();
        params
            .distinguished_name
            .push(DnType::CommonName, normalized.clone());
        if let Ok(ip) = normalized.parse::<IpAddr>() {
            params.subject_alt_names.push(SanType::IpAddress(ip));
        } else {
            let dns_name = normalized
                .as_str()
                .try_into()
                .map_err(|e| format!("Invalid DNS SAN {normalized}: {e}"))?;
            params.subject_alt_names.push(SanType::DnsName(dns_name));
        }

        let leaf_key =
            KeyPair::generate().map_err(|e| format!("Failed to generate leaf key: {e}"))?;
        let leaf_cert = params
            .signed_by(&leaf_key, &self.ca_cert, &self.ca_key)
            .map_err(|e| format!("Failed to sign leaf cert for {normalized}: {e}"))?;

        let cert_chain = vec![leaf_cert.der().clone(), self.ca_cert_der.clone()];
        let key_der = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(leaf_key.serialize_der()));
        let server_config = Arc::new(
            ServerConfig::builder_with_provider(ring_provider())
                .with_safe_default_protocol_versions()
                .map_err(|e| format!("Failed to configure server TLS versions: {e}"))?
                .with_no_client_auth()
                .with_single_cert(cert_chain, key_der)
                .map_err(|e| format!("Failed to build ServerConfig: {e}"))?,
        );

        if let Ok(mut cache) = self.leaf_cache.lock() {
            cache.insert(normalized, Arc::clone(&server_config));
        }

        Ok(server_config)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use rcgen::{BasicConstraints, IsCa};
    use rustls::pki_types::ServerName;
    use rustls::{ClientConnection, ServerConnection};
    use std::io::{Read, Write};

    fn create_test_ca_pem() -> (String, String) {
        let mut params = CertificateParams::default();
        params.is_ca = IsCa::Ca(BasicConstraints::Unconstrained);
        params
            .distinguished_name
            .push(DnType::CommonName, "OneBoard Test MITM CA");
        let key = KeyPair::generate().unwrap();
        let cert = params.self_signed(&key).unwrap();
        (cert.pem(), key.serialize_pem())
    }

    #[test]
    fn issues_leaf_certs_for_domain_and_ip_and_bounds_cache() {
        let (cert_pem, key_pem) = create_test_ca_pem();
        let authority = MitmAuthority::from_pem(&cert_pem, &key_pem).unwrap();

        let cfg_domain = authority.server_config_for_host("api.example.com").unwrap();
        let cfg_cached = authority.server_config_for_host("API.EXAMPLE.COM").unwrap();
        assert!(Arc::ptr_eq(&cfg_domain, &cfg_cached));

        assert!(authority.server_config_for_host("127.0.0.1").is_ok());

        for i in 0..(MAX_MITM_CERT_CACHE + 20) {
            authority
                .server_config_for_host(&format!("host-{i}.example.test"))
                .unwrap();
        }
        let cache = authority.leaf_cache.lock().unwrap();
        assert!(cache.configs.len() <= MAX_MITM_CERT_CACHE);
    }

    #[test]
    fn tls_handshake_roundtrip_with_issued_leaf() {
        let (cert_pem, key_pem) = create_test_ca_pem();
        let authority = MitmAuthority::from_pem(&cert_pem, &key_pem).unwrap();
        let server_cfg = authority.server_config_for_host("local.oneboard.test").unwrap();

        let mut reader = std::io::Cursor::new(cert_pem.as_bytes());
        let ca_der = rustls_pemfile::certs(&mut reader).next().unwrap().unwrap();
        let mut roots = RootCertStore::empty();
        roots.add(ca_der).unwrap();
        let client_cfg = Arc::new(
            ClientConfig::builder_with_provider(ring_provider())
                .with_safe_default_protocol_versions()
                .unwrap()
                .with_root_certificates(roots)
                .with_no_client_auth(),
        );

        let mut server = ServerConnection::new(server_cfg).unwrap();
        let server_name: ServerName<'static> = "local.oneboard.test".try_into().unwrap();
        let mut client = ClientConnection::new(client_cfg, server_name).unwrap();

        let mut buf = Vec::new();
        for _ in 0..8 {
            if !server.is_handshaking() && !client.is_handshaking() {
                break;
            }
            buf.clear();
            let _ = client.write_tls(&mut buf);
            if !buf.is_empty() {
                server.read_tls(&mut std::io::Cursor::new(&buf)).unwrap();
                server.process_new_packets().unwrap();
            }
            buf.clear();
            let _ = server.write_tls(&mut buf);
            if !buf.is_empty() {
                client.read_tls(&mut std::io::Cursor::new(&buf)).unwrap();
                client.process_new_packets().unwrap();
            }
        }

        assert!(!server.is_handshaking());
        assert!(!client.is_handshaking());

        client.writer().write_all(b"ping").unwrap();
        buf.clear();
        client.write_tls(&mut buf).unwrap();
        server.read_tls(&mut std::io::Cursor::new(&buf)).unwrap();
        server.process_new_packets().unwrap();
        let mut received = [0u8; 4];
        server.reader().read_exact(&mut received).unwrap();
        assert_eq!(&received, b"ping");
    }
}

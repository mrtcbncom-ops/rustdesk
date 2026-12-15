use hbb_common::{lazy_static, log};
use serde_derive::Deserialize;
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpStream};
use std::sync::Mutex;
use std::time::{Duration, Instant};

const POLICY_HOST: &str = "91.98.206.2";
const POLICY_PORT: u16 = 21120;
const POLICY_PATH: &str = "/api/policy";
const POLICY_FALLBACK_HTTPS_URL: &str = "https://metsimpro.com/metdesk/api/policy";
const CACHE_TTL: Duration = Duration::from_secs(10);

#[derive(Debug, Clone, Default, Deserialize)]
pub struct MetDeskPolicy {
    #[serde(default)]
    pub min_version: String,
    #[serde(default)]
    pub latest_version: String,
    #[serde(default)]
    pub download_windows: String,
    #[serde(default)]
    pub download_macos: String,
    #[serde(default)]
    pub feature_allowed_ids: Vec<String>,
    #[serde(default)]
    pub master_ids: Vec<String>,
}

lazy_static::lazy_static! {
    static ref POLICY_CACHE: Mutex<Option<(Instant, MetDeskPolicy)>> = Mutex::new(None);
}

fn clean_id(id: &str) -> String {
    id.split('@')
        .next()
        .unwrap_or(id)
        .chars()
        .filter(|c| !c.is_whitespace())
        .collect()
}

fn fetch_policy_raw_tcp() -> Option<MetDeskPolicy> {
    let addr: SocketAddr = format!("{POLICY_HOST}:{POLICY_PORT}").parse().ok()?;
    let mut stream = TcpStream::connect_timeout(&addr, Duration::from_secs(3)).ok()?;
    let _ = stream.set_read_timeout(Some(Duration::from_secs(3)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(3)));
    let req = format!(
        "GET {POLICY_PATH} HTTP/1.0\r\nHost: {POLICY_HOST}:{POLICY_PORT}\r\nConnection: close\r\nAccept: application/json\r\n\r\n"
    );
    stream.write_all(req.as_bytes()).ok()?;
    let mut buf = Vec::with_capacity(2048);
    let _ = stream.read_to_end(&mut buf);
    let resp = String::from_utf8_lossy(&buf);
    let body = resp.split("\r\n\r\n").nth(1)?.trim();
    // Handle both plain JSON and any proxy-introduced chunked framing cleanly.
    let json_slice = match (body.find('{'), body.rfind('}')) {
        (Some(start), Some(end)) if start <= end => &body[start..=end],
        _ => body,
    };
    match serde_json::from_str::<MetDeskPolicy>(json_slice) {
        Ok(p) => Some(p),
        Err(e) => {
            log::warn!("MetDesk policy parse failed: {e}");
            None
        }
    }
}

fn fetch_policy_https_fallback() -> Option<MetDeskPolicy> {
    // Run reqwest::blocking on a plain OS thread so it never panics if invoked
    // from inside an active Tokio runtime.
    let (tx, rx) = std::sync::mpsc::channel();
    let _ = std::thread::spawn(move || {
        let res = reqwest::blocking::Client::builder()
            .timeout(Duration::from_secs(4))
            .build()
            .ok()
            .and_then(|c| c.get(POLICY_FALLBACK_HTTPS_URL).send().ok())
            .filter(|r| r.status().is_success())
            .and_then(|r| r.json::<MetDeskPolicy>().ok());
        let _ = tx.send(res);
    });
    rx.recv_timeout(Duration::from_secs(5)).ok().flatten()
}

fn fetch_policy_sync() -> Option<MetDeskPolicy> {
    for _ in 0..2 {
        if let Some(p) = fetch_policy_raw_tcp() {
            return Some(p);
        }
    }
    if let Some(p) = fetch_policy_https_fallback() {
        return Some(p);
    }
    log::warn!("MetDesk policy fetch failed on both primary and HTTPS fallback");
    None
}

pub fn get_policy(force_refresh: bool) -> MetDeskPolicy {
    if !force_refresh {
        if let Ok(guard) = POLICY_CACHE.lock() {
            if let Some((ts, ref policy)) = *guard {
                if ts.elapsed() < CACHE_TTL {
                    return policy.clone();
                }
            }
        }
    }
    if let Some(fresh) = fetch_policy_sync() {
        if let Ok(mut guard) = POLICY_CACHE.lock() {
            *guard = Some((Instant::now(), fresh.clone()));
        }
        return fresh;
    }
    if let Ok(guard) = POLICY_CACHE.lock() {
        if let Some((_, ref policy)) = *guard {
            return policy.clone();
        }
    }
    MetDeskPolicy::default()
}

pub fn is_master_id(peer_id: &str) -> bool {
    let target = clean_id(peer_id);
    if target.is_empty() {
        return false;
    }
    let policy = get_policy(false);
    policy
        .master_ids
        .iter()
        .any(|id| clean_id(id) == target)
}

pub fn is_feature_allowed(peer_id: &str) -> bool {
    let target = clean_id(peer_id);
    if target.is_empty() {
        return false;
    }
    let policy = get_policy(false);
    policy
        .master_ids
        .iter()
        .chain(policy.feature_allowed_ids.iter())
        .any(|id| clean_id(id) == target)
}

pub fn is_version_too_old(ver: &str) -> bool {
    let policy = get_policy(false);
    if policy.min_version.trim().is_empty() {
        return false;
    }
    let min_num = hbb_common::get_version_number(&policy.min_version);
    if min_num == 0 {
        return false;
    }
    let cur_num = hbb_common::get_version_number(ver);
    cur_num < min_num
}

pub fn is_local_version_too_old() -> bool {
    is_version_too_old(crate::VERSION)
}

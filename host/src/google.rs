//! Login Google untuk kalender dan YouTube. Izinnya hanya membaca, dan kuncinya dienkripsi
//! Windows (DPAPI).

use crate::{dpapi, http, store::Store, util};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::{
    collections::HashMap,
    io::{Read, Write},
    net::{Ipv4Addr, TcpListener},
    sync::{
        Mutex,
        atomic::{AtomicU32, Ordering},
    },
    time::{Duration, Instant},
};

const LOGIN_WAIT: Duration = Duration::from_secs(300);
pub const LOGIN_AGAIN: &str = "Login Google sudah tidak berlaku. Sambungkan lagi di Pengaturan.";

/// Layanan yang dibuka dengan login ini. Alamatnya diganti alamat lokal saat diuji.
pub struct Service {
    pub name: &'static str,
    pub scope: &'static str,
    pub file: &'static str,
    pub auth: String,
    pub token: String,
}

impl Service {
    pub fn new(name: &'static str, scope: &'static str, file: &'static str) -> Self {
        Self {
            name,
            scope,
            file,
            auth: "https://accounts.google.com/o/oauth2/v2/auth".into(),
            token: "https://oauth2.googleapis.com/token".into(),
        }
    }
}

#[derive(Serialize, Deserialize)]
struct Saved {
    client: String,
    /// `Keys` yang hanya bisa dibuka akun Windows ini.
    sealed: String,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
struct Keys {
    client: String,
    secret: String,
    refresh: String,
}

/// Berkas yang diunduh dari Google Cloud saat membuat OAuth client jenis Desktop.
#[derive(Deserialize)]
struct ClientFile {
    installed: Client,
}

#[derive(Deserialize)]
struct Client {
    client_id: String,
    client_secret: String,
}

pub struct Login {
    pub service: Service,
    keys: Mutex<Option<Keys>>,
    /// Kunci sementara dan kapan habisnya.
    access: Mutex<Option<(String, i64)>>,
    /// Naik tiap kali login dimulai atau dibatalkan, supaya yang lama berhenti menunggu.
    turn: AtomicU32,
}

impl Login {
    pub fn new(service: Service) -> Self {
        Self {
            service,
            keys: Mutex::default(),
            access: Mutex::default(),
            turn: AtomicU32::default(),
        }
    }

    pub fn open(store: &Store, service: Service) -> Self {
        let login = Self::new(service);
        let keys = store.read::<Saved>(login.service.file).and_then(|saved| {
            let raw = dpapi::unprotect(&util::from_hex(&saved.sealed)?)?;
            serde_json::from_slice(&raw).ok()
        });
        *login.keys.lock().unwrap() = keys;
        login
    }

    pub fn connected(&self) -> bool {
        self.keys.lock().unwrap().is_some()
    }

    /// Berkas OAuth client yang sama bisa dipakai layanan Google lain.
    pub fn client_file(&self) -> Option<Vec<u8>> {
        let keys = self.keys.lock().unwrap();
        let keys = keys.as_ref()?;
        let client = serde_json::json!({ "client_id": keys.client, "client_secret": keys.secret });
        serde_json::to_vec(&serde_json::json!({ "installed": client })).ok()
    }

    pub fn log_out(&self, store: &Store) -> Result<(), String> {
        self.turn.fetch_add(1, Ordering::Relaxed);
        *self.keys.lock().unwrap() = None;
        *self.access.lock().unwrap() = None;
        store.remove(self.service.file).map_err(|e| e.to_string())
    }

    /// Membuka halaman izin Google di browser, lalu menunggu jawabannya di alamat lokal.
    pub fn log_in(
        &self,
        store: &Store,
        client: &[u8],
        browse: impl Fn(&str) -> Result<(), String>,
    ) -> Result<(), String> {
        let turn = self.turn.fetch_add(1, Ordering::Relaxed) + 1;
        let file: ClientFile = serde_json::from_slice(client)
            .map_err(|_| "Itu bukan berkas OAuth client jenis Desktop dari Google Cloud.")?;
        let client = file.installed;
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).map_err(|e| e.to_string())?;
        listener.set_nonblocking(true).map_err(|e| e.to_string())?;
        let port = listener.local_addr().map_err(|e| e.to_string())?.port();
        let back = format!("http://127.0.0.1:{port}");
        let state = util::to_hex(&util::random::<16>());
        let verifier = util::to_hex(&util::random::<32>());
        let challenge = util::base64(&util::sha256(verifier.as_bytes()));
        let challenge = challenge.trim_end_matches('=').replace('+', "-").replace('/', "_");
        browse(&format!(
            "{}?{}",
            self.service.auth,
            http::query(&[
                ("client_id", &client.client_id),
                ("redirect_uri", &back),
                ("response_type", "code"),
                ("scope", self.service.scope),
                ("state", &state),
                ("code_challenge", &challenge),
                ("code_challenge_method", "S256"),
                // Tanpa keduanya Google hanya memberi kunci yang habis dalam satu jam.
                ("access_type", "offline"),
                ("prompt", "consent"),
            ])
        ))?;
        let code = self.wait_for_code(&listener, &state, turn)?;
        let reply = http::post_form(
            &self.service.token,
            &[
                ("client_id", &client.client_id),
                ("client_secret", &client.client_secret),
                ("code", &code),
                ("code_verifier", &verifier),
                ("redirect_uri", &back),
                ("grant_type", "authorization_code"),
            ],
        )?;
        let answer = reply.json()?;
        let refresh = answer["refresh_token"].as_str().ok_or_else(|| {
            let why = answer["error_description"].as_str().unwrap_or("tanpa keterangan");
            format!("Google menolak login: {why}")
        })?;
        let keys = Keys {
            client: client.client_id,
            secret: client.client_secret,
            refresh: refresh.into(),
        };
        let raw = serde_json::to_vec(&keys).map_err(|e| e.to_string())?;
        let sealed = dpapi::protect(&raw).ok_or("Windows gagal mengenkripsi kuncinya")?;
        let saved = Saved { client: keys.client.clone(), sealed: util::to_hex(&sealed) };
        store.write(self.service.file, &saved).map_err(|e| e.to_string())?;
        *self.keys.lock().unwrap() = Some(keys);
        *self.access.lock().unwrap() = None;
        Ok(())
    }

    fn wait_for_code(
        &self,
        listener: &TcpListener,
        state: &str,
        turn: u32,
    ) -> Result<String, String> {
        let start = Instant::now();
        while start.elapsed() < LOGIN_WAIT {
            if self.turn.load(Ordering::Relaxed) != turn {
                return Err("Login dibatalkan.".into());
            }
            let Ok((mut stream, _)) = listener.accept() else {
                std::thread::sleep(Duration::from_millis(100));
                continue;
            };
            let _ = stream.set_nonblocking(false);
            let _ = stream.set_read_timeout(Some(Duration::from_secs(3)));
            let mut raw = [0u8; 8192];
            let size = stream.read(&mut raw).unwrap_or(0);
            let text = String::from_utf8_lossy(&raw[..size]);
            let path = text.split_whitespace().nth(1).unwrap_or_default();
            let fields: HashMap<_, _> = path
                .split_once('?')
                .map(|(_, query)| query)
                .unwrap_or_default()
                .split('&')
                .filter_map(|pair| pair.split_once('='))
                .map(|(key, value)| (key, http::decode(value)))
                .collect();
            // Permintaan lain, misalnya ikon tab, tidak membawa penanda yang tadi dikirim.
            if fields.get("state").is_none_or(|s| s != state) {
                let _ = stream.write_all(b"HTTP/1.1 404 X\r\nContent-Length: 0\r\n\r\n");
                continue;
            }
            let code = fields.get("code").cloned();
            let title = match code {
                Some(_) => format!("{} tersambung", self.service.name),
                None => "Izin belum diberikan".into(),
            };
            let page = format!(
                "<!doctype html><html lang=id><meta charset=utf-8><title>{title}</title>\
                 <body style=\"font:17px 'Segoe UI';margin:15vh auto;max-width:32em;padding:0 1em\">\
                 <h1 style=\"font-size:26px\">{title}</h1><p>Tab ini boleh ditutup. \
                 Kembali ke Rusdi Deck.</p>"
            );
            let _ = write!(
                stream,
                "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n\
                 Content-Length: {}\r\nConnection: close\r\n\r\n{page}",
                page.len()
            );
            return code.ok_or("Izin belum diberikan di halaman Google.".into());
        }
        Err("Halaman izin Google tidak dijawab dalam 5 menit.".into())
    }

    pub fn access(&self, now: i64) -> Result<String, String> {
        if let Some((token, until)) = &*self.access.lock().unwrap()
            && now < *until
        {
            return Ok(token.clone());
        }
        let keys = self.keys.lock().unwrap().clone();
        let keys = keys.ok_or_else(|| format!("{} belum disambungkan", self.service.name))?;
        let reply = http::post_form(
            &self.service.token,
            &[
                ("client_id", &keys.client),
                ("client_secret", &keys.secret),
                ("refresh_token", &keys.refresh),
                ("grant_type", "refresh_token"),
            ],
        )?;
        let answer = reply.json()?;
        let Some(token) = answer["access_token"].as_str() else {
            return Err(match answer["error"].as_str() {
                Some("invalid_grant") => LOGIN_AGAIN.into(),
                _ => format!("Google menjawab {}", reply.status),
            });
        };
        let lasts = answer["expires_in"].as_i64().unwrap_or(3600);
        *self.access.lock().unwrap() = Some((token.into(), now + lasts - 60));
        Ok(token.into())
    }

    /// Membaca satu alamat API dengan kunci yang masih berlaku.
    pub fn ask(&self, url: &str, now: i64) -> Result<Value, String> {
        let bearer = format!("Bearer {}", self.access(now)?);
        let reply = http::get(url, &[("Authorization", &bearer)])?;
        match reply.status {
            200 => reply.json(),
            status => Err(self.refused(status)),
        }
    }

    pub fn refused(&self, status: u32) -> String {
        match status {
            401 => {
                *self.access.lock().unwrap() = None;
                LOGIN_AGAIN.into()
            }
            403 => format!(
                "Google menolak. Pastikan API untuk {} sudah dinyalakan.",
                self.service.name
            ),
            status => format!("Google menjawab {status}"),
        }
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;

    /// Login yang sudah tersambung ke server lokal.
    pub fn connected(url: &str, service: Service) -> Login {
        let service = Service { token: format!("{url}/token"), ..service };
        let login = Login::new(service);
        let keys = Keys { client: "a".into(), secret: "b".into(), refresh: "c".into() };
        *login.keys.lock().unwrap() = Some(keys);
        login
    }
}

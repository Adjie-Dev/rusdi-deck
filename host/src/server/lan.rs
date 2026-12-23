use super::screen;
use crate::{
    actions::Origin,
    devices::{self, Device},
    feeds::Screen,
    hub::Hub,
    sounds, tray, util,
};
use axum::{
    Router,
    extract::{
        DefaultBodyLimit, State,
        ws::{Message, WebSocket, WebSocketUpgrade},
    },
    http::StatusCode,
    routing::{get, post},
};
use hyper_util::{
    rt::{TokioIo, TokioTimer},
    service::TowerToHyperService,
};
use serde::Deserialize;
use serde_json::json;
use std::{
    net::Ipv4Addr,
    sync::Arc,
    time::{Duration, Instant},
};
use tokio::{
    net::TcpListener,
    sync::{Semaphore, broadcast::error::RecvError, mpsc::unbounded_channel},
    time::timeout,
};
use tokio_rustls::TlsAcceptor;

const MAX_CONNECTIONS: usize = 16;
const MAX_MESSAGE: usize = 64 * 1024;
const MAX_TAP: usize = 4 * 1024;
/// Tombol yang gagal biasanya langsung ketahuan, jadi kabarnya ditunggu sebentar.
const TROUBLE: Duration = Duration::from_millis(700);
const GREETING: Duration = Duration::from_secs(10);
const PING_EVERY: Duration = Duration::from_secs(10);
const SILENCE: Duration = Duration::from_secs(25);

#[derive(Deserialize)]
#[serde(tag = "t", rename_all = "snake_case")]
enum FromPhone {
    Hello { token: String },
    PairStart { name: String, commit: String },
    PairReveal { nonce: String },
}

/// Satu tekanan dari widget layar utama HP. Tanpa tombol berarti menghentikan semua suara.
#[derive(Deserialize)]
struct Tap {
    token: String,
    tile: Option<String>,
    #[serde(default)]
    kind: String,
}

pub async fn serve(hub: Arc<Hub>) -> std::io::Result<()> {
    serve_on(hub, super::LAN_PORT).await
}

async fn serve_on(hub: Arc<Hub>, port: u16) -> std::io::Result<()> {
    let listener = TcpListener::bind((Ipv4Addr::UNSPECIFIED, port)).await?;
    let acceptor = TlsAcceptor::from(hub.identity.tls.clone());
    let app = Router::new()
        .route("/ws", get(upgrade))
        .route("/tap", post(tap).layer(DefaultBodyLimit::max(MAX_TAP)))
        .with_state(hub);
    let slots = Arc::new(Semaphore::new(MAX_CONNECTIONS));
    loop {
        let (tcp, peer) = match listener.accept().await {
            Ok(accepted) => accepted,
            Err(e) => {
                crate::log!("gagal menerima sambungan: {e}");
                tokio::time::sleep(Duration::from_millis(200)).await;
                continue;
            }
        };
        if !super::is_local(peer.ip()) {
            continue;
        }
        let Ok(slot) = slots.clone().try_acquire_owned() else { continue };
        let (acceptor, app) = (acceptor.clone(), app.clone());
        tokio::spawn(async move {
            let _slot = slot;
            let _ = tcp.set_nodelay(true);
            let Ok(Ok(tls)) = timeout(GREETING, acceptor.accept(tcp)).await else { return };
            let _ = hyper::server::conn::http1::Builder::new()
                .timer(TokioTimer::new())
                .header_read_timeout(GREETING)
                .serve_connection(TokioIo::new(tls), TowerToHyperService::new(app))
                .with_upgrades()
                .await;
        });
    }
}

/// Jawabannya teks kosong, atau alasan tombolnya gagal.
async fn tap(State(hub): State<Arc<Hub>>, body: String) -> (StatusCode, String) {
    let Ok(Tap { token, tile, kind }) = serde_json::from_str(&body) else {
        return (StatusCode::BAD_REQUEST, String::new());
    };
    if hub.devices.lock().unwrap().verify(&token).is_none() {
        return (StatusCode::FORBIDDEN, String::new());
    }
    let Some(tile) = tile else {
        hub.player.stop_all();
        return (StatusCode::OK, String::new());
    };
    if !tile.starts_with(sounds::PREFIX) && hub.deck().tile(&tile).is_none() {
        return (StatusCode::NOT_FOUND, String::new());
    }
    let (phone, mut direct) = unbounded_channel();
    Origin { hub, phone, depth: 0 }.trigger(&tile, &kind);
    let trouble = async {
        while let Some(message) = direct.recv().await {
            if message["t"] == "notice" {
                return message["text"].as_str().unwrap_or_default().to_string();
            }
        }
        String::new()
    };
    (StatusCode::OK, timeout(TROUBLE, trouble).await.unwrap_or_default())
}

async fn upgrade(State(hub): State<Arc<Hub>>, ws: WebSocketUpgrade) -> axum::response::Response {
    ws.max_message_size(MAX_MESSAGE).on_upgrade(move |ws| async move {
        session(ws, hub).await;
    })
}

async fn session(mut ws: WebSocket, hub: Arc<Hub>) {
    let device = match timeout(GREETING, receive(&mut ws)).await {
        Ok(Some(FromPhone::Hello { token })) => {
            let device = hub.devices.lock().unwrap().verify(&token).cloned();
            if device.is_none() {
                let _ = send(&mut ws, json!({ "t": "denied", "why": "token" }).to_string()).await;
            }
            device
        }
        Ok(Some(FromPhone::PairStart { name, commit })) => {
            pair(&mut ws, &hub, &name, &commit).await
        }
        _ => None,
    };
    let Some(Device { id, name, .. }) = device else { return };

    let _presence = hub.phone_joined();
    crate::log!("{name} tersambung");
    let screen = Screen::open(&hub);
    let mut push = hub.subscribe();
    let (phone, mut direct) = unbounded_channel();
    let origin = Origin { hub: hub.clone(), phone, depth: 0 };
    if send(&mut ws, hub.welcome()).await {
        let mut ping = tokio::time::interval(PING_EVERY);
        let mut heard = Instant::now();
        loop {
            tokio::select! {
                message = ws.recv() => {
                    let Some(Ok(message)) = message else { break };
                    heard = Instant::now();
                    if let Message::Text(text) = message
                        && let Ok(message) = serde_json::from_str(&text)
                    {
                        screen::handle(message, &origin, &screen);
                    }
                }
                event = push.recv() => {
                    let text = match event {
                        Ok(text) => text.to_string(),
                        // Tertinggal terlalu jauh: kirim ulang keadaan lengkap.
                        Err(RecvError::Lagged(_)) => hub.welcome(),
                        Err(RecvError::Closed) => break,
                    };
                    // Pemberitahuan pencabutan izin hanya penting untuk HP yang bersangkutan.
                    if text.contains("\"t\":\"removed\"") {
                        if hub.devices.lock().unwrap().list().iter().any(|d| d.id == id) { continue }
                        send(&mut ws, json!({ "t": "denied", "why": "token" }).to_string()).await;
                        break;
                    }
                    if !send(&mut ws, text).await { break }
                }
                Some(message) = direct.recv() => {
                    if !send(&mut ws, message.to_string()).await { break }
                }
                _ = ping.tick() => {
                    if heard.elapsed() > SILENCE || ws.send(Message::Ping(Default::default())).await.is_err() {
                        break;
                    }
                }
            }
        }
    }
    crate::log!("{name} terputus");
}

async fn pair(ws: &mut WebSocket, hub: &Arc<Hub>, name: &str, commit: &str) -> Option<Device> {
    let refused = hub.devices.lock().unwrap().begin_pairing(Instant::now()).err();
    if let Some(why) = refused {
        send(ws, json!({ "t": "denied", "why": why }).to_string()).await;
        return None;
    }
    let guard = PairingGuard { hub, accepted: false };
    let name = devices::clean_name(name);

    let host_nonce = util::random::<16>();
    send(ws, json!({ "t": "pair_nonce", "nonce": util::to_hex(&host_nonce) }).to_string()).await;
    let Ok(Some(FromPhone::PairReveal { nonce })) = timeout(GREETING, receive(ws)).await else {
        return None;
    };
    let nonce = util::from_hex(&nonce).filter(|n| n.len() == 16)?;
    let commit = util::from_hex(commit)?;
    if !util::same_bytes(&util::sha256(&nonce), &commit) {
        return None;
    }

    let code = devices::pairing_code(&hub.identity.fingerprint, &nonce, &host_nonce);
    if !while_connected(ws, tray::ask_pairing(name.clone(), code)).await? {
        send(ws, json!({ "t": "denied", "why": "rejected" }).to_string()).await;
        return None;
    }

    let token = match hub.devices.lock().unwrap().add(&hub.store, &name) {
        Ok(token) => token,
        Err(e) => {
            crate::log!("gagal menyimpan HP baru: {e}");
            return None;
        }
    };
    let mut guard = guard;
    guard.accepted = true;
    let reply =
        json!({ "t": "paired", "token": token, "id": hub.identity.id, "host": hub.host_name });
    let sent = send(ws, reply.to_string()).await;
    hub.refresh_editor();
    hub.devices.lock().unwrap().verify(&token).filter(|_| sent).cloned()
}

/// Menunggu jawaban sambil tetap membaca sambungan, karena HP memutus kalau ping-nya tidak
/// dibalas. `None` berarti HP-nya sudah pergi, jadi jawabannya tidak berlaku lagi.
async fn while_connected<T>(ws: &mut WebSocket, answer: impl Future<Output = T>) -> Option<T> {
    tokio::pin!(answer);
    loop {
        tokio::select! {
            answer = &mut answer => return Some(answer),
            message = ws.recv() => match message {
                Some(Ok(Message::Close(_)) | Err(_)) | None => return None,
                Some(Ok(_)) => {}
            }
        }
    }
}

struct PairingGuard<'a> {
    hub: &'a Hub,
    accepted: bool,
}

impl Drop for PairingGuard<'_> {
    fn drop(&mut self) {
        self.hub.devices.lock().unwrap().end_pairing(self.accepted, Instant::now());
    }
}

async fn receive(ws: &mut WebSocket) -> Option<FromPhone> {
    loop {
        match ws.recv().await? {
            Ok(Message::Text(text)) => return serde_json::from_str(&text).ok(),
            Ok(Message::Ping(_) | Message::Pong(_)) => {}
            _ => return None,
        }
    }
}

async fn send(ws: &mut WebSocket, text: String) -> bool {
    ws.send(Message::Text(text.into())).await.is_ok()
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::{
        io::{AsyncReadExt, AsyncWriteExt},
        net::TcpStream,
        sync::mpsc,
    };

    const PING: [u8; 6] = [0x89, 0x80, 1, 2, 3, 4];
    const PONG: [u8; 2] = [0x8A, 0x00];

    /// Menyambungkan HP tiruan ke `while_connected` dengan jawaban yang tidak pernah datang.
    async fn waiting_phone() -> (TcpStream, mpsc::Receiver<Option<()>>) {
        let (done, result) = mpsc::channel(1);
        let app = Router::new().route(
            "/",
            get(move |ws: WebSocketUpgrade| async move {
                ws.on_upgrade(move |mut ws| async move {
                    let _ = done.send(while_connected(&mut ws, std::future::pending()).await).await;
                })
            }),
        );
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await.unwrap();
        let mut phone = TcpStream::connect(listener.local_addr().unwrap()).await.unwrap();
        tokio::spawn(async move {
            let (tcp, _) = listener.accept().await.unwrap();
            let _ = hyper::server::conn::http1::Builder::new()
                .serve_connection(TokioIo::new(tcp), TowerToHyperService::new(app))
                .with_upgrades()
                .await;
        });
        phone
            .write_all(
                b"GET / HTTP/1.1\r\nHost: pc\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\
                  Sec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n",
            )
            .await
            .unwrap();
        let mut head = Vec::new();
        while !head.ends_with(b"\r\n\r\n") {
            head.push(phone.read_u8().await.unwrap());
        }
        assert!(head.starts_with(b"HTTP/1.1 101"));
        (phone, result)
    }

    #[tokio::test]
    async fn ping_hp_tetap_dibalas_selama_menunggu_izin() {
        let (mut phone, mut result) = waiting_phone().await;
        for _ in 0..3 {
            phone.write_all(&PING).await.unwrap();
            let mut reply = [0; 2];
            timeout(Duration::from_secs(2), phone.read_exact(&mut reply)).await.unwrap().unwrap();
            assert_eq!(reply, PONG);
        }
        assert!(result.try_recv().is_err(), "belum dijawab berarti masih menunggu");
    }

    #[tokio::test]
    async fn menunggu_izin_berhenti_kalau_hp_pergi() {
        let (phone, mut result) = waiting_phone().await;
        drop(phone);
        let answer = timeout(Duration::from_secs(2), result.recv()).await.unwrap();
        assert_eq!(answer, Some(None));
    }

    #[tokio::test]
    async fn widget_layar_utama_menekan_tombol() {
        let store = crate::store::temp_store("tekan");
        let sounds = store.dir().join("suara");
        store.write("settings.json", &json!({ "sounds_dir": sounds })).unwrap();
        let folder = store.dir().to_path_buf();
        let identity = crate::identity::Identity::load(&store).unwrap();
        let hub = Arc::new(Hub::new(store, identity).unwrap());
        let tile = |id: &str, x: u8, steps: serde_json::Value| {
            json!({ "id": id, "kind": "button", "x": x, "y": 0, "w": 1, "h": 1, "props": {},
                "triggers": { "down": steps } })
        };
        let deck = json!({ "profiles": [{ "id": "p", "name": "Utama", "cols": 2, "rows": 1, "folders": [{
            "id": "f", "name": "Awal", "tiles": [
                tile("skor", 0, json!([{ "action": "set", "args": { "var": "skor", "value": 7 } }])),
                tile("rusak", 1, json!([{ "action": "script", "args": { "id": "hilang" } }])),
            ],
        }] }] });
        hub.save_deck(serde_json::from_value(deck).unwrap()).unwrap();
        let token = hub.devices.lock().unwrap().add(&hub.store, "Redmi").unwrap();
        let press = |token: &str, tile: serde_json::Value| {
            let body = json!({ "token": token, "tile": tile, "kind": "down" }).to_string();
            tap(State(hub.clone()), body)
        };
        assert_eq!(press("palsu.token", "skor".into()).await.0, StatusCode::FORBIDDEN);
        assert_eq!(press(&token, "tidak ada".into()).await.0, StatusCode::NOT_FOUND);
        assert_eq!(press(&token, "skor".into()).await, (StatusCode::OK, String::new()));
        assert_eq!(hub.vars.get("skor"), json!(7));
        let (code, trouble) = press(&token, "rusak".into()).await;
        assert!(code == StatusCode::OK && trouble.contains("gagal"), "{trouble}");
        assert_eq!(press(&token, serde_json::Value::Null).await.0, StatusCode::OK);
        assert_eq!(hub.phones(), 0, "widget tidak dihitung sebagai HP yang tersambung");
        let _ = std::fs::remove_dir_all(folder);
    }

    /// PC lain di port 47810 untuk mencoba aplikasi HP tanpa menyentuh data yang asli.
    #[tokio::test]
    #[ignore = "dijalankan bersama HP percobaan"]
    async fn pc_percobaan() {
        let store = crate::store::temp_store("percobaan");
        let folder = store.dir().to_path_buf();
        store.write("settings.json", &json!({ "sounds_dir": folder.join("suara") })).unwrap();
        // Rekaman hening, supaya mencobanya tidak berisik.
        let mut quiet = b"RIFF\x64\x1f\0\0WAVEfmt \x10\0\0\0\x01\0\x01\0\x40\x1f\0\0\x80\x3e\0\0\x02\0\x10\0data\x40\x1f\0\0".to_vec();
        quiet.resize(quiet.len() + 8000, 0);
        std::fs::create_dir_all(folder.join("suara")).unwrap();
        std::fs::write(folder.join("suara").join("halah nyocot.wav"), quiet).unwrap();
        let identity = crate::identity::Identity::load(&store).unwrap();
        let hub = Arc::new(Hub::new(store, identity).unwrap());
        let tile = |id: &str,
                    kind: &str,
                    at: (u8, u8, u8, u8),
                    props: serde_json::Value,
                    steps: serde_json::Value| {
            json!({ "id": id, "kind": kind, "x": at.0, "y": at.1, "w": at.2, "h": at.3, "props": props, "triggers": { "down": steps } })
        };
        let add = |name: &str| json!([{ "action": "add", "args": { "var": name, "by": 1 } }]);
        let phone =
            |what: &str| json!([{ "action": "phone", "args": { "do": what, "pattern": "twice" } }]);
        let deck = json!({ "profiles": [
            { "id": "p", "name": "Utama", "cols": 5, "rows": 3, "folders": [{ "id": "f", "name": "Beranda", "tiles": [
                tile("halah", "button", (0, 0, 1, 1), json!({ "label": "Halah {{halah}}", "color": "#F59E0B" }), json!([
                    { "action": "sound", "args": { "file": "halah nyocot.wav" } },
                    { "action": "add", "args": { "var": "halah", "by": 1 } },
                ])),
                tile("kopi", "button", (0, 1, 1, 1), json!({ "label": "Kopi {{kopi}}", "color": "#7C3AED" }), add("kopi")),
                tile("redup", "button", (0, 2, 1, 1), json!({ "label": "Redup", "color": "#334155" }), phone("rest")),
                tile("getar", "button", (1, 2, 1, 1), json!({ "label": "Getar", "color": "#0F766E" }), phone("vibrate")),
                tile("mi", "timer", (1, 0, 2, 2), json!({ "label": "Mi instan", "seconds": 180 }), json!([])),
                tile("tugas", "todo", (3, 0, 2, 2), json!({ "list": "Tugas" }), json!([])),
                tile("baterai", "gauge", (2, 2, 1, 1), json!({ "gauges": [{ "var": "hp_baterai", "label": "HP" }] }), json!([])),
            ] }] },
            { "id": "q", "name": "Game", "cols": 3, "rows": 2, "folders": [{ "id": "g", "name": "Peta", "tiles": [
                tile("peta", "button", (0, 0, 1, 1), json!({ "label": "Peta", "color": "#16A34A" }), add("peta")),
            ] }] },
        ] });
        hub.save_deck(serde_json::from_value(deck).unwrap()).unwrap();
        let token = hub.devices.lock().unwrap().add(&hub.store, "HP percobaan").unwrap();
        let host = json!({ "host": {
            "id": hub.identity.id, "name": "PC percobaan", "address": "10.0.2.2", "port": 47810,
            "fingerprint": util::to_hex(&hub.identity.fingerprint), "token": token,
        } });
        let place = std::env::var("RUSDI_PERCOBAAN").expect("folder untuk alamat PC ini");
        let place = std::path::Path::new(&place);
        std::fs::write(place.join("pc.json"), host.to_string()).unwrap();
        let _ = std::fs::remove_file(place.join("selesai"));
        tokio::spawn(serve_on(hub.clone(), 47810));
        crate::todo::show(&hub);
        tokio::spawn(crate::timers::watch(hub.clone()));
        let measured = hub.clone();
        tokio::spawn(async move { measured.watch_system().await });
        let names = ["halah", "kopi", "peta", "hp_baterai", "hp_mengisi"];
        let mut last = Vec::new();
        for _ in 0..6000 {
            tokio::time::sleep(Duration::from_millis(100)).await;
            let now: Vec<_> = names.iter().map(|n| hub.vars.get(n)).collect();
            if now != last {
                println!("{names:?} = {now:?}, HP {}", hub.phones());
                last = now;
            }
            if place.join("selesai").exists() {
                break;
            }
        }
        let _ = std::fs::remove_dir_all(folder);
    }
}

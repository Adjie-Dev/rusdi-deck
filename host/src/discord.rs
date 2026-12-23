//! Suara di Discord: bisu, tuli, channel, dan volume tiap orang, dengan keadaan aslinya.
//! Bicara langsung dengan aplikasi Discord di PC ini lewat jalur resminya (RPC).

use crate::{dpapi, http, hub::Hub, store::Store, util};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    collections::VecDeque,
    io,
    sync::{Arc, Mutex},
    time::Duration,
};
use tokio::{
    io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt, WriteHalf},
    net::windows::named_pipe::{ClientOptions, NamedPipeClient},
    sync::{
        Notify,
        mpsc::{Receiver, UnboundedReceiver, UnboundedSender, channel, unbounded_channel},
        oneshot,
    },
    task::JoinHandle,
    time::timeout,
};

pub const KIND: &str = "discord";
const FILE: &str = "discord.json";
const TOKEN: &str = "https://discord.com/api/oauth2/token";
/// Harus sama dengan yang didaftarkan di Discord Developer Portal.
const BACK: &str = "http://127.0.0.1";
const SCOPES: [&str; 3] = ["rpc", "rpc.voice.read", "rpc.voice.write"];
const RETRY: Duration = Duration::from_secs(5);
const ANSWER: Duration = Duration::from_secs(10);
/// Pengguna perlu waktu untuk membaca lalu menyetujui di Discord.
const CONSENT: Duration = Duration::from_secs(180);
const LARGEST: u32 = 4 << 20;
const LOGIN_AGAIN: &str = "Login Discord sudah tidak berlaku. Sambungkan lagi di Pengaturan.";
const CLOSED: &str = "Discord tidak terbuka";
const PER_CHANNEL: [&str; 5] = [
    "VOICE_STATE_CREATE",
    "VOICE_STATE_UPDATE",
    "VOICE_STATE_DELETE",
    "SPEAKING_START",
    "SPEAKING_STOP",
];

/// `to` yang kosong berarti dibalik dari keadaan sekarang.
#[derive(Clone, Debug, Deserialize, PartialEq)]
#[serde(tag = "do", rename_all = "snake_case")]
pub enum Command {
    Mute {
        #[serde(default)]
        to: Option<bool>,
    },
    Deafen {
        #[serde(default)]
        to: Option<bool>,
    },
    Join {
        channel: String,
    },
    Leave,
    /// Volume satu orang, 0 sampai 200.
    Volume {
        user: String,
        set: f64,
    },
    Silence {
        user: String,
        #[serde(default)]
        to: Option<bool>,
    },
}

enum Order {
    Do(Command, oneshot::Sender<Result<(), String>>),
    Channels(oneshot::Sender<Result<Value, String>>),
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
struct Keys {
    client: String,
    secret: String,
    access: String,
    refresh: String,
    until: i64,
}

#[derive(Serialize, Deserialize)]
struct Saved {
    /// `Keys` yang hanya bisa dibuka akun Windows ini.
    sealed: String,
}

pub struct Discord {
    token: String,
    keys: Mutex<Option<Keys>>,
    wake: Notify,
    orders: UnboundedSender<Order>,
    incoming: Mutex<Option<UnboundedReceiver<Order>>>,
}

impl Discord {
    pub fn open(store: &Store) -> Self {
        let keys = store.read::<Saved>(FILE).and_then(|saved| {
            let raw = dpapi::unprotect(&util::from_hex(&saved.sealed)?)?;
            serde_json::from_slice(&raw).ok()
        });
        let (orders, incoming) = unbounded_channel();
        Self {
            token: TOKEN.into(),
            keys: Mutex::new(keys),
            wake: Notify::new(),
            orders,
            incoming: Mutex::new(Some(incoming)),
        }
    }

    pub fn connected(&self) -> bool {
        self.keys.lock().unwrap().is_some()
    }

    pub fn look(&self) {
        self.wake.notify_one();
    }

    pub async fn run(&self, command: Command) -> Result<(), String> {
        let (reply, answer) = oneshot::channel();
        let _ = self.orders.send(Order::Do(command, reply));
        answer.await.unwrap_or(Err(CLOSED.into()))
    }

    /// Semua voice channel yang bisa dimasuki: `[{id, name, server}]`.
    pub async fn channels(&self) -> Result<Value, String> {
        let (reply, answer) = oneshot::channel();
        let _ = self.orders.send(Order::Channels(reply));
        answer.await.unwrap_or(Err(CLOSED.into()))
    }

    pub fn log_out(&self, store: &Store) -> Result<(), String> {
        *self.keys.lock().unwrap() = None;
        store.remove(FILE).map_err(|e| e.to_string())?;
        self.look();
        Ok(())
    }

    /// Discord menampilkan jendela persetujuan, lalu kodenya ditukar dengan kunci.
    pub async fn log_in(&self, store: &Store, client: &str, secret: &str) -> Result<(), String> {
        let pipe = find_pipe().ok_or(CLOSED)?;
        self.log_in_through(pipe, store, client.trim(), secret.trim()).await
    }

    async fn log_in_through<S: Pipe>(
        &self,
        pipe: S,
        store: &Store,
        client: &str,
        secret: &str,
    ) -> Result<(), String> {
        if client.is_empty() || !client.bytes().all(|b| b.is_ascii_digit()) || secret.is_empty() {
            return Err("Client ID berupa angka saja, dan Client Secret tidak boleh kosong.".into());
        }
        let mut link = Link::open(pipe, client).await?;
        let args = json!({ "client_id": client, "scopes": SCOPES });
        let answer = link.ask_for("AUTHORIZE", args, None, CONSENT).await?;
        let code = answer["code"].as_str().ok_or("Discord tidak memberi kode login")?;
        let fields = [
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", BACK),
            ("client_id", client),
            ("client_secret", secret),
        ];
        let keys = self.exchange(&fields, client, secret).await?;
        self.keep(store, keys)
    }

    async fn exchange(
        &self,
        fields: &[(&str, &str)],
        client: &str,
        secret: &str,
    ) -> Result<Keys, String> {
        let url = self.token.clone();
        let fields: Vec<_> = fields.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect();
        let reply = tokio::task::spawn_blocking(move || {
            let fields: Vec<_> = fields.iter().map(|(k, v)| (k.as_str(), v.as_str())).collect();
            http::post_form(&url, &fields)
        });
        let answer = reply.await.map_err(|e| e.to_string())??.json()?;
        let text = |key: &str| answer[key].as_str().map(str::to_string);
        let (Some(access), Some(refresh)) = (text("access_token"), text("refresh_token")) else {
            return Err(match answer["error"].as_str() {
                Some("invalid_client") => "Client Secret tidak cocok dengan Client ID.".into(),
                _ => format!(
                    "Discord menolak login: {}. Pastikan {BACK} ada di daftar Redirects.",
                    text("error_description").or(text("error")).unwrap_or("tanpa alasan".into())
                ),
            });
        };
        let lasts = answer["expires_in"].as_i64().unwrap_or(3600);
        Ok(Keys {
            client: client.into(),
            secret: secret.into(),
            access,
            refresh,
            until: util::now() + lasts - 60,
        })
    }

    fn keep(&self, store: &Store, keys: Keys) -> Result<(), String> {
        let raw = serde_json::to_vec(&keys).map_err(|e| e.to_string())?;
        let sealed = dpapi::protect(&raw).ok_or("Windows gagal mengenkripsi kuncinya")?;
        let saved = Saved { sealed: util::to_hex(&sealed) };
        store.write(FILE, &saved).map_err(|e| e.to_string())?;
        *self.keys.lock().unwrap() = Some(keys);
        self.look();
        Ok(())
    }

    /// Kunci penyegar Discord hanya berlaku sekali, jadi penggantinya harus langsung disimpan.
    async fn renew(&self, store: &Store, old: &Keys) -> Result<Keys, String> {
        let fields = [
            ("grant_type", "refresh_token"),
            ("refresh_token", old.refresh.as_str()),
            ("client_id", &old.client),
            ("client_secret", &old.secret),
        ];
        let keys = self.exchange(&fields, &old.client, &old.secret).await.map_err(|e| {
            crate::log!("discord: {e}");
            LOGIN_AGAIN.to_string()
        })?;
        self.keep(store, keys.clone())?;
        Ok(keys)
    }

    /// Mengikuti keadaan Discord sampai sambungannya putus atau tidak dibutuhkan lagi.
    async fn follow<S: Pipe>(
        &self,
        pipe: S,
        store: &Store,
        keys: Keys,
        (first, orders): (&mut Option<Order>, &mut UnboundedReceiver<Order>),
        needed: &dyn Fn() -> bool,
        show: &dyn Fn(&Voice),
    ) -> Result<(), String> {
        let mut link = Link::open(pipe, &keys.client).await?;
        let mut keys = keys;
        if keys.until <= util::now() {
            keys = self.renew(store, &keys).await?;
        }
        let sign_in = |keys: &Keys| json!({ "access_token": keys.access });
        let signed = match link.ask("AUTHENTICATE", sign_in(&keys)).await {
            Ok(signed) => signed,
            Err(_) => {
                keys = self.renew(store, &keys).await?;
                link.ask("AUTHENTICATE", sign_in(&keys)).await?
            }
        };
        // Kunci yang baru disegarkan membangunkan putaran ini sendiri.
        let ours = keys.access;
        let mut voice = Voice { me: text(&signed["user"]["id"]), ..Voice::default() };
        voice.take_settings(&link.ask("GET_VOICE_SETTINGS", json!({})).await?);
        link.subscribe("VOICE_SETTINGS_UPDATE", json!({}), true).await?;
        link.subscribe("VOICE_CHANNEL_SELECT", json!({}), true).await?;
        let channel = link.ask("GET_SELECTED_VOICE_CHANNEL", json!({})).await?;
        enter(&mut link, &mut voice, channel).await?;
        show(&voice);
        let mut shown = voice.clone();
        // Discord mengembalikan setelan suara begitu yang mengubahnya terputus,
        // jadi setelah mengubah sesuatu sambungannya dijaga terus.
        let mut changed = false;
        loop {
            if let Some(order) = first.take() {
                match order {
                    Order::Do(command, reply) => {
                        changed = true;
                        let _ = reply.send(link.run(&command, &mut voice).await);
                    }
                    Order::Channels(reply) => drop(reply.send(link.channels().await)),
                }
                if voice != shown {
                    show(&voice);
                    shown = voice.clone();
                }
                if !(changed || needed()) {
                    return Ok(());
                }
            }
            let message = match link.later.pop_front() {
                Some(message) => message,
                None => tokio::select! {
                    message = link.frames.recv() => message.ok_or(CLOSED)??,
                    order = orders.recv() => {
                        *first = order;
                        continue;
                    }
                    () = self.wake.notified() => {
                        let same = self.keys.lock().unwrap().as_ref().is_some_and(|k| k.access == ours);
                        if !same || !(changed || needed()) {
                            return Ok(());
                        }
                        continue;
                    }
                },
            };
            let data = &message["data"];
            match message["evt"].as_str().unwrap_or_default() {
                "VOICE_SETTINGS_UPDATE" => voice.take_settings(data),
                "VOICE_CHANNEL_SELECT" => {
                    let channel = match data["channel_id"].as_str() {
                        // Masuk channel yang sudah diikuti, misalnya setelah perintah dari sini.
                        Some(id) if voice.channel.as_ref().is_some_and(|c| c.id == id) => continue,
                        Some(id) => link.ask("GET_CHANNEL", json!({ "channel_id": id })).await?,
                        None => Value::Null,
                    };
                    enter(&mut link, &mut voice, channel).await?;
                }
                event => voice.take_person(event, data),
            }
            if voice != shown {
                show(&voice);
                shown = voice.clone();
            }
        }
    }
}

/// Pindah mengikuti channel lain, atau tidak ada kalau `channel` kosong.
async fn enter<S: Pipe>(
    link: &mut Link<S>,
    voice: &mut Voice,
    channel: Value,
) -> Result<(), String> {
    let old = voice.channel.take();
    voice.people.clear();
    if let Some(old) = old {
        for event in PER_CHANNEL {
            // Channel yang sudah ditinggalkan boleh saja menolak.
            let _ = link.subscribe(event, json!({ "channel_id": old.id }), false).await;
        }
    }
    let Some(id) = channel["id"].as_str() else { return Ok(()) };
    voice.channel = Some(Channel { id: id.into(), name: text(&channel["name"]) });
    for person in channel["voice_states"].as_array().into_iter().flatten() {
        voice.take_person("VOICE_STATE_CREATE", person);
    }
    for event in PER_CHANNEL {
        link.subscribe(event, json!({ "channel_id": id }), true).await?;
    }
    Ok(())
}

fn text(value: &Value) -> String {
    value.as_str().unwrap_or_default().into()
}

#[derive(Clone, Debug, Default, PartialEq, Serialize)]
struct Voice {
    #[serde(skip)]
    me: String,
    muted: bool,
    deaf: bool,
    channel: Option<Channel>,
    people: Vec<Person>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
struct Channel {
    id: String,
    name: String,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
struct Person {
    id: String,
    name: String,
    volume: i64,
    /// Dibisukan dari PC ini saja.
    silenced: bool,
    /// Mic-nya sendiri mati.
    muted: bool,
    deaf: bool,
    speaking: bool,
    me: bool,
}

impl Voice {
    fn take_settings(&mut self, settings: &Value) {
        if let Some(muted) = settings["mute"].as_bool() {
            self.muted = muted;
        }
        if let Some(deaf) = settings["deaf"].as_bool() {
            self.deaf = deaf;
        }
    }

    fn take_person(&mut self, event: &str, data: &Value) {
        let id = data["user"]["id"].as_str().or(data["user_id"].as_str()).unwrap_or_default();
        let at = self.people.iter().position(|p| p.id == id);
        match (event, at) {
            ("VOICE_STATE_CREATE" | "VOICE_STATE_UPDATE", _) if !id.is_empty() => {
                let user = &data["user"];
                let name = [&data["nick"], &user["global_name"], &user["username"]]
                    .into_iter()
                    .find_map(|name| name.as_str().filter(|n| !n.is_empty()));
                let state = |key: &str| data["voice_state"][key] == true;
                let person = Person {
                    id: id.into(),
                    name: name.unwrap_or("Tanpa nama").into(),
                    volume: data["volume"].as_f64().unwrap_or(100.0).round() as i64,
                    silenced: data["mute"] == true,
                    muted: state("mute") || state("self_mute") || state("suppress"),
                    deaf: state("deaf") || state("self_deaf"),
                    speaking: at.is_some_and(|at| self.people[at].speaking),
                    me: id == self.me,
                };
                match at {
                    Some(at) => self.people[at] = person,
                    None => self.people.push(person),
                }
            }
            ("VOICE_STATE_DELETE", Some(at)) => {
                self.people.remove(at);
            }
            ("SPEAKING_START", Some(at)) => self.people[at].speaking = true,
            ("SPEAKING_STOP", Some(at)) => self.people[at].speaking = false,
            _ => {}
        }
    }
}

pub trait Pipe: AsyncRead + AsyncWrite + Send + Unpin + 'static {}
impl<S: AsyncRead + AsyncWrite + Send + Unpin + 'static> Pipe for S {}

/// Sambungan yang sudah berkenalan dengan Discord.
struct Link<S: Pipe> {
    writer: WriteHalf<S>,
    frames: Receiver<Result<Value, String>>,
    reader: JoinHandle<()>,
    /// Kabar yang datang selagi menunggu jawaban sebuah perintah.
    later: VecDeque<Value>,
    count: u64,
}

impl<S: Pipe> Drop for Link<S> {
    fn drop(&mut self) {
        self.reader.abort();
    }
}

impl<S: Pipe> Link<S> {
    async fn open(pipe: S, client: &str) -> Result<Self, String> {
        let (mut reader, writer) = tokio::io::split(pipe);
        let (push, frames) = channel(64);
        let reader = tokio::spawn(async move {
            loop {
                let frame = match read_frame(&mut reader).await {
                    Ok((1, message)) => Ok(message),
                    Ok((2, why)) => Err(format!("Discord menolak: {}", text(&why["message"]))),
                    Ok(_) => continue,
                    Err(_) => Err(CLOSED.into()),
                };
                let last = frame.is_err();
                if push.send(frame).await.is_err() || last {
                    return;
                }
            }
        });
        let mut link = Self { writer, frames, reader, later: VecDeque::new(), count: 0 };
        link.send(0, &json!({ "v": 1, "client_id": client })).await?;
        let ready = timeout(ANSWER, link.frames.recv()).await;
        let ready = ready.map_err(|_| "Discord tidak menjawab")?.ok_or(CLOSED)??;
        match ready["evt"].as_str() {
            Some("READY") => Ok(link),
            _ => Err(format!("Discord menolak: {}", text(&ready["data"]["message"]))),
        }
    }

    async fn send(&mut self, kind: u32, body: &Value) -> Result<(), String> {
        let body = body.to_string();
        let mut frame = Vec::with_capacity(body.len() + 8);
        frame.extend(kind.to_le_bytes());
        frame.extend((body.len() as u32).to_le_bytes());
        frame.extend(body.as_bytes());
        self.writer.write_all(&frame).await.map_err(|_| CLOSED.into())
    }

    async fn ask(&mut self, command: &str, args: Value) -> Result<Value, String> {
        self.ask_for(command, args, None, ANSWER).await
    }

    async fn subscribe(&mut self, event: &str, args: Value, on: bool) -> Result<(), String> {
        let command = if on { "SUBSCRIBE" } else { "UNSUBSCRIBE" };
        self.ask_for(command, args, Some(event), ANSWER).await.map(|_| ())
    }

    async fn ask_for(
        &mut self,
        command: &str,
        args: Value,
        event: Option<&str>,
        patience: Duration,
    ) -> Result<Value, String> {
        self.count += 1;
        let nonce = self.count.to_string();
        let mut body = json!({ "cmd": command, "args": args, "nonce": nonce });
        if let Some(event) = event {
            body["evt"] = event.into();
        }
        self.send(1, &body).await?;
        let answer = timeout(patience, async {
            loop {
                let mut message = self.frames.recv().await.ok_or(CLOSED)??;
                if message["nonce"] != nonce.as_str() {
                    self.later.push_back(message);
                } else if message["evt"] == "ERROR" {
                    return Err(format!("Discord menolak: {}", text(&message["data"]["message"])));
                } else {
                    return Ok(message["data"].take());
                }
            }
        });
        answer.await.map_err(|_| "Discord tidak menjawab")?
    }

    async fn run(&mut self, command: &Command, voice: &mut Voice) -> Result<(), String> {
        match command {
            Command::Mute { to } => {
                let mute = to.unwrap_or(!voice.muted);
                // Membuka mic selagi tuli tidak ada gunanya, jadi keduanya dibuka.
                let args = if mute {
                    json!({ "mute": true })
                } else {
                    json!({ "mute": false, "deaf": false })
                };
                voice.take_settings(&self.ask("SET_VOICE_SETTINGS", args).await?);
            }
            Command::Deafen { to } => {
                let deaf = to.unwrap_or(!voice.deaf);
                voice
                    .take_settings(&self.ask("SET_VOICE_SETTINGS", json!({ "deaf": deaf })).await?);
            }
            Command::Join { channel } => {
                let args = json!({ "channel_id": channel, "force": true });
                let joined = self.ask("SELECT_VOICE_CHANNEL", args).await?;
                enter(self, voice, joined).await?;
            }
            Command::Leave => {
                self.ask("SELECT_VOICE_CHANNEL", json!({ "channel_id": null })).await?;
                enter(self, voice, Value::Null).await?;
            }
            Command::Volume { user, set } => {
                let volume = set.clamp(0.0, 200.0).round() as i64;
                let args = json!({ "user_id": user, "volume": volume });
                self.ask("SET_USER_VOICE_SETTINGS", args).await?;
                if let Some(person) = voice.people.iter_mut().find(|p| p.id == *user) {
                    person.volume = volume;
                }
            }
            Command::Silence { user, to } => {
                let person = voice.people.iter_mut().find(|p| p.id == *user);
                let person = person.ok_or("orangnya sudah keluar dari channel")?;
                let mute = to.unwrap_or(!person.silenced);
                let args = json!({ "user_id": user, "mute": mute });
                self.ask("SET_USER_VOICE_SETTINGS", args).await?;
                person.silenced = mute;
            }
        }
        Ok(())
    }

    async fn channels(&mut self) -> Result<Value, String> {
        const VOICE: [i64; 2] = [2, 13];
        let guilds = self.ask("GET_GUILDS", json!({})).await?;
        let mut all = Vec::new();
        for guild in guilds["guilds"].as_array().into_iter().flatten() {
            let found = self.ask("GET_CHANNELS", json!({ "guild_id": guild["id"] })).await?;
            for channel in found["channels"].as_array().into_iter().flatten() {
                if channel["type"].as_i64().is_some_and(|kind| VOICE.contains(&kind)) {
                    all.push(json!({
                        "id": channel["id"],
                        "name": channel["name"],
                        "server": guild["name"],
                    }));
                }
            }
        }
        Ok(all.into())
    }
}

async fn read_frame(reader: &mut (impl AsyncRead + Unpin)) -> io::Result<(u32, Value)> {
    let kind = reader.read_u32_le().await?;
    let size = reader.read_u32_le().await?;
    if size > LARGEST {
        return Err(io::ErrorKind::InvalidData.into());
    }
    let mut body = vec![0; size as usize];
    reader.read_exact(&mut body).await?;
    Ok((kind, serde_json::from_slice(&body).unwrap_or_default()))
}

/// Discord biasa, PTB, dan Canary masing-masing memakai nomor yang masih kosong.
fn find_pipe() -> Option<NamedPipeClient> {
    (0..10).find_map(|n| ClientOptions::new().open(format!(r"\\.\pipe\discord-ipc-{n}")).ok())
}

pub async fn watch(hub: Arc<Hub>) -> io::Result<()> {
    let discord = &hub.discord;
    let Some(mut orders) = discord.incoming.lock().unwrap().take() else { return Ok(()) };
    let needed = || hub.feeds.wanted(KIND) || hub.uses_prefix("discord");
    let mut first = None;
    loop {
        if !needed() && first.is_none() {
            // Perintah dari tombol dijalankan walau tidak ada yang melihat keadaannya.
            tokio::select! {
                () = discord.wake.notified() => {}
                order = orders.recv() => first = order,
            }
            continue;
        }
        let keys = discord.keys.lock().unwrap().clone();
        let problem = match (keys, find_pipe()) {
            (None, _) => "Discord belum disambungkan. Buka Pengaturan di PC.".to_string(),
            (_, None) => CLOSED.into(),
            (Some(keys), Some(pipe)) => {
                let show = |voice: &Voice| publish(&hub, voice);
                let followed = discord
                    .follow(pipe, &hub.store, keys, (&mut first, &mut orders), &needed, &show)
                    .await;
                match followed {
                    Ok(()) => continue,
                    Err(e) => {
                        crate::log!("discord: {e}");
                        e
                    }
                }
            }
        };
        hub.feed(KIND, json!({ "problem": problem }));
        for name in
            ["discord_bisu", "discord_tuli", "discord_channel", "discord_orang", "discord_bicara"]
        {
            hub.vars.remove(name);
        }
        while let Some(order) = first.take().or_else(|| orders.try_recv().ok()) {
            match order {
                Order::Do(_, reply) => drop(reply.send(Err(problem.clone()))),
                Order::Channels(reply) => drop(reply.send(Err(problem.clone()))),
            }
        }
        let _ = timeout(RETRY, discord.wake.notified()).await;
    }
}

fn publish(hub: &Hub, voice: &Voice) {
    let set = |name: &str, value: Value| hub.vars.set(name, value);
    set("discord_bisu", (voice.muted || voice.deaf).into());
    set("discord_tuli", voice.deaf.into());
    set("discord_channel", voice.channel.as_ref().map_or("", |c| &c.name).into());
    set("discord_orang", voice.people.len().into());
    let speaking: Vec<_> =
        voice.people.iter().filter(|p| p.speaking).map(|p| p.name.as_str()).collect();
    set("discord_bicara", speaking.join(", ").into());
    hub.feed(KIND, json!(voice));
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::io::DuplexStream;

    fn person(id: &str, name: &str) -> Value {
        json!({
            "voice_state": { "mute": false, "self_mute": false },
            "user": { "id": id, "username": name },
            "volume": 100,
            "mute": false,
        })
    }

    fn channel(id: &str) -> Value {
        json!({ "id": id, "name": format!("Channel {id}"), "voice_states": [person("7", "rani"), person("1", "gue")] })
    }

    /// Discord tiruan. Menyimpan setelan suaranya dan mencatat semua perintah yang datang.
    async fn fake(mut pipe: DuplexStream, valid: &'static str, asked: Arc<Mutex<Vec<Value>>>) {
        async fn send(pipe: &mut DuplexStream, kind: u32, body: Value) {
            let body = body.to_string();
            pipe.write_u32_le(kind).await.unwrap();
            pipe.write_u32_le(body.len() as u32).await.unwrap();
            pipe.write_all(body.as_bytes()).await.unwrap();
        }
        let (kind, hello) = read_frame(&mut pipe).await.unwrap();
        assert_eq!((kind, &hello["v"]), (0, &json!(1)));
        if hello["client_id"] == "404" {
            return send(&mut pipe, 2, json!({ "code": 4000, "message": "Invalid Client ID" }))
                .await;
        }
        send(&mut pipe, 1, json!({ "cmd": "DISPATCH", "evt": "READY", "data": {} })).await;
        let (mut mute, mut deaf) = (false, false);
        while let Ok((_, message)) = read_frame(&mut pipe).await {
            asked.lock().unwrap().push(message.clone());
            let args = &message["args"];
            let command = message["cmd"].as_str().unwrap();
            let mut answer = json!({ "cmd": command, "nonce": message["nonce"], "data": {} });
            match command {
                "AUTHORIZE" => answer["data"]["code"] = "kode-login".into(),
                "AUTHENTICATE" if args["access_token"] == valid => {
                    answer["data"]["user"]["id"] = "1".into();
                }
                "AUTHENTICATE" => {
                    answer["evt"] = "ERROR".into();
                    answer["data"] = json!({ "code": 4009, "message": "Invalid token" });
                }
                "GET_VOICE_SETTINGS" => answer["data"] = json!({ "mute": mute, "deaf": deaf }),
                "SET_VOICE_SETTINGS" => {
                    mute = args["mute"].as_bool().unwrap_or(mute);
                    deaf = args["deaf"].as_bool().unwrap_or(deaf);
                    answer["data"] = json!({ "mute": mute, "deaf": deaf });
                }
                "GET_SELECTED_VOICE_CHANNEL" => answer["data"] = channel("10"),
                "SELECT_VOICE_CHANNEL" if args["channel_id"].is_string() => {
                    answer["data"] = channel(args["channel_id"].as_str().unwrap());
                }
                "GET_GUILDS" => answer["data"]["guilds"] = json!([{ "id": "g", "name": "Mabar" }]),
                "GET_CHANNELS" => {
                    answer["data"]["channels"] = json!([
                        { "id": "5", "name": "umum", "type": 0 },
                        { "id": "10", "name": "Ngobrol", "type": 2 },
                    ]);
                }
                _ => {}
            }
            send(&mut pipe, 1, answer).await;
            // Kabar yang datang tanpa diminta, tepat setelah mulai mengikuti channel.
            if message["evt"] == "SPEAKING_STOP" && command == "SUBSCRIBE" {
                let news = json!({ "cmd": "DISPATCH", "evt": "SPEAKING_START", "data": { "user_id": "7" } });
                send(&mut pipe, 1, news).await;
            }
        }
    }

    fn store() -> Store {
        let name = format!("deck-discord-{}", util::to_hex(&util::random::<6>()));
        Store::open(std::env::temp_dir().join(name)).unwrap()
    }

    fn keys(access: &str) -> Keys {
        Keys {
            client: "123".into(),
            secret: "rahasia".into(),
            access: access.into(),
            refresh: "segar-1".into(),
            until: util::now() + 1000,
        }
    }

    fn block<T>(work: impl Future<Output = T>) -> T {
        tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap().block_on(work)
    }

    #[test]
    fn login_menukar_kode_lalu_menyimpan_kunci() {
        block(async {
            let store = store();
            let (site, asked) = http::tests::serve(vec![(
                200,
                r#"{"access_token":"masuk","refresh_token":"segar-1","expires_in":604800}"#.into(),
            )]);
            let discord = Discord { token: site, ..Discord::open(&store) };
            let (ours, theirs) = tokio::io::duplex(1 << 16);
            tokio::spawn(fake(theirs, "masuk", Arc::default()));
            discord.log_in_through(ours, &store, "123", "rahasia").await.unwrap();
            let sent = asked.join().unwrap().remove(0);
            assert!(sent.contains("code=kode-login") && sent.contains("client_secret=rahasia"));
            assert!(sent.contains("redirect_uri=http%3A%2F%2F127.0.0.1"), "{sent}");

            let again = Discord::open(&store);
            assert!(again.connected());
            assert_eq!(again.keys.lock().unwrap().as_ref().unwrap().access, "masuk");
            again.log_out(&store).unwrap();
            assert!(!Discord::open(&store).connected());
        });
    }

    #[test]
    fn client_id_yang_salah_ditolak_dengan_jelas() {
        block(async {
            let store = store();
            let discord = Discord::open(&store);
            for (client, want) in [("404", "Invalid Client ID"), ("bukan angka", "angka saja")] {
                let (ours, theirs) = tokio::io::duplex(1 << 16);
                tokio::spawn(fake(theirs, "", Arc::default()));
                let e = discord.log_in_through(ours, &store, client, "x").await.unwrap_err();
                assert!(e.contains(want), "{e}");
            }
            assert!(!discord.connected());
        });
    }

    #[test]
    fn keadaan_diikuti_dan_perintah_dijalankan() {
        block(async {
            let store = store();
            // Kunci lama sudah dicabut, jadi disegarkan sekali lalu dicoba lagi.
            let (site, _asked) = http::tests::serve(vec![(
                200,
                r#"{"access_token":"baru","refresh_token":"segar-2","expires_in":604800}"#.into(),
            )]);
            let discord = Discord { token: site, ..Discord::open(&store) };
            *discord.keys.lock().unwrap() = Some(keys("lama"));
            let mut orders = discord.incoming.lock().unwrap().take().unwrap();
            let asked: Arc<Mutex<Vec<Value>>> = Arc::default();
            let (ours, theirs) = tokio::io::duplex(1 << 16);
            tokio::spawn(fake(theirs, "baru", asked.clone()));
            let shown: Mutex<Vec<Voice>> = Mutex::default();
            let show = |voice: &Voice| shown.lock().unwrap().push(voice.clone());
            let last = || shown.lock().unwrap().last().cloned().unwrap();
            let mut first = None;
            let still = std::cell::Cell::new(true);
            let needed = || still.get();

            let follow = discord.follow(
                ours,
                &store,
                keys("lama"),
                (&mut first, &mut orders),
                &needed,
                &show,
            );
            let use_it = async {
                discord.run(Command::Mute { to: None }).await.unwrap();
                assert!(last().muted && !last().deaf);
                assert_eq!(last().channel.unwrap().name, "Channel 10");
                let people = last().people;
                assert_eq!((people[0].name.as_str(), people[0].me), ("rani", false));
                assert!(people[0].speaking && people[1].me);

                discord.run(Command::Deafen { to: Some(true) }).await.unwrap();
                assert!(last().deaf);
                discord.run(Command::Mute { to: None }).await.unwrap();
                assert!(!last().muted && !last().deaf);

                discord.run(Command::Volume { user: "7".into(), set: 250.0 }).await.unwrap();
                discord.run(Command::Silence { user: "7".into(), to: None }).await.unwrap();
                assert_eq!((last().people[0].volume, last().people[0].silenced), (200, true));
                assert!(
                    discord.run(Command::Silence { user: "99".into(), to: None }).await.is_err()
                );

                discord.run(Command::Join { channel: "20".into() }).await.unwrap();
                assert_eq!(last().channel.unwrap().id, "20");
                assert_eq!(
                    discord.channels().await.unwrap(),
                    json!([{ "id": "10", "name": "Ngobrol", "server": "Mabar" }])
                );
                discord.run(Command::Leave).await.unwrap();
                assert_eq!((last().channel, last().people.len()), (None, 0));

                // Setelah mengubah setelan, sambungan bertahan walau tidak ada yang melihat.
                still.set(false);
                discord.look();
                discord.run(Command::Mute { to: Some(true) }).await.unwrap();
                discord.log_out(&store).unwrap();
            };
            let (done, ()) = tokio::join!(follow, use_it);
            assert_eq!(done, Ok(()));
            let asked = asked.lock().unwrap();
            let left = asked
                .iter()
                .filter(|m| m["cmd"] == "UNSUBSCRIBE" && m["args"]["channel_id"] == "10");
            assert_eq!(left.count(), PER_CHANNEL.len());
        });
    }

    #[test]
    fn bertanya_daftar_channel_tidak_menahan_sambungan() {
        block(async {
            let store = store();
            let discord = Discord::open(&store);
            let (ours, theirs) = tokio::io::duplex(1 << 16);
            tokio::spawn(fake(theirs, "masuk", Arc::default()));
            let mut orders = discord.incoming.lock().unwrap().take().unwrap();
            let (reply, answer) = oneshot::channel();
            let mut first = Some(Order::Channels(reply));
            let orders = (&mut first, &mut orders);
            let done =
                discord.follow(ours, &store, keys("masuk"), orders, &|| false, &|_| {}).await;
            assert_eq!(done, Ok(()));
            assert_eq!(answer.await.unwrap().unwrap()[0]["name"], "Ngobrol");
        });
    }

    #[test]
    fn perintah_dari_tombol_terbaca() {
        let read = |text: &str| serde_json::from_str::<Command>(text).unwrap();
        assert_eq!(read(r#"{"do":"mute"}"#), Command::Mute { to: None });
        assert_eq!(read(r#"{"do":"deafen","to":true}"#), Command::Deafen { to: Some(true) });
        assert_eq!(read(r#"{"do":"leave"}"#), Command::Leave);
        assert_eq!(
            read(r#"{"do":"volume","user":"7","set":120}"#),
            Command::Volume { user: "7".into(), set: 120.0 }
        );
    }
}

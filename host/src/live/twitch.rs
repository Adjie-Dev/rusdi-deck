//! Twitch. Chat dibaca tanpa login lewat server IRC resminya. Penonton, pengikut, dan perintah
//! butuh login.

use super::{Job, Message};
use crate::{
    http::{self, Socket},
    store::Store,
    util,
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    sync::{
        Mutex,
        atomic::{AtomicU32, Ordering},
    },
    time::Duration,
};

const IRC: &str = "wss://irc-ws.chat.twitch.tv:443";
/// Server menyapa kira-kira tiap lima menit, jadi lebih lama dari ini berarti putus.
const QUIET: Duration = Duration::from_secs(400);
const LOOK: Duration = Duration::from_secs(20);
const SCOPES: &str = "moderator:read:followers user:write:chat clips:edit channel:manage:broadcast \
    channel:edit:commercial moderator:manage:chat_settings moderator:manage:chat_messages";
const LOGIN_AGAIN: &str = "Login Twitch sudah tidak berlaku. Sambungkan lagi di Pengaturan.";
const NEEDS_LOGIN: &str = "Sambungkan akun Twitch dulu di Pengaturan.";

#[derive(Serialize, Deserialize, Clone, Default, PartialEq)]
#[serde(default)]
pub struct Setup {
    pub channel: String,
    pub client: String,
    pub user: String,
    pub refresh: String,
}

#[derive(Deserialize, Debug, PartialEq)]
#[serde(tag = "do", rename_all = "snake_case")]
pub enum Command {
    Say {
        text: String,
    },
    Clip,
    Marker {
        #[serde(default)]
        text: String,
    },
    Title {
        text: String,
    },
    Ad {
        set: u32,
    },
    /// `which`: `slow`, `followers`, `members`, `emotes`.
    Mode {
        which: String,
        to: bool,
    },
    Clear,
}

/// `https://www.twitch.tv/Nama` atau `@Nama` menjadi `nama`.
pub fn channel(text: &str) -> Result<String, String> {
    let name = text.trim().trim_end_matches('/').rsplit('/').next().unwrap_or_default();
    let name = name.trim_start_matches(['@', '#']).to_lowercase();
    if name.chars().all(|c| c.is_ascii_alphanumeric() || c == '_') && name.len() <= 25 {
        Ok(name)
    } else {
        Err("Nama channel Twitch hanya huruf, angka, dan garis bawah.".into())
    }
}

pub fn chat(job: &Job, setup: &Setup) {
    job.keep(|| read(job, Socket::open(IRC, &[], QUIET)?, &setup.channel));
}

fn read(job: &Job, socket: Socket, channel: &str) -> Result<Duration, String> {
    let socket = job.hold(socket);
    socket.send("CAP REQ :twitch.tv/tags twitch.tv/commands")?;
    // Nama tamu yang hanya boleh membaca.
    let guest = u16::from_le_bytes(util::random::<2>());
    socket.send(&format!("NICK justinfan{}", 10_000 + u32::from(guest)))?;
    socket.send(&format!("JOIN #{channel}"))?;
    loop {
        for line in socket.receive()?.lines() {
            let line = Line::read(line);
            match line.command {
                "PING" => socket.send(&format!("PONG :{}", line.text))?,
                "RECONNECT" => return Ok(Duration::ZERO),
                "ROOMSTATE" => job.channel(|c| c.problem = None),
                "NOTICE" if line.tag("msg-id") == "msg_channel_suspended" => {
                    return Err("channel Twitch ini tidak ada atau diblokir".into());
                }
                "CLEARMSG" => {
                    let id = line.tag("target-msg-id");
                    job.remove(|m| m.id == id);
                }
                "CLEARCHAT" => {
                    job.remove(|m| line.text.is_empty() || m.name.to_lowercase() == line.text)
                }
                "PRIVMSG" | "USERNOTICE" => job.say(message(&line)),
                _ => {}
            }
        }
    }
}

struct Line<'a> {
    tags: HashMap<&'a str, &'a str>,
    nick: &'a str,
    command: &'a str,
    text: &'a str,
}

impl<'a> Line<'a> {
    fn read(line: &'a str) -> Self {
        let (tags, rest) = match line.strip_prefix('@') {
            Some(line) => line.split_once(' ').unwrap_or((line, "")),
            None => ("", line),
        };
        let (from, rest) = match rest.strip_prefix(':') {
            Some(rest) => rest.split_once(' ').unwrap_or((rest, "")),
            None => ("", rest),
        };
        let (head, text) = rest.split_once(" :").unwrap_or((rest, ""));
        Self {
            tags: tags.split(';').filter_map(|tag| tag.split_once('=')).collect(),
            nick: from.split('!').next().unwrap_or_default(),
            command: head.split(' ').next().unwrap_or_default(),
            text,
        }
    }

    fn tag(&self, name: &str) -> String {
        let mut out = String::new();
        let mut letters = self.tags.get(name).copied().unwrap_or_default().chars();
        while let Some(c) = letters.next() {
            match (c, if c == '\\' { letters.next() } else { None }) {
                (_, Some('s')) => out.push(' '),
                (_, Some(':')) => out.push(';'),
                (_, Some('n' | 'r')) => {}
                (_, Some(other)) => out.push(other),
                (c, None) => out.push(c),
            }
        }
        out
    }
}

fn message(line: &Line) -> Message {
    let name = match line.tag("display-name") {
        name if name.is_empty() => line.nick.to_string(),
        name => name,
    };
    let badges = line.tag("badges");
    let has = |badge: &str| badges.split(',').any(|b| b.split('/').next() == Some(badge));
    let badge =
        [("broadcaster", "owner"), ("moderator", "mod"), ("vip", "vip"), ("subscriber", "member")]
            .into_iter()
            .find_map(|(badge, short)| has(badge).then_some(short));
    let bits = line.tag("bits");
    let notice = line.tag("system-msg");
    let kind = match line.tag("msg-id").as_str() {
        _ if line.command == "PRIVMSG" && !bits.is_empty() => "money",
        "raid" => "raid",
        "sub"
        | "resub"
        | "subgift"
        | "submysterygift"
        | "giftpaidupgrade"
        | "anongiftpaidupgrade" => "member",
        _ => "chat",
    };
    // `/me` dikirim terbungkus karakter khusus.
    let text = line.text.trim_start_matches("\u{1}ACTION ").trim_end_matches('\u{1}');
    let text = match (notice.is_empty(), text.is_empty()) {
        (true, _) => text.to_string(),
        (false, true) => notice,
        (false, false) => format!("{notice} {text}"),
    };
    Message {
        id: line.tag("id"),
        kind,
        name,
        color: Some(line.tag("color")).filter(|c| !c.is_empty()),
        badge,
        text,
        amount: (!bits.is_empty()).then(|| format!("{bits} bits")),
        at: line.tag("tmi-sent-ts").parse().unwrap_or_else(|_| util::now_ms()),
        ..Default::default()
    }
}

/// Kunci sementara. Alamatnya diganti saat diuji.
pub struct Access {
    id: String,
    api: String,
    token: Mutex<Option<(String, i64)>>,
    turn: AtomicU32,
}

impl Default for Access {
    fn default() -> Self {
        Self {
            id: "https://id.twitch.tv/oauth2".into(),
            api: "https://api.twitch.tv/helix".into(),
            token: Mutex::default(),
            turn: AtomicU32::default(),
        }
    }
}

impl Access {
    pub fn forget(&self) {
        self.turn.fetch_add(1, Ordering::Relaxed);
        *self.token.lock().unwrap() = None;
    }

    /// Login lewat kode perangkat, jadi tidak perlu client secret.
    pub fn log_in(
        &self,
        client: &str,
        browse: impl Fn(&str) -> Result<(), String>,
    ) -> Result<Setup, String> {
        self.forget();
        let turn = self.turn.load(Ordering::Relaxed);
        let fields = [("client_id", client), ("scopes", SCOPES)];
        let start = http::post_form(&format!("{}/device", self.id), &fields)?.json()?;
        let text = |from: &Value, name: &str| from[name].as_str().map(String::from);
        let (code, page) = text(&start, "device_code")
            .zip(text(&start, "verification_uri"))
            .ok_or("Client ID ini ditolak Twitch. Pastikan jenis aplikasinya Public.")?;
        browse(&page)?;
        let pause = Duration::from_secs(start["interval"].as_u64().unwrap_or(5).min(30));
        let until = util::now() + start["expires_in"].as_i64().unwrap_or(1800).min(1800);
        while util::now() < until {
            std::thread::sleep(pause);
            if self.turn.load(Ordering::Relaxed) != turn {
                return Err("Login dibatalkan.".into());
            }
            let fields = [
                ("client_id", client),
                ("scopes", SCOPES),
                ("device_code", &code),
                ("grant_type", "urn:ietf:params:oauth:grant-type:device_code"),
            ];
            let answer = http::post_form(&format!("{}/token", self.id), &fields)?.json()?;
            if let Some(refresh) = self.keep(&answer) {
                let mut setup = Setup { client: client.into(), refresh, ..Default::default() };
                let me = self.ask(&setup, "GET", "users", None, |_| ())?;
                setup.user = text(&me["data"][0], "id").ok_or("Twitch tidak menyebut akunnya")?;
                setup.channel = text(&me["data"][0], "login").unwrap_or_default();
                return Ok(setup);
            }
            if answer["message"] != "authorization_pending" {
                let why = answer["message"].as_str().unwrap_or("tanpa keterangan");
                return Err(format!("Twitch menolak login: {why}"));
            }
        }
        Err("Halaman izin Twitch tidak dijawab sampai kodenya habis.".into())
    }

    fn keep(&self, answer: &Value) -> Option<String> {
        let token = answer["access_token"].as_str()?;
        let until = util::now() + answer["expires_in"].as_i64().unwrap_or(3600) - 60;
        *self.token.lock().unwrap() = Some((token.into(), until));
        answer["refresh_token"].as_str().map(Into::into)
    }

    fn token(&self, setup: &Setup, save: impl Fn(String)) -> Result<String, String> {
        // Kunci lamanya hanya bisa ditukar sekali, jadi dua thread tidak boleh menukar bersamaan.
        static ONE: Mutex<()> = Mutex::new(());
        let _one = ONE.lock().unwrap();
        if let Some((token, until)) = &*self.token.lock().unwrap()
            && util::now() < *until
        {
            return Ok(token.clone());
        }
        let fields = [
            ("client_id", setup.client.as_str()),
            ("grant_type", "refresh_token"),
            ("refresh_token", &setup.refresh),
        ];
        let reply = http::post_form(&format!("{}/token", self.id), &fields)?;
        match self.keep(&reply.json()?) {
            Some(refresh) => save(refresh),
            None if reply.status < 500 => return Err(LOGIN_AGAIN.into()),
            None => return Err(format!("Twitch menjawab {}", reply.status)),
        }
        Ok(self.token.lock().unwrap().as_ref().map(|t| t.0.clone()).unwrap_or_default())
    }

    fn ask(
        &self,
        setup: &Setup,
        method: &str,
        path: &str,
        body: Option<Value>,
        save: impl Fn(String),
    ) -> Result<Value, String> {
        let bearer = format!("Bearer {}", self.token(setup, save)?);
        let headers = [
            ("Authorization", bearer.as_str()),
            ("Client-Id", &setup.client),
            ("Content-Type", "application/json"),
        ];
        let body = body.map(|b| b.to_string()).unwrap_or_default();
        let reply = http::send(method, &format!("{}/{path}", self.api), &headers, body.as_bytes())?;
        match reply.status {
            200..=299 => Ok(reply.json().unwrap_or_default()),
            401 => {
                *self.token.lock().unwrap() = None;
                Err(LOGIN_AGAIN.into())
            }
            status => {
                let answer = reply.json().unwrap_or_default();
                let why = answer["message"].as_str().filter(|m| !m.is_empty());
                Err(why.map_or(format!("Twitch menjawab {status}"), |m| {
                    format!("Twitch menolak: {m}")
                }))
            }
        }
    }

    pub fn run(&self, setup: &Setup, what: &Command, save: impl Fn(String)) -> Result<(), String> {
        if setup.refresh.is_empty() {
            return Err(NEEDS_LOGIN.into());
        }
        let me = &setup.user;
        let (method, path, body) = match what {
            Command::Say { text } => {
                let body = json!({ "broadcaster_id": me, "sender_id": me, "message": text });
                ("POST", "chat/messages".into(), Some(body))
            }
            Command::Clip => ("POST", format!("clips?broadcaster_id={me}"), None),
            Command::Marker { text } => {
                let note: String = text.chars().take(140).collect();
                (
                    "POST",
                    "streams/markers".into(),
                    Some(json!({ "user_id": me, "description": note })),
                )
            }
            Command::Title { text } => {
                ("PATCH", format!("channels?broadcaster_id={me}"), Some(json!({ "title": text })))
            }
            Command::Ad { set } => {
                let body = json!({ "broadcaster_id": me, "length": (*set).clamp(30, 180) });
                ("POST", "channels/commercial".into(), Some(body))
            }
            Command::Mode { which, to } => {
                let field = match which.as_str() {
                    "slow" => "slow_mode",
                    "followers" => "follower_mode",
                    "members" => "subscriber_mode",
                    "emotes" => "emote_mode",
                    _ => return Err("mode chat ini tidak dikenal".into()),
                };
                let path = format!("chat/settings?broadcaster_id={me}&moderator_id={me}");
                ("PATCH", path, Some(json!({ field: to })))
            }
            Command::Clear => {
                ("DELETE", format!("moderation/chat?broadcaster_id={me}&moderator_id={me}"), None)
            }
        };
        let answer = self.ask(setup, method, &path, body, save)?;
        // Pesan yang ditahan tetap dijawab "berhasil", alasannya ada di dalam.
        match answer["data"][0]["drop_reason"]["message"].as_str() {
            Some(why) => Err(format!("Twitch menahan pesannya: {why}")),
            None => Ok(()),
        }
    }
}

/// Penonton, judul, dan pengikut terbaru.
pub fn watch(job: &Job, store: &Store) {
    job.keep(|| {
        let setup = job.live.setup.lock().unwrap().twitch.clone();
        look(job, &job.live.twitch, &setup, |refresh| job.live.keep_refresh(store, refresh))
    });
}

fn look(
    job: &Job,
    access: &Access,
    setup: &Setup,
    save: impl Fn(String),
) -> Result<Duration, String> {
    let me = &setup.user;
    let stream = access.ask(setup, "GET", &format!("streams?user_id={me}"), None, &save)?;
    let stream = &stream["data"][0];
    let followers = format!("channels/followers?broadcaster_id={me}&first=5");
    let followers = access.ask(setup, "GET", &followers, None, &save)?;
    let known = job.state_followers();
    job.channel(|c| {
        c.live = stream["type"] == "live";
        c.viewers = stream["viewer_count"].as_i64();
        c.title = stream["title"].as_str().unwrap_or_default().into();
        c.followers = followers["total"].as_i64();
    });
    // Saat baru tersambung, yang sudah lama mengikuti tidak dianggap baru.
    if known {
        for one in followers["data"].as_array().into_iter().flatten().rev() {
            let at = one["followed_at"].as_str().and_then(util::unix_time).unwrap_or_default();
            if at < util::now() - 60 * 60 {
                continue;
            }
            job.say(Message {
                id: format!("ikut-{}", one["user_id"].as_str().unwrap_or_default()),
                kind: "follow",
                name: one["user_name"].as_str().unwrap_or_default().into(),
                text: "mulai mengikuti".into(),
                at: at * 1000,
                ..Default::default()
            });
        }
    }
    Ok(LOOK)
}

impl Job {
    fn state_followers(&self) -> bool {
        let board = self.live.board.lock().unwrap();
        board.channels.get(self.from).is_some_and(|c| c.followers.is_some())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        http::tests::{echo, serve},
        live::tests::job,
    };
    use std::cell::RefCell;

    #[test]
    fn nama_channel_dari_alamat() {
        assert_eq!(channel("https://www.twitch.tv/Warung_Kopi/").unwrap(), "warung_kopi");
        assert_eq!(channel("@Dina").unwrap(), "dina");
        assert!(channel("dina\r\nJOIN #lain").is_err());
    }

    #[test]
    fn chat_dibaca_dari_server() {
        let job = job("twitch");
        let lines = [
            "@badges=broadcaster/1,subscriber/6;color=#FF7F50;display-name=Dina;id=a1;tmi-sent-ts=1000 \
             :dina!dina@dina.tmi.twitch.tv PRIVMSG #warung :halo semua: apa kabar",
            "@badges=;bits=100;color=;display-name=;id=a2;tmi-sent-ts=2000 :rio!rio@x PRIVMSG #warung :mantap",
            "@display-name=Tono;id=a3;msg-id=resub;system-msg=Tono\\ssubscribed\\sfor\\s3\\smonths!;tmi-sent-ts=3000 \
             :tmi.twitch.tv USERNOTICE #warung :lanjut terus",
            "@id=a4;display-name=Spam;tmi-sent-ts=4000 :spam!s@x PRIVMSG #warung :beli pengikut\r\n\
             @target-msg-id=a4 :tmi.twitch.tv CLEARMSG #warung :beli pengikut",
            "@id=a5;display-name=Rusuh;tmi-sent-ts=5000 :rusuh!s@x PRIVMSG #warung :kasar",
            ":tmi.twitch.tv CLEARCHAT #warung :rusuh",
            "RECONNECT",
        ];
        let socket = Socket::open(&echo(lines.map(Into::into).into()), &[], QUIET).unwrap();
        assert_eq!(read(&job, socket, "warung"), Ok(Duration::ZERO));
        let first = job.message(0);
        assert_eq!((first.name.as_str(), first.badge), ("Dina", Some("owner")));
        assert_eq!(
            (first.text.as_str(), first.color.as_deref()),
            ("halo semua: apa kabar", Some("#FF7F50"))
        );
        let second = job.message(1);
        assert_eq!((second.name.as_str(), second.kind), ("rio", "money"));
        assert_eq!(second.amount.as_deref(), Some("100 bits"));
        let third = job.message(2);
        assert_eq!(
            (third.kind, third.text.as_str()),
            ("member", "Tono subscribed for 3 months! lanjut terus")
        );
        assert_eq!(job.seen().len(), 3);
    }

    fn access(url: &str) -> Access {
        Access { id: url.into(), api: url.into(), ..Default::default() }
    }

    #[test]
    fn login_kode_lalu_perintah() {
        let start = json!({ "device_code": "alat", "interval": 0, "expires_in": 60,
            "verification_uri": "https://www.twitch.tv/activate?device-code=ABCD" });
        let (url, server) = serve(vec![
            (200, start.to_string()),
            (400, json!({ "status": 400, "message": "authorization_pending" }).to_string()),
            (
                200,
                json!({ "access_token": "t1", "refresh_token": "r1", "expires_in": 0 }).to_string(),
            ),
            (
                200,
                json!({ "access_token": "t2", "refresh_token": "r2", "expires_in": 9000 })
                    .to_string(),
            ),
            (200, json!({ "data": [{ "id": "77", "login": "warung" }] }).to_string()),
            (202, json!({ "data": [{ "id": "klip" }] }).to_string()),
            (404, json!({ "message": "The broadcaster is not live" }).to_string()),
        ]);
        let access = access(&url);
        let page = RefCell::new(String::new());
        let setup = access
            .log_in("klien", |link| {
                page.replace(link.into());
                Ok(())
            })
            .unwrap();
        assert!(page.borrow().contains("device-code=ABCD"));
        assert_eq!((setup.channel.as_str(), setup.user.as_str()), ("warung", "77"));
        access.run(&setup, &Command::Clip, |_| ()).unwrap();
        let refused = access.run(&setup, &Command::Marker { text: "lucu".into() }, |_| ());
        assert_eq!(refused, Err("Twitch menolak: The broadcaster is not live".into()));
        let seen = server.join().unwrap();
        assert!(seen[3].contains("refresh_token=r1"));
        assert!(
            seen[5].starts_with("POST /clips?broadcaster_id=77") && seen[5].contains("Bearer t2")
        );
        assert!(seen[6].contains(r#""description":"lucu""#));
        assert_eq!(access.run(&Setup::default(), &Command::Clip, |_| ()), Err(NEEDS_LOGIN.into()));
    }

    #[test]
    fn penonton_dan_pengikut_baru() {
        let new = util::utc_text(util::now() - 5);
        let person = |id: &str, name: &str, at: &str| json!({ "user_id": id, "user_name": name, "followed_at": at });
        let old = person("1", "Lama", "2024-01-01T00:00:00Z");
        let live =
            json!({ "data": [{ "type": "live", "viewer_count": 41, "title": "Valhalla lagi" }] });
        let (url, server) = serve(vec![
            (
                200,
                json!({ "access_token": "t", "refresh_token": "baru", "expires_in": 9000 })
                    .to_string(),
            ),
            (200, live.to_string()),
            (200, json!({ "total": 10, "data": [old] }).to_string()),
            (200, json!({ "data": [] }).to_string()),
            (200, json!({ "total": 11, "data": [person("2", "Sari", &new), old] }).to_string()),
        ]);
        let (job, access) = (job("twitch"), access(&url));
        let setup = Setup { user: "77".into(), refresh: "lama".into(), ..Default::default() };
        let saved = RefCell::new(Vec::new());
        let save = |refresh| saved.borrow_mut().push(refresh);
        look(&job, &access, &setup, save).unwrap();
        assert_eq!((job.state().viewers, job.state().followers), (Some(41), Some(10)));
        assert!(job.seen().is_empty());
        look(&job, &access, &setup, save).unwrap();
        assert_eq!((job.state().live, job.state().viewers), (false, None));
        assert_eq!(job.seen(), [("Sari".to_string(), "mulai mengikuti".to_string())]);
        assert_eq!(*saved.borrow(), ["baru"]);
        server.join().unwrap();
    }

    /// Menyambung ke Twitch sungguhan sebagai tamu, tanpa akun.
    #[test]
    #[ignore]
    fn server_twitch_menerima_tamu() {
        let socket = Socket::open(IRC, &[], Duration::from_secs(15)).unwrap();
        socket.send("CAP REQ :twitch.tv/tags twitch.tv/commands").unwrap();
        socket.send("NICK justinfan48213").unwrap();
        socket.send("JOIN #twitch").unwrap();
        let mut all = String::new();
        while !all.contains("ROOMSTATE") {
            all.push_str(&socket.receive().unwrap());
        }
        println!("{all}");
    }
}

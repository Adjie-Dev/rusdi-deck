//! Chat dan penonton dari beberapa platform sekaligus. Hanya tersambung selagi ada yang melihat.

mod kick;
mod rumble;
mod twitch;
mod youtube;

use crate::{
    dpapi,
    google::{Login, Service},
    http::Socket,
    hub::Hub,
    store::Store,
    util,
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, VecDeque},
    sync::{
        Arc, Condvar, Mutex,
        atomic::{AtomicBool, Ordering},
    },
    time::Duration,
};
use tokio::sync::Notify;

pub const KIND: &str = "chat";
pub const VARS: [&str; 9] = [
    "live_penonton",
    "live_penonton_twitch",
    "live_penonton_youtube",
    "live_penonton_kick",
    "live_penonton_rumble",
    "live_judul",
    "live_pengikut",
    "live_pengikut_baru",
    "live_chat",
];
const FILE: &str = "live.json";
const KEPT: usize = 60;
const LOOK: Duration = Duration::from_secs(5);
/// Chat yang ramai dikumpulkan dulu sebelum dikirim ke layar.
const GATHER: Duration = Duration::from_millis(200);
const FIRST_PAUSE: Duration = Duration::from_secs(3);
const LONGEST_PAUSE: Duration = Duration::from_secs(120);
const STACK: usize = 256 * 1024;

#[derive(Serialize, Deserialize, Clone, Default, PartialEq)]
#[serde(default)]
struct Setup {
    twitch: twitch::Setup,
    kick: kick::Setup,
    /// Alamat API pribadi dari Rumble. Kuncinya ada di dalam alamat itu.
    rumble: String,
}

#[derive(Serialize, Deserialize)]
struct Saved {
    sealed: String,
}

#[derive(Serialize, Clone, Default, PartialEq, Debug)]
struct Channel {
    live: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    viewers: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    followers: Option<i64>,
    #[serde(skip_serializing_if = "String::is_empty")]
    title: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    problem: Option<String>,
}

#[derive(Serialize, Clone, Default, PartialEq, Debug)]
struct Message {
    id: String,
    from: &'static str,
    /// `chat`, `money`, `member`, `follow`, `raid`.
    kind: &'static str,
    name: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    color: Option<String>,
    /// `owner`, `mod`, `vip`, `member`.
    #[serde(skip_serializing_if = "Option::is_none")]
    badge: Option<&'static str>,
    text: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    amount: Option<String>,
    at: i64,
}

#[derive(Default)]
struct Board {
    channels: BTreeMap<&'static str, Channel>,
    messages: VecDeque<Message>,
    follower: Option<String>,
}

/// Dipegang tiap thread platform. Menunggu lewat sini supaya bisa langsung dihentikan.
struct Job {
    live: Arc<Live>,
    from: &'static str,
    over: AtomicBool,
    bell: (Mutex<()>, Condvar),
    socket: Mutex<Option<Arc<Socket>>>,
}

impl Job {
    fn over(&self) -> bool {
        self.over.load(Ordering::Acquire)
    }

    /// `false` kalau disuruh berhenti.
    fn wait(&self, time: Duration) -> bool {
        let bell = self.bell.0.lock().unwrap();
        let _ = self.bell.1.wait_timeout_while(bell, time, |()| !self.over());
        !self.over()
    }

    fn stop(&self) {
        {
            let _bell = self.bell.0.lock().unwrap();
            self.over.store(true, Ordering::Release);
        }
        self.bell.1.notify_all();
        if let Some(socket) = self.socket.lock().unwrap().take() {
            socket.close();
        }
    }

    /// Soket yang ikut ditutup saat dihentikan.
    fn hold(&self, socket: Socket) -> Arc<Socket> {
        let socket = Arc::new(socket);
        *self.socket.lock().unwrap() = Some(socket.clone());
        if self.over() {
            socket.close();
        }
        socket
    }

    fn channel(&self, change: impl FnOnce(&mut Channel)) {
        if self.over() {
            return;
        }
        let mut board = self.live.board.lock().unwrap();
        let channel = board.channels.entry(self.from).or_default();
        let before = channel.clone();
        change(channel);
        if *channel != before {
            self.live.changed.notify_one();
        }
    }

    fn say(&self, mut message: Message) {
        message.from = self.from;
        let mut board = self.live.board.lock().unwrap();
        if self.over() || board.messages.iter().any(|m| m.from == self.from && m.id == message.id) {
            return;
        }
        if message.kind == "follow" {
            board.follower = Some(message.name.clone());
        }
        let place = board.messages.iter().rposition(|m| m.at <= message.at).map_or(0, |i| i + 1);
        board.messages.insert(place, message);
        if board.messages.len() > KEPT {
            board.messages.pop_front();
        }
        self.live.changed.notify_one();
    }

    /// Pesan yang dihapus moderator hilang juga dari layar.
    fn remove(&self, gone: impl Fn(&Message) -> bool) {
        let mut board = self.live.board.lock().unwrap();
        board.messages.retain(|m| m.from != self.from || !gone(m));
        self.live.changed.notify_one();
    }

    /// Menjalankan `work` terus, dengan jeda yang makin panjang kalau gagal terus.
    fn keep(&self, mut work: impl FnMut() -> Result<Duration, String>) {
        let mut pause = FIRST_PAUSE;
        while !self.over() {
            let rest = match work() {
                Ok(rest) => {
                    self.channel(|c| c.problem = None);
                    pause = FIRST_PAUSE;
                    rest
                }
                Err(_) if self.over() => return,
                Err(e) => {
                    crate::log!("{}: {e}", self.from);
                    self.channel(|c| c.problem = Some(e));
                    let now = pause;
                    pause = (pause * 2).min(LONGEST_PAUSE);
                    now
                }
            };
            self.wait(rest);
        }
    }
}

pub struct Live {
    setup: Mutex<Setup>,
    board: Mutex<Board>,
    youtube: Login,
    twitch: twitch::Access,
    changed: Notify,
    wake: Notify,
    /// Setelan berubah, jadi semua sambungan dibuat ulang.
    renew: AtomicBool,
}

impl Live {
    pub fn open(store: &Store) -> Arc<Self> {
        let setup = store.read::<Saved>(FILE).and_then(|saved| {
            let raw = dpapi::unprotect(&util::from_hex(&saved.sealed)?)?;
            serde_json::from_slice(&raw).ok()
        });
        let service = Service::new("YouTube", youtube::SCOPE, "youtube.json");
        Arc::new(Self::new(setup.unwrap_or_default(), Login::open(store, service)))
    }

    fn new(setup: Setup, youtube: Login) -> Self {
        Self {
            setup: Mutex::new(setup),
            board: Mutex::default(),
            youtube,
            twitch: twitch::Access::default(),
            changed: Notify::new(),
            wake: Notify::new(),
            renew: AtomicBool::new(false),
        }
    }

    pub fn look(&self) {
        self.wake.notify_one();
    }

    fn change(&self, store: &Store, change: impl FnOnce(&mut Setup)) -> Result<(), String> {
        let mut setup = self.setup.lock().unwrap();
        change(&mut setup);
        let raw = serde_json::to_vec(&*setup).map_err(|e| e.to_string())?;
        let sealed = dpapi::protect(&raw).ok_or("Windows gagal mengenkripsi kuncinya")?;
        store.write(FILE, &Saved { sealed: util::to_hex(&sealed) }).map_err(|e| e.to_string())?;
        drop(setup);
        self.restart();
        Ok(())
    }

    fn restart(&self) {
        self.renew.store(true, Ordering::Relaxed);
        self.wake.notify_one();
    }

    /// Yang ditampilkan di Pengaturan. Kuncinya sendiri tidak ikut dikirim.
    pub fn summary(&self) -> Value {
        let setup = self.setup.lock().unwrap();
        json!({
            "twitch": { "channel": setup.twitch.channel, "login": !setup.twitch.refresh.is_empty() },
            "youtube": self.youtube.connected(),
            "kick": { "channel": setup.kick.channel },
            "rumble": !setup.rumble.is_empty(),
        })
    }

    /// Menyimpan setelan satu platform. Isian kosong berarti platform itu dilepas.
    pub fn set(&self, store: &Store, from: &str, fields: &Value) -> Result<(), String> {
        let field = |name: &str| fields[name].as_str().unwrap_or_default().trim().to_string();
        match from {
            "twitch" => {
                let channel = twitch::channel(&field("channel"))?;
                self.change(store, |s| {
                    // Nama lain berarti login yang lama bukan untuk channel ini lagi.
                    if channel != s.twitch.channel {
                        s.twitch = twitch::Setup { channel, ..Default::default() };
                    }
                })
            }
            "kick" => {
                let new = kick::Setup {
                    channel: kick::channel(&field("channel")),
                    client: field("client"),
                    secret: field("secret"),
                };
                if !new.channel.is_empty() {
                    kick::check(&new)?;
                }
                self.change(store, |s| s.kick = new)
            }
            "rumble" => {
                let url = field("url");
                if !url.is_empty() {
                    rumble::check(&url)?;
                }
                self.change(store, |s| s.rumble = url)
            }
            _ => Err("platform ini belum didukung".into()),
        }
    }

    /// Membuka halaman izin di browser dan menunggu sampai disetujui.
    pub fn log_in(
        &self,
        store: &Store,
        from: &str,
        client: &str,
        file: Option<Vec<u8>>,
        browse: impl Fn(&str) -> Result<(), String>,
    ) -> Result<(), String> {
        if from == "youtube" {
            let file = file.ok_or("Pilih dulu berkas OAuth client dari Google Cloud.")?;
            self.youtube.log_in(store, &file, browse)?;
            self.restart();
            return Ok(());
        }
        let new = self.twitch.log_in(client.trim(), browse)?;
        self.change(store, |s| s.twitch = new)
    }

    pub fn log_out(&self, store: &Store, from: &str) -> Result<(), String> {
        match from {
            "youtube" => {
                self.youtube.log_out(store)?;
                self.restart();
                Ok(())
            }
            "twitch" => {
                self.twitch.forget();
                self.change(store, |s| {
                    s.twitch =
                        twitch::Setup { channel: s.twitch.channel.clone(), ..Default::default() }
                })
            }
            "kick" => self.change(store, |s| s.kick = kick::Setup::default()),
            _ => self.change(store, |s| s.rumble.clear()),
        }
    }

    /// Perintah untuk channel Twitch milik sendiri.
    pub fn twitch(&self, store: &Store, what: &twitch::Command) -> Result<(), String> {
        let setup = self.setup.lock().unwrap().twitch.clone();
        self.twitch.run(&setup, what, |refresh| self.keep_refresh(store, refresh))
    }

    /// Twitch mengganti kunci lamanya setiap kali dipakai, jadi yang baru harus disimpan.
    fn keep_refresh(&self, store: &Store, refresh: String) {
        let renew = self.renew.load(Ordering::Relaxed);
        if let Err(e) = self.change(store, |s| s.twitch.refresh = refresh) {
            crate::log!("kunci Twitch gagal disimpan: {e}");
        }
        self.renew.store(renew, Ordering::Relaxed);
    }

    fn state(&self) -> Value {
        let board = self.board.lock().unwrap();
        if board.channels.is_empty() {
            return json!({ "empty": true });
        }
        json!({ "channels": board.channels, "messages": board.messages })
    }
}

type Work = Box<dyn FnOnce(&Job) + Send>;

fn start(live: &Arc<Live>, store: &Store) -> Vec<Arc<Job>> {
    let setup = live.setup.lock().unwrap().clone();
    let mut jobs: Vec<(&'static str, Work)> = Vec::new();
    if !setup.twitch.channel.is_empty() {
        let twitch = setup.twitch.clone();
        jobs.push(("twitch", Box::new(move |job| twitch::chat(job, &twitch))));
        if !setup.twitch.refresh.is_empty() {
            let store = store.clone();
            jobs.push(("twitch", Box::new(move |job| twitch::watch(job, &store))));
        }
    }
    if live.youtube.connected() {
        jobs.push(("youtube", Box::new(youtube::run)));
    }
    if !setup.kick.channel.is_empty() {
        jobs.push(("kick", Box::new(move |job| kick::run(job, &setup.kick))));
    }
    if !setup.rumble.is_empty() {
        jobs.push(("rumble", Box::new(move |job| rumble::run(job, &setup.rumble))));
    }
    let begin = |(from, work): (&'static str, Work)| {
        let job = Arc::new(Job {
            live: live.clone(),
            from,
            over: AtomicBool::new(false),
            bell: Default::default(),
            socket: Mutex::default(),
        });
        let mine = job.clone();
        live.board.lock().unwrap().channels.entry(from).or_default();
        let thread = std::thread::Builder::new().name(from.into()).stack_size(STACK);
        thread.spawn(move || work(&mine)).ok().map(|_| job)
    };
    jobs.into_iter().filter_map(begin).collect()
}

pub async fn watch(hub: Arc<Hub>) -> std::io::Result<()> {
    let live = &hub.live;
    let mut jobs: Vec<Arc<Job>> = Vec::new();
    let mut running = false;
    loop {
        tokio::select! {
            () = live.changed.notified() => {
                tokio::time::sleep(GATHER).await;
                if running {
                    publish(&hub);
                }
                continue;
            }
            () = live.wake.notified() => {}
            () = tokio::time::sleep(LOOK) => {}
        }
        let wanted = hub.feeds.wanted(KIND) || hub.uses_prefix("live");
        let renew = live.renew.swap(false, Ordering::Relaxed);
        if running && (!wanted || renew) {
            jobs.drain(..).for_each(|job| job.stop());
            *live.board.lock().unwrap() = Board::default();
            running = false;
        }
        if wanted && !running {
            jobs = start(live, &hub.store);
            running = true;
            publish(&hub);
        }
    }
}

fn publish(hub: &Hub) {
    hub.feed(KIND, hub.live.state());
    if !hub.uses_prefix("live") {
        return;
    }
    let board = hub.live.board.lock().unwrap();
    for (name, value) in values(&board) {
        match value {
            Some(value) => hub.vars.set(name, value),
            None => hub.vars.remove(name),
        }
    }
}

fn values(board: &Board) -> [(&'static str, Option<Value>); 9] {
    let channels = || board.channels.values();
    let viewers = |from: &str| board.channels.get(from)?.viewers.map(Value::from);
    let sum = |of: fn(&Channel) -> Option<i64>| {
        channels().filter_map(of).reduce(|a, b| a + b).map(Value::from)
    };
    let title = channels().find(|c| c.live && !c.title.is_empty()).map(|c| c.title.clone().into());
    let chat = board.messages.iter().rfind(|m| m.kind == "chat");
    [
        (VARS[0], sum(|c| c.viewers)),
        (VARS[1], viewers("twitch")),
        (VARS[2], viewers("youtube")),
        (VARS[3], viewers("kick")),
        (VARS[4], viewers("rumble")),
        (VARS[5], title),
        (VARS[6], sum(|c| c.followers)),
        (VARS[7], board.follower.clone().map(Value::from)),
        (VARS[8], chat.map(|m| format!("{}: {}", m.name, m.text).into())),
    ]
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Papan kosong dengan satu platform, untuk menguji pembacanya tanpa thread.
    pub(super) fn job(from: &'static str) -> Arc<Job> {
        job_for(from, Login::new(Service::new("YouTube", youtube::SCOPE, "youtube.json")))
    }

    fn job_for(from: &'static str, youtube: Login) -> Arc<Job> {
        Arc::new(Job {
            live: Arc::new(Live::new(Setup::default(), youtube)),
            from,
            over: AtomicBool::new(false),
            bell: Default::default(),
            socket: Mutex::default(),
        })
    }

    impl Job {
        pub(super) fn seen(&self) -> Vec<(String, String)> {
            let board = self.live.board.lock().unwrap();
            board.messages.iter().map(|m| (m.name.clone(), m.text.clone())).collect()
        }

        pub(super) fn message(&self, i: usize) -> Message {
            self.live.board.lock().unwrap().messages[i].clone()
        }

        pub(super) fn state(&self) -> Channel {
            self.live.board.lock().unwrap().channels.get(self.from).cloned().unwrap_or_default()
        }
    }

    fn said(id: &str, at: i64) -> Message {
        Message {
            id: id.into(),
            kind: "chat",
            name: "Dina".into(),
            text: id.into(),
            at,
            ..Default::default()
        }
    }

    #[test]
    fn pesan_urut_waktu_tanpa_kembar() {
        let job = job("twitch");
        for (id, at) in [("b", 20), ("a", 10), ("b", 20), ("c", 30)] {
            job.say(said(id, at));
        }
        assert_eq!(job.seen().iter().map(|m| m.1.as_str()).collect::<Vec<_>>(), ["a", "b", "c"]);
        (0..100).for_each(|i| job.say(said(&format!("m{i}"), 100 + i)));
        assert_eq!((job.seen().len(), job.seen()[0].1.as_str()), (KEPT, "m40"));
        job.remove(|m| m.id == "m99");
        assert_eq!(job.seen().last().unwrap().1, "m98");
        job.stop();
        job.say(said("telat", 999));
        assert_eq!(job.seen().last().unwrap().1, "m98");
    }

    #[test]
    fn jumlah_penonton_digabung() {
        let mut board = Board::default();
        let channel = |viewers| Channel {
            live: true,
            viewers,
            title: "Main santai".into(),
            ..Default::default()
        };
        board.channels.insert("twitch", channel(Some(12)));
        board.channels.insert("kick", channel(Some(5)));
        board.channels.insert("rumble", channel(None));
        let all = BTreeMap::from(values(&board));
        assert_eq!(all["live_penonton"], Some(json!(17)));
        assert_eq!(all["live_penonton_rumble"], None);
        assert_eq!(all["live_judul"], Some(json!("Main santai")));
        assert!(all.keys().all(|name| VARS.contains(name)));
    }

    #[test]
    fn berhenti_tidak_menunggu_jedanya_habis() {
        let job = job("kick");
        let start = std::time::Instant::now();
        std::thread::scope(|threads| {
            let waiting = threads.spawn(|| job.wait(Duration::from_secs(30)));
            std::thread::sleep(Duration::from_millis(50));
            job.stop();
            assert!(!waiting.join().unwrap());
        });
        assert!(start.elapsed() < Duration::from_secs(2));
    }

    #[test]
    fn kunci_disimpan_terkunci() {
        let store = crate::store::temp_store("live");
        let live = Live::open(&store);
        live.change(&store, |s| {
            s.twitch = twitch::Setup {
                channel: "warung".into(),
                refresh: "rahasia".into(),
                ..Default::default()
            }
        })
        .unwrap();
        let saved = std::fs::read_to_string(store.dir().join(FILE)).unwrap();
        assert!(!saved.contains("rahasia") && !saved.contains("warung"));
        let again = Live::open(&store);
        assert_eq!(again.summary()["twitch"], json!({ "channel": "warung", "login": true }));
        again.log_out(&store, "twitch").unwrap();
        assert_eq!(
            Live::open(&store).summary()["twitch"],
            json!({ "channel": "warung", "login": false })
        );
        let _ = std::fs::remove_dir_all(store.dir());
    }
}

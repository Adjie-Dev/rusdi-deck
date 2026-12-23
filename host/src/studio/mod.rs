//! Rekam dan streaming: OBS Studio atau Streamlabs Desktop, mana pun yang sedang terbuka.
//! Keduanya memakai bentuk keadaan dan perintah yang sama.

mod obs;
mod streamlabs;
mod wire;

use crate::{hub::Hub, util};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    io,
    sync::{Arc, Mutex},
    time::Duration,
};
use tokio::{
    sync::{
        Notify,
        mpsc::{UnboundedReceiver, UnboundedSender, unbounded_channel},
        oneshot,
    },
    time::{Instant, sleep_until, timeout},
};

pub const KIND: &str = "studio";
const VARS: [&str; 9] = [
    "obs_scene",
    "obs_rekam",
    "obs_jeda",
    "obs_live",
    "obs_replay",
    "obs_kamera",
    "obs_rekam_waktu",
    "obs_live_waktu",
    "obs_fps",
];
const RETRY: Duration = Duration::from_secs(5);
/// Satu perubahan sering datang sebagai beberapa kabar sekaligus.
const SETTLE: Duration = Duration::from_millis(40);
const SECOND: Duration = Duration::from_secs(1);

/// `to` yang kosong berarti dibalik dari keadaan sekarang.
#[derive(Clone, Debug, Deserialize, PartialEq)]
#[serde(tag = "do", rename_all = "snake_case")]
pub enum Command {
    Scene {
        name: String,
    },
    Record {
        to: Option<bool>,
    },
    Pause {
        to: Option<bool>,
    },
    Live {
        to: Option<bool>,
    },
    Replay {
        to: Option<bool>,
    },
    SaveReplay,
    Camera {
        to: Option<bool>,
    },
    /// Sumber di sebuah scene. Tanpa scene berarti yang sedang tampil.
    Item {
        scene: Option<String>,
        name: String,
        to: Option<bool>,
    },
    /// `to` yang benar berarti dibisukan.
    Mute {
        name: String,
        to: Option<bool>,
    },
    /// Keras suara 0 sampai 100.
    Volume {
        name: String,
        set: f64,
    },
    Filter {
        source: String,
        name: String,
        to: Option<bool>,
    },
    Text {
        name: String,
        text: String,
    },
    Media {
        name: String,
        what: String,
    },
    Reload {
        name: String,
    },
    Collection {
        name: String,
    },
    Profile {
        name: String,
    },
    StudioMode {
        to: Option<bool>,
    },
    /// Memindah preview ke siaran.
    Cut,
    Chapter,
    Screenshot {
        folder: String,
    },
    /// Permintaan apa pun yang dikenal OBS.
    Raw {
        request: String,
        data: Value,
    },
}

#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct State {
    app: &'static str,
    scene: String,
    scenes: Vec<String>,
    /// Sumber di scene yang sedang tampil, yang paling depan lebih dulu.
    items: Vec<Item>,
    sounds: Vec<Sound>,
    live: bool,
    rec: bool,
    paused: bool,
    /// `None` kalau belum disiapkan di aplikasinya.
    replay: Option<bool>,
    camera: Option<bool>,
    studio_mode: bool,
    /// Kapan mulainya, dalam jam PC (milidetik).
    live_since: i64,
    rec_since: i64,
    /// Lama rekaman selama dijeda, dalam milidetik.
    rec_time: i64,
    fps: Option<f64>,
    /// Bagian gambar siaran yang hilang, dalam persen.
    lost: Option<f64>,
    /// Sisa ruang disk untuk rekaman, dalam GB.
    free: Option<f64>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
struct Item {
    #[serde(skip)]
    id: Value,
    name: String,
    on: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
struct Sound {
    #[serde(skip)]
    id: String,
    name: String,
    volume: f64,
    muted: bool,
}

enum News {
    /// Sesuatu berubah, jadi seluruh keadaannya dibaca ulang.
    Stale,
    Sound {
        name: String,
        volume: Option<f64>,
        muted: Option<bool>,
    },
    Nothing,
}

trait Backend {
    async fn look(&mut self) -> Result<State, String>;
    /// Angka yang berubah terus, hanya dibaca selama merekam atau siaran.
    async fn measure(&mut self, state: &mut State) -> Result<(), String>;
    async fn run(&mut self, command: &Command, state: &State) -> Result<(), String>;
    /// Nama-nama untuk dipilih di editor.
    async fn list(&mut self, what: &str, of: &str) -> Result<Vec<String>, String>;
    /// Harus aman dibatalkan kapan saja.
    async fn next(&mut self) -> Result<News, String>;
}

enum Order {
    Do(Command, oneshot::Sender<Result<(), String>>),
    List(String, String, oneshot::Sender<Result<Vec<String>, String>>),
}

pub struct Studio {
    wake: Notify,
    orders: UnboundedSender<Order>,
    incoming: Mutex<Option<UnboundedReceiver<Order>>>,
}

impl Default for Studio {
    fn default() -> Self {
        let (orders, incoming) = unbounded_channel();
        Self { wake: Notify::new(), orders, incoming: Mutex::new(Some(incoming)) }
    }
}

impl Studio {
    pub fn look(&self) {
        self.wake.notify_one();
    }

    pub async fn run(&self, command: Command) -> Result<(), String> {
        let (reply, answer) = oneshot::channel();
        let _ = self.orders.send(Order::Do(command, reply));
        answer.await.unwrap_or(Err(wire::CLOSED.into()))
    }

    pub async fn list(&self, what: String, of: String) -> Result<Vec<String>, String> {
        let (reply, answer) = oneshot::channel();
        let _ = self.orders.send(Order::List(what, of, reply));
        answer.await.unwrap_or(Err(wire::CLOSED.into()))
    }
}

/// Mengikuti satu aplikasi sampai tertutup atau tidak dibutuhkan lagi.
async fn follow(
    mut app: impl Backend,
    first: &mut Option<Order>,
    orders: &mut UnboundedReceiver<Order>,
    wake: &Notify,
    needed: &dyn Fn() -> bool,
    show: &dyn Fn(&State),
) -> Result<(), String> {
    let mut state = app.look().await?;
    show(&state);
    let mut stale: Option<Instant> = None;
    let mut tick = Instant::now() + SECOND;
    loop {
        if let Some(order) = first.take() {
            match order {
                Order::Do(command, reply) => {
                    let done = app.run(&command, &state).await;
                    if done.is_ok() {
                        stale.get_or_insert(Instant::now() + SETTLE);
                    }
                    let _ = reply.send(done);
                }
                Order::List(what, of, reply) => drop(reply.send(app.list(&what, &of).await)),
            }
            if !needed() {
                return Ok(());
            }
        }
        let busy = state.live || state.rec;
        tokio::select! {
            order = orders.recv() => *first = order,
            news = app.next() => match news? {
                News::Stale => drop(stale.get_or_insert(Instant::now() + SETTLE)),
                News::Sound { name, volume, muted } => {
                    if let Some(sound) = state.sounds.iter_mut().find(|s| s.name == name) {
                        sound.volume = volume.unwrap_or(sound.volume);
                        sound.muted = muted.unwrap_or(sound.muted);
                        show(&state);
                    }
                }
                News::Nothing => {}
            },
            () = sleep_until(stale.unwrap_or(tick)), if stale.is_some() => {
                stale = None;
                let old = std::mem::replace(&mut state, app.look().await?);
                (state.fps, state.lost, state.free) = (old.fps, old.lost, old.free);
                if state != old {
                    show(&state);
                }
            }
            () = sleep_until(tick), if busy => {
                tick = Instant::now() + SECOND;
                app.measure(&mut state).await?;
                show(&state);
            }
            () = wake.notified() => {
                if !needed() {
                    return Ok(());
                }
            }
        }
    }
}

pub async fn watch(hub: Arc<Hub>) -> io::Result<()> {
    let studio = &hub.studio;
    let Some(mut orders) = studio.incoming.lock().unwrap().take() else { return Ok(()) };
    let needed = || hub.feeds.wanted(KIND) || hub.uses_prefix("obs");
    let show = |state: &State| publish(&hub, state);
    let mut first = None;
    loop {
        if !needed() && first.is_none() {
            tokio::select! {
                () = studio.wake.notified() => {}
                order = orders.recv() => first = order,
            }
            continue;
        }
        let ended = match obs::connect().await {
            Ok(Some(app)) => {
                follow(app, &mut first, &mut orders, &studio.wake, &needed, &show).await
            }
            Err(e) => Err(e),
            Ok(None) => match streamlabs::connect() {
                Some(app) => {
                    follow(app, &mut first, &mut orders, &studio.wake, &needed, &show).await
                }
                None => Err(obs::missing()),
            },
        };
        let Err(problem) = ended else { continue };
        crate::log!("studio: {problem}");
        hub.feed(KIND, json!({ "problem": problem }));
        VARS.iter().for_each(|name| hub.vars.remove(name));
        while let Some(order) = first.take().or_else(|| orders.try_recv().ok()) {
            match order {
                Order::Do(_, reply) => drop(reply.send(Err(problem.clone()))),
                Order::List(_, _, reply) => drop(reply.send(Err(problem.clone()))),
            }
        }
        let _ = timeout(RETRY, studio.wake.notified()).await;
    }
}

fn publish(hub: &Hub, state: &State) {
    let set = |name: &str, value: Value| hub.vars.set(name, value);
    set("obs_scene", state.scene.clone().into());
    set("obs_rekam", state.rec.into());
    set("obs_jeda", state.paused.into());
    set("obs_live", state.live.into());
    set("obs_replay", state.replay.unwrap_or_default().into());
    set("obs_kamera", state.camera.unwrap_or_default().into());
    let now = util::now_ms();
    let rec = if state.paused { state.rec_time } else { now - state.rec_since };
    set("obs_rekam_waktu", if state.rec { clock(rec) } else { "0:00".into() }.into());
    let live = if state.live { clock(now - state.live_since) } else { "0:00".into() };
    set("obs_live_waktu", live.into());
    set("obs_fps", state.fps.map(f64::round).into());
    hub.feed(KIND, json!(state));
}

/// `3:25`, atau `1:02:09` untuk yang lebih dari satu jam.
fn clock(ms: i64) -> String {
    let seconds = ms.max(0) / 1000;
    let (h, m, s) = (seconds / 3600, seconds / 60 % 60, seconds % 60);
    if h > 0 { format!("{h}:{m:02}:{s:02}") } else { format!("{m}:{s:02}") }
}

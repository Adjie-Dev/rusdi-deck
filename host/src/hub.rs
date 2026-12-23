use crate::{
    actions::{self, Args, Origin, system},
    agenda::{self, Agenda},
    assets::Assets,
    audio::{Player, Relay, Route},
    automation::Automatic,
    autostart, brightness,
    deck::{self, Deck, Step},
    devices::Devices,
    discord::Discord,
    feeds::Feeds,
    identity::Identity,
    limits::{self, Limits},
    live::Live,
    lyrics::{self, Lyrics},
    metrics::Metrics,
    mixer::{self, Mixer, Need, Report},
    music::{self, Music},
    search::Search,
    sensors::{self, Sensors},
    sounds::{self, Sound},
    store::Store,
    studio::Studio,
    timers::{self, Timers},
    todo::{self, Todo},
    tray, util,
    vars::Vars,
    weather::{self, Place, Weather},
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, BTreeSet},
    path::{Path, PathBuf},
    sync::{
        Arc, Mutex,
        atomic::{AtomicUsize, Ordering},
    },
    time::{Duration, Instant},
};
use tokio::sync::{Notify, broadcast};

const SETTINGS: &str = "settings.json";
const SOUND_PROPS: &str = "sounds.json";
const OWN_VARS: &str = "vars.json";
const KEPT: &str = "kept-sounds.json";
/// Nilai yang diukur host sendiri dan tidak boleh ditimpa aksi.
const MEASURED: [&str; 12] = [
    "cpu",
    "ram",
    "gpu",
    "volume",
    "bisu",
    "aplikasi",
    TO_MIC,
    brightness::VAR,
    timers::VAR,
    todo::VAR,
    PHONE_BATTERY,
    PHONE_CHARGING,
];
const TO_MIC: &str = "suara_ke_mic";
const PHONE_BATTERY: &str = "hp_baterai";
const PHONE_CHARGING: &str = "hp_mengisi";
/// Awalan nilai yang diisi sumber data.
const FEED_VARS: [&str; 8] =
    ["claude_", "codex_", "acara_", "lagu_", "cuaca_", "discord_", "obs_", "live_"];
const LOOK_FOR_SOUNDS: Duration = Duration::from_secs(2);
const MEASURE: Duration = Duration::from_secs(1);
const SEND_VARS: Duration = Duration::from_millis(100);
const NOTE_AGAIN: Duration = Duration::from_secs(3600);

#[derive(Clone, Serialize, Deserialize)]
#[serde(default)]
struct Settings {
    /// `None` mengikuti speaker bawaan Windows.
    speaker: Option<String>,
    volume: f32,
    sounds_dir: Option<PathBuf>,
    /// Tema dan warna pilihan pengguna, dipakai aplikasi PC dan HP.
    look: Args,
    /// `None` berarti di folder data Rusdi Deck.
    backup_dir: Option<PathBuf>,
    lyrics: bool,
    place: Option<Place>,
    /// Soundboard yang ikut terdengar di mic Discord atau game.
    to_mic: Route,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            speaker: None,
            volume: 1.0,
            sounds_dir: None,
            look: Args::new(),
            backup_dir: None,
            lyrics: false,
            place: None,
            to_mic: Route::default(),
        }
    }
}

/// Suara yang dipilih lewat pencarian. Berkasnya tetap di tempat asalnya.
#[derive(Clone, Serialize, Deserialize)]
struct Kept {
    path: String,
    /// Dipakai mengenali berkasnya lagi kalau dipindah.
    size: u64,
}

/// Bagian setelan yang ikut dicadangkan. Izin HP dan kunci login sengaja tidak termasuk.
#[derive(Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Personal {
    look: Args,
    volume: f32,
    sounds: BTreeMap<String, Args>,
    kept: Vec<Kept>,
    vars: BTreeMap<String, Value>,
    todo: todo::Lists,
}

/// Keadaan bersama untuk semua sambungan.
pub struct Hub {
    pub store: Store,
    pub identity: Identity,
    pub host_name: String,
    pub devices: Mutex<Devices>,
    pub editor_key: String,
    pub player: Player,
    pub vars: Arc<Vars>,
    pub feeds: Arc<Feeds>,
    pub limits: Limits,
    pub agenda: Agenda,
    relay: Relay,
    pub discord: Discord,
    pub studio: Studio,
    pub live: Arc<Live>,
    pub music: Music,
    pub lyrics: Arc<Lyrics>,
    pub weather: Weather,
    pub assets: Assets,
    pub timers: Timers,
    pub todo: Todo,
    pub mixer: Mixer,
    pub search: Search,
    /// Dibunyikan tray saat pengguna mau memasang aplikasi di HP.
    pub share: Notify,
    pub sounds_dir: PathBuf,
    deck: Mutex<Deck>,
    /// Variabel yang tampil di deck; yang lain tidak perlu diukur atau dikirim.
    used: Mutex<BTreeSet<String>>,
    automatic: Mutex<Arc<Automatic>>,
    /// Yang ditunggu automation, jadi tetap diukur walau tidak ada layar yang tersambung.
    awaited: Mutex<BTreeSet<String>>,
    sounds: Mutex<Vec<Sound>>,
    kept: Mutex<Vec<Kept>>,
    noted: Mutex<Option<Instant>>,
    /// Tampilan dan volume tiap suara, menurut nama berkasnya.
    sound_props: Mutex<BTreeMap<String, Args>>,
    settings: Mutex<Settings>,
    push: broadcast::Sender<Arc<str>>,
    /// Memberi tahu editor bahwa ada yang perlu dimuat ulang.
    edited: broadcast::Sender<()>,
    connected: Mutex<usize>,
    /// Jendela editor yang sedang terbuka.
    viewers: AtomicUsize,
    own_vars: Mutex<BTreeMap<String, Value>>,
}

impl Hub {
    pub fn new(store: Store, identity: Identity) -> std::io::Result<Self> {
        let settings: Settings = store.read(SETTINGS).unwrap_or_default();
        let push = broadcast::channel::<Arc<str>>(64).0;
        let notify = push.clone();
        let relay = Relay::new(settings.to_mic.clone())?;
        let player = Player::new(settings.speaker.clone(), relay.feed.clone(), move |tile, on| {
            let _ = notify.send(json!({ "t": "sound", "tile": tile, "on": on }).to_string().into());
        })?;
        let sounds_dir = settings.sounds_dir.clone().unwrap_or_else(sounds::default_dir);
        std::fs::create_dir_all(&sounds_dir)?;
        let deck: Deck = store.read(deck::FILE).unwrap_or_else(Deck::starter);
        let automatic = Automatic::of(&deck);
        let own_vars: BTreeMap<String, Value> = store.read(OWN_VARS).unwrap_or_default();
        let vars = Arc::new(Vars::default());
        vars.set(TO_MIC, settings.to_mic.on.into());
        let feeds = Arc::new(Feeds::default());
        let mixer = Mixer::new(mixer_reports(push.clone(), vars.clone(), feeds.clone()))?;
        let lyrics = Arc::new(Lyrics::default());
        let music =
            Music::new(music_reports(push.clone(), vars.clone(), feeds.clone(), lyrics.clone()))?;
        let kept: Vec<Kept> = store.read(KEPT).unwrap_or_default();
        own_vars.iter().for_each(|(name, value)| vars.set(name, value.clone()));
        Ok(Self {
            viewers: AtomicUsize::new(0),
            own_vars: Mutex::new(own_vars),
            vars,
            feeds,
            mixer,
            limits: Limits::default(),
            agenda: Agenda::open(&store),
            relay,
            discord: Discord::open(&store),
            studio: Studio::default(),
            live: Live::open(&store),
            music,
            lyrics,
            weather: Weather::default(),
            assets: Assets::open(&store),
            timers: Timers::default(),
            todo: Todo::open(&store),
            search: Search::default(),
            noted: Mutex::new(None),
            used: Mutex::new(deck.used_vars()),
            awaited: Mutex::new(automatic.vars()),
            automatic: Mutex::new(Arc::new(automatic)),
            share: Notify::new(),
            devices: Mutex::new(Devices::load(&store)),
            deck: Mutex::new(deck),
            sounds: Mutex::new(with_kept(sounds::list(&sounds_dir)?, &kept)),
            kept: Mutex::new(kept),
            host_name: std::env::var("COMPUTERNAME").unwrap_or_else(|_| "PC".into()),
            editor_key: editor_key(),
            connected: Mutex::new(0),
            edited: broadcast::channel(8).0,
            sound_props: Mutex::new(store.read(SOUND_PROPS).unwrap_or_default()),
            settings: Mutex::new(settings),
            sounds_dir,
            player,
            push,
            store,
            identity,
        })
    }

    pub fn subscribe(&self) -> broadcast::Receiver<Arc<str>> {
        self.push.subscribe()
    }

    pub fn broadcast(&self, message: Value) {
        let _ = self.push.send(message.to_string().into());
    }

    /// Mengirim data widget kalau memang berubah.
    pub fn feed(&self, name: &str, data: Value) {
        if self.feeds.set(name, data.clone()) {
            self.broadcast(json!({ "t": "feed", "name": name, "data": data }));
        }
    }

    fn watched(&self) -> bool {
        *self.connected.lock().unwrap() > 0 || self.viewers.load(Ordering::Relaxed) > 0
    }

    /// Ada tombol yang memakai nilai dari sumber ini, misalnya `claude_5jam`.
    pub fn uses_prefix(&self, name: &str) -> bool {
        let uses = |v: &String| v.strip_prefix(name).is_some_and(|rest| rest.starts_with('_'));
        self.watched() && self.used.lock().unwrap().iter().any(uses)
            || self.awaited.lock().unwrap().iter().any(uses)
    }

    pub fn uses(&self, name: &str) -> bool {
        self.watched() && self.used.lock().unwrap().contains(name)
            || self.awaited.lock().unwrap().contains(name)
    }

    pub fn phones(&self) -> usize {
        *self.connected.lock().unwrap()
    }

    pub fn automatic(&self) -> Arc<Automatic> {
        self.automatic.lock().unwrap().clone()
    }

    pub fn script(&self, id: &str) -> Option<Vec<Step>> {
        let deck = self.deck.lock().unwrap();
        deck.scripts.iter().find(|s| s.id == id).map(|s| s.steps.clone())
    }

    /// Yang terlihat di layar atau dipakai deck berubah, jadi sumber datanya diberi tahu.
    pub fn views_changed(&self) {
        let mut vars = self.awaited.lock().unwrap().clone();
        if self.watched() {
            vars.extend(self.used.lock().unwrap().iter().cloned());
        }
        vars.retain(|v| Need::is_var(v));
        self.mixer.look(Need { board: self.feeds.wanted("mixer"), vars });
        if self.feeds.wanted(limits::KIND) {
            self.limits.look();
        }
        if self.feeds.wanted(agenda::KIND) {
            self.agenda.look();
        }
        self.discord.look();
        self.timers.look();
        self.studio.look();
        self.live.look();
        self.music.look(
            self.feeds.wanted(music::KIND)
                || self.feeds.wanted(lyrics::KIND)
                || [music::TITLE, music::ARTIST, music::PLAYING].iter().any(|v| self.uses(v)),
        );
        if self.feeds.wanted(lyrics::KIND) {
            self.lyrics.look();
        }
        if self.feeds.wanted(weather::KIND) {
            self.weather.look();
        }
    }

    pub fn set_to_mic(&self, route: Route) -> Result<(), String> {
        self.settings.lock().unwrap().to_mic = route.clone();
        self.save_settings()?;
        self.vars.set(TO_MIC, route.on.into());
        self.relay.set(route);
        self.state_changed();
        Ok(())
    }

    /// `None` membalik keadaan sekarang.
    pub fn switch_to_mic(&self, on: Option<bool>) -> Result<(), String> {
        let mut route = self.settings.lock().unwrap().to_mic.clone();
        if route.cable.is_none() {
            return Err("Pilih dulu kabel suaranya di Pengaturan, bagian Suara ke mic.".into());
        }
        route.on = on.unwrap_or(!route.on);
        self.set_to_mic(route)
    }

    pub fn lyrics_on(&self) -> bool {
        self.settings.lock().unwrap().lyrics
    }

    pub fn set_lyrics(&self, on: bool) -> Result<(), String> {
        self.settings.lock().unwrap().lyrics = on;
        self.save_settings()?;
        self.lyrics.look();
        self.state_changed();
        Ok(())
    }

    pub fn set_place(&self, place: Place) -> Result<(), String> {
        self.settings.lock().unwrap().place = Some(place);
        self.save_settings()?;
        self.weather.look();
        self.state_changed();
        Ok(())
    }

    /// Kota yang cuacanya perlu diambil. Yang pertama dipakai widget tanpa kota sendiri.
    pub fn places(&self) -> Vec<Place> {
        const MOST: usize = 10;
        let mut places: Vec<Place> =
            self.settings.lock().unwrap().place.clone().into_iter().collect();
        let deck = self.deck.lock().unwrap();
        for tile in deck.profiles.iter().flat_map(|p| &p.folders).flat_map(|f| &f.tiles) {
            if tile.kind != weather::KIND {
                continue;
            }
            let place = tile.props.get("place").cloned().unwrap_or_default();
            if let Ok(place) = serde_json::from_value::<Place>(place)
                && !places.iter().any(|p| p.id == place.id)
            {
                places.push(place);
            }
        }
        places.truncate(MOST);
        places
    }

    pub fn mix(&self, id: &str, set: Option<f64>, mute: Option<bool>) {
        self.mixer.change(id, move |old| system::Volume {
            percent: set.map_or(old.percent, |p| p.clamp(0.0, 100.0).round() as u8),
            muted: mute.unwrap_or(old.muted),
        });
    }

    pub fn welcome(&self) -> String {
        json!({
            "t": "welcome",
            "host": self.host_name,
            "deck": self.deck_for_phone(),
            "look": self.settings.lock().unwrap().look,
            "vars": self.vars.snapshot(&self.used.lock().unwrap()),
        })
        .to_string()
    }

    fn deck_for_phone(&self) -> Value {
        let mut deck = self.deck.lock().unwrap().for_phone();
        let props = self.sound_props.lock().unwrap();
        let sounds = sound_folder(&self.sounds.lock().unwrap(), &props);
        for profile in deck["profiles"].as_array_mut().into_iter().flatten() {
            if let Some(folders) = profile["folders"].as_array_mut() {
                folders.push(sounds.clone());
            }
        }
        deck
    }

    fn deck_changed(&self) {
        let vars = self.vars.snapshot(&self.used.lock().unwrap());
        let look = self.settings.lock().unwrap().look.clone();
        let deck = self.deck_for_phone();
        self.broadcast(json!({ "t": "deck", "deck": deck, "look": look, "vars": vars }));
        let _ = self.edited.send(());
    }

    /// Editor perlu mengambil keadaan terbaru.
    pub fn state_changed(&self) {
        let _ = self.edited.send(());
    }

    pub fn edits(&self) -> broadcast::Receiver<()> {
        self.edited.subscribe()
    }

    /// Semua yang dibutuhkan editor untuk menampilkan pilihan.
    pub fn editor_state(&self) -> Value {
        let props = self.sound_props.lock().unwrap();
        let sounds: Vec<_> = self
            .sounds
            .lock()
            .unwrap()
            .iter()
            .map(|s| {
                let kept = Path::new(&s.file).is_absolute();
                json!({ "file": s.file, "label": s.label, "props": props.get(&s.file), "kept": kept })
            })
            .collect();
        let devices: Vec<_> = self
            .devices
            .lock()
            .unwrap()
            .list()
            .iter()
            .map(|d| json!({ "id": d.id, "name": d.name }))
            .collect();
        let settings = self.settings.lock().unwrap();
        json!({
            "t": "state",
            "version": env!("CARGO_PKG_VERSION"),
            "look": settings.look,
            "loudness": settings.volume,
            "autostart": autostart::enabled(),
            "own_vars": *self.own_vars.lock().unwrap(),
            "online": *self.connected.lock().unwrap(),
            "host": self.host_name,
            "deck": *self.deck.lock().unwrap(),
            "sounds": sounds,
            "calendar": self.agenda.connected(),
            "discord": self.discord.connected(),
            "live": self.live.summary(),
            "lyrics": settings.lyrics,
            "to_mic": settings.to_mic,
            "place": settings.place,
            "assets": self.assets.list(),
            "sounds_dir": self.sounds_dir,
            "devices": devices,
        })
    }

    pub fn save_deck(&self, deck: Deck) -> Result<(), String> {
        deck.check()?;
        self.store.write(deck::FILE, &deck).map_err(|e| e.to_string())?;
        *self.used.lock().unwrap() = deck.used_vars();
        let automatic = Automatic::of(&deck);
        *self.awaited.lock().unwrap() = automatic.vars();
        *self.automatic.lock().unwrap() = Arc::new(automatic);
        *self.deck.lock().unwrap() = deck;
        self.views_changed();
        self.deck_changed();
        Ok(())
    }

    pub fn deck(&self) -> Deck {
        self.deck.lock().unwrap().clone()
    }

    /// Jenis dan isian sebuah widget.
    pub fn tile_props(&self, id: &str) -> Option<(String, Args)> {
        let deck = self.deck.lock().unwrap();
        deck.tile(id).map(|tile| (tile.kind.clone(), tile.props.clone()))
    }

    pub fn personal(&self) -> Personal {
        let settings = self.settings.lock().unwrap();
        Personal {
            look: settings.look.clone(),
            volume: settings.volume,
            sounds: self.sound_props.lock().unwrap().clone(),
            kept: self.kept.lock().unwrap().clone(),
            vars: self.own_vars.lock().unwrap().clone(),
            todo: self.todo.lists(),
        }
    }

    /// Mengganti susunan dan setelan dengan isi sebuah cadangan.
    pub fn restore(&self, deck: Deck, personal: Personal) -> Result<(), String> {
        deck.check()?;
        {
            let mut settings = self.settings.lock().unwrap();
            settings.look = personal.look;
            settings.volume = personal.volume.clamp(0.0, 1.0);
        }
        self.save_settings()?;
        let text = |e: std::io::Error| e.to_string();
        self.store.write(SOUND_PROPS, &personal.sounds).map_err(text)?;
        *self.sound_props.lock().unwrap() = personal.sounds;
        *self.kept.lock().unwrap() = personal.kept;
        self.save_kept().map_err(text)?;
        let old = std::mem::replace(&mut *self.own_vars.lock().unwrap(), personal.vars);
        old.keys().for_each(|name| self.vars.remove(name));
        let vars = self.own_vars.lock().unwrap().clone();
        vars.iter().for_each(|(name, value)| self.vars.set(name, value.clone()));
        self.save_vars(true)?;
        self.todo.replace(&self.store, personal.todo)?;
        todo::show(self);
        self.save_deck(deck)
    }

    pub fn backup_dir(&self) -> Option<PathBuf> {
        self.settings.lock().unwrap().backup_dir.clone()
    }

    pub fn use_backup_dir(&self, dir: Option<PathBuf>) -> Result<(), String> {
        self.settings.lock().unwrap().backup_dir = dir;
        self.save_settings()
    }

    pub fn save_look(&self, look: Args) -> Result<(), String> {
        self.settings.lock().unwrap().look = look;
        self.save_settings()?;
        self.deck_changed();
        Ok(())
    }

    pub fn set_loudness(&self, volume: f32) -> Result<(), String> {
        self.settings.lock().unwrap().volume = volume.clamp(0.0, 1.0);
        self.save_settings()?;
        let _ = self.edited.send(());
        Ok(())
    }

    fn save_settings(&self) -> Result<(), String> {
        let settings = self.settings.lock().unwrap();
        self.store.write(SETTINGS, &*settings).map_err(|e| e.to_string())
    }

    /// Nilai buatan pengguna. Tetap ada setelah PC dinyalakan ulang.
    pub fn set_var(&self, name: &str, value: Value) -> Result<(), String> {
        if name.is_empty() || name.contains(['{', '}']) {
            return Err("nama nilai kosong atau memakai kurung kurawal".into());
        }
        let feed = FEED_VARS.iter().any(|p| name.starts_with(p));
        let sensor = sensors::VARS.iter().any(|(v, _)| *v == name);
        if MEASURED.contains(&name) || Need::is_var(name) || feed || sensor {
            return Err(format!("nilai {name} diukur otomatis, pakai nama lain"));
        }
        self.vars.set(name, value.clone());
        let new = self.own_vars.lock().unwrap().insert(name.into(), value).is_none();
        self.save_vars(new)
    }

    pub fn remove_var(&self, name: &str) -> Result<(), String> {
        self.vars.remove(name);
        let gone = self.own_vars.lock().unwrap().remove(name).is_some();
        self.save_vars(gone)
    }

    fn save_vars(&self, list_changed: bool) -> Result<(), String> {
        let own = self.own_vars.lock().unwrap();
        self.store.write(OWN_VARS, &*own).map_err(|e| e.to_string())?;
        if list_changed {
            let _ = self.edited.send(());
        }
        Ok(())
    }

    pub fn editor_joined(self: &Arc<Self>) -> Viewer {
        self.viewers.fetch_add(1, Ordering::Relaxed);
        Viewer(self.clone())
    }

    pub fn save_sound(&self, file: String, props: Args) -> Result<(), String> {
        {
            let mut all = self.sound_props.lock().unwrap();
            if props.is_empty() {
                all.remove(&file)
            } else {
                all.insert(file, props)
            };
            self.store.write(SOUND_PROPS, &*all).map_err(|e| e.to_string())?;
        }
        self.deck_changed();
        Ok(())
    }

    pub fn remove_device(&self, id: &str) -> Result<(), String> {
        self.devices.lock().unwrap().remove(&self.store, id).map_err(|e| e.to_string())?;
        // HP yang dicabut izinnya langsung diputus, tidak menunggu tersambung ulang.
        self.broadcast(json!({ "t": "removed", "id": id }));
        let _ = self.edited.send(());
        Ok(())
    }

    pub fn refresh_editor(&self) {
        let _ = self.edited.send(());
    }

    /// Berkas yang baru ditaruh di folder langsung jadi tombol, tanpa perlu menyegarkan apa pun.
    pub async fn watch_sounds(&self) -> std::io::Result<()> {
        let changed = || std::fs::metadata(&self.sounds_dir).and_then(|m| m.modified()).ok();
        let mut seen = changed();
        loop {
            tokio::time::sleep(LOOK_FOR_SOUNDS).await;
            let now = changed();
            if now == seen {
                continue;
            }
            seen = now;
            let found = sounds::list(&self.sounds_dir).unwrap_or_default();
            let found = with_kept(found, &self.kept.lock().unwrap());
            let mut sounds = self.sounds.lock().unwrap();
            if *sounds != found {
                *sounds = found;
                drop(sounds);
                self.deck_changed();
            }
        }
    }

    /// Mengukur PC hanya selama ada HP atau editor, dan HP hanya mendapat yang tampil di deck.
    pub async fn watch_system(&self) -> std::io::Result<()> {
        let mut metrics = Metrics::default();
        let mut tick = tokio::time::interval(SEND_VARS);
        let mut measured: Option<Instant> = None;
        let mut sensors: Option<Option<Sensors>> = None;
        loop {
            tick.tick().await;
            let watched = self.viewers.load(Ordering::Relaxed) > 0;
            let mut used = self.awaited.lock().unwrap().clone();
            if self.phones() > 0 {
                used.extend(self.used.lock().unwrap().iter().cloned());
            } else if !watched && used.is_empty() {
                continue;
            }
            let wanted = |name: &str| watched || used.contains(name);
            if measured.is_none_or(|at| at.elapsed() >= MEASURE) {
                measured = Some(Instant::now());
                if wanted("cpu")
                    && let Some(cpu) = metrics.cpu()
                {
                    self.vars.set("cpu", cpu.into());
                }
                if wanted("ram")
                    && let Some(ram) = Metrics::ram()
                {
                    self.vars.set("ram", ram.into());
                }
                if wanted("gpu")
                    && let Some(gpu) = metrics.gpu()
                {
                    self.vars.set("gpu", gpu.into());
                }
                if sensors::VARS.iter().any(|(name, _)| wanted(name)) {
                    if let Some(sensors) = sensors.get_or_insert_with(Sensors::open) {
                        for ((name, _), value) in sensors::VARS.iter().zip(sensors.read()) {
                            self.vars.set(name, value.into());
                        }
                    }
                } else {
                    // Pustaka drivernya dilepas lagi supaya tidak menambah memori.
                    sensors = None;
                }
                if (wanted("volume") || wanted("bisu"))
                    && let Some(volume) = Metrics::volume()
                {
                    self.vars.set("volume", volume.percent.into());
                    self.vars.set("bisu", volume.muted.into());
                }
            }
            let changes = self.vars.take_changes(wanted);
            if !changes.is_empty() {
                self.broadcast(json!({ "t": "vars", "set": changes }));
            }
        }
    }

    pub fn play_file(self: &Arc<Self>, file: &str) -> Result<(), String> {
        let tile = format!("{}{file}", sounds::PREFIX);
        self.play(&tile, file)
    }

    fn play(self: &Arc<Self>, tile: &str, file: &str) -> Result<(), String> {
        // Hanya nama yang memang ada di daftar, jadi HP tidak bisa meminta berkas lain.
        let Some(sound) = self.sounds.lock().unwrap().iter().find(|s| s.file == file).cloned()
        else {
            return Err(format!("{file} tidak ada di folder Soundboard"));
        };
        let own =
            self.sound_props.lock().unwrap().get(file).and_then(|p| p.get("volume")?.as_f64());
        let volume = self.settings.lock().unwrap().volume * (own.unwrap_or(100.0) / 100.0) as f32;
        // Suara hasil pencarian menyimpan alamat lengkap, sisanya ada di folder Soundboard.
        let path = self.sounds_dir.join(&sound.file);
        self.start(tile.into(), path, sound.label, volume);
        Ok(())
    }

    fn start(self: &Arc<Self>, tile: String, path: PathBuf, name: String, volume: f32) {
        let hub = self.clone();
        tokio::task::spawn_blocking(move || {
            let path = if path.is_file() { path } else { hub.follow(&path).unwrap_or(path) };
            if let Err(e) = hub.player.play(tile, path.clone(), volume) {
                crate::log!("{} gagal diputar: {e}", path.display());
                let text = if path.is_file() {
                    format!("{name} tidak bisa diputar")
                } else {
                    format!("{name} sudah tidak ada di PC. Cari lagi suaranya.")
                };
                hub.broadcast(json!({ "t": "notice", "text": text }));
            }
        });
    }

    /// Mencari berkas yang sudah dipindah, lalu memperbaiki semua yang menunjuk ke tempat lamanya.
    fn follow(&self, lost: &Path) -> Option<PathBuf> {
        let old = lost.to_str()?;
        let size = self.kept.lock().unwrap().iter().find(|k| k.path == old)?.size;
        let path = self.search.moved(&self.store, lost, size)?;
        let new = path.to_str()?.to_string();
        crate::log!("{old} pindah ke {new}");
        self.kept.lock().unwrap().iter_mut().filter(|k| k.path == old).for_each(|k| {
            k.path.clone_from(&new);
        });
        let props = self.sound_props.lock().unwrap().remove(old);
        if let Some(props) = props {
            self.sound_props.lock().unwrap().insert(new.clone(), props);
        }
        let deck = {
            let mut deck = self.deck.lock().unwrap();
            deck.rename_sound(old, &new).then(|| deck.clone())
        };
        let saved = self
            .save_kept()
            .and_then(|()| self.store.write(SOUND_PROPS, &*self.sound_props.lock().unwrap()))
            .and_then(|()| deck.map_or(Ok(()), |deck| self.store.write(deck::FILE, &deck)));
        if let Err(e) = saved {
            crate::log!("tempat baru suara gagal disimpan: {e}");
        }
        self.deck_changed();
        Some(path)
    }

    /// Menyimpan daftar suara pilihan dan menyusun ulang isi Soundboard.
    fn save_kept(&self) -> std::io::Result<()> {
        let kept = self.kept.lock().unwrap().clone();
        *self.sounds.lock().unwrap() = with_kept(sounds::list(&self.sounds_dir)?, &kept);
        self.store.write(KEPT, &kept)
    }

    pub fn find_sounds(&self, words: &str, all: bool) -> Value {
        let kept: Vec<_> = self.kept.lock().unwrap().iter().map(|k| k.path.clone()).collect();
        self.search.find(&self.store, words, all, |path| {
            path.parent() == Some(&self.sounds_dir) || kept.iter().any(|k| path == Path::new(k))
        })
    }

    pub fn try_found(self: &Arc<Self>, id: &str) {
        if let Some(found) = self.search.shown(id) {
            let volume = self.settings.lock().unwrap().volume;
            let name = sounds::label(&found.path);
            self.start(format!("cari:{id}"), found.path, name, volume);
        }
    }

    /// Memasukkan hasil pencarian ke Soundboard. Jawabannya nama yang dipakai aksi `sound`.
    pub fn keep_found(&self, id: &str) -> Result<String, String> {
        let found = self.search.shown(id).ok_or("suara itu sudah tidak ada di hasil pencarian")?;
        if found.path.parent() == Some(&self.sounds_dir) {
            return Ok(found.path.file_name().unwrap_or_default().to_string_lossy().into_owned());
        }
        self.keep_path(&found.path, found.size)
    }

    /// Memasukkan berkas suara ke Soundboard tanpa memindahkannya.
    pub fn keep_path(&self, path: &Path, size: u64) -> Result<String, String> {
        let path = path.to_str().ok_or("nama berkasnya tidak bisa dibaca")?.to_string();
        {
            let mut kept = self.kept.lock().unwrap();
            if kept.iter().any(|k| k.path == path) {
                return Ok(path);
            }
            kept.push(Kept { path: path.clone(), size });
        }
        self.save_kept().map_err(|e| e.to_string())?;
        self.deck_changed();
        Ok(path)
    }

    /// Mengeluarkan suara dari Soundboard tanpa menghapus berkasnya.
    pub fn drop_sound(&self, file: &str) -> Result<(), String> {
        self.kept.lock().unwrap().retain(|k| k.path != file);
        self.save_kept().map_err(|e| e.to_string())?;
        self.deck_changed();
        Ok(())
    }

    /// Menyusun catatan suara di semua drive, di thread sendiri karena bisa beberapa menit.
    pub fn note_sounds(self: &Arc<Self>) {
        let mut noted = self.noted.lock().unwrap();
        if noted.is_some_and(|at| at.elapsed() < NOTE_AGAIN) {
            return;
        }
        *noted = Some(Instant::now());
        let hub = self.clone();
        let work = move || hub.search.note(&hub.store);
        if let Err(e) = std::thread::Builder::new().name("catat".into()).spawn(work) {
            crate::log!("suara di PC tidak bisa dicatat: {e}");
        }
    }

    pub fn speaker(&self) -> Option<String> {
        self.settings.lock().unwrap().speaker.clone()
    }

    pub fn use_speaker(&self, id: Option<String>) {
        self.settings.lock().unwrap().speaker = id.clone();
        if let Err(e) = self.save_settings() {
            crate::log!("setelan gagal disimpan: {e}");
        }
        self.player.use_speaker(id);
    }

    /// Baterai HP yang terakhir melapor.
    pub fn note_battery(&self, level: u8, charging: bool) {
        self.vars.set(PHONE_BATTERY, level.min(100).into());
        self.vars.set(PHONE_CHARGING, charging.into());
    }

    pub fn phone_joined(self: &Arc<Self>) -> Presence {
        self.count(|n| n + 1);
        Presence(self.clone())
    }

    fn count(&self, change: impl Fn(usize) -> usize) {
        {
            let mut connected = self.connected.lock().unwrap();
            *connected = change(*connected);
            tray::set_connected(*connected);
        }
        self.views_changed();
        let _ = self.edited.send(());
    }
}

impl Origin {
    pub fn trigger(&self, tile: &str, kind: &str) {
        if let Some(file) = tile.strip_prefix(sounds::PREFIX) {
            if kind == "down"
                && let Err(e) = self.hub.play(tile, file)
            {
                crate::log!("{e}");
            }
            return;
        }
        let steps = {
            let deck = self.hub.deck.lock().unwrap();
            deck.tile(tile).and_then(|t| t.triggers.get(kind)).cloned()
        };
        if let Some(steps) = steps {
            self.run(steps);
        }
    }

    pub fn run(&self, steps: Vec<Step>) {
        tokio::spawn(actions::run(steps, self.clone()));
    }

    /// Slider digeser. `volume` mengatur Windows, nama lain menjadi variabel biasa.
    pub fn slide(&self, tile: &str, value: f64) {
        let var = {
            let deck = self.hub.deck.lock().unwrap();
            deck.tile(tile).and_then(|t| Some(t.props.get("var")?.as_str()?.to_string()))
        };
        let Some(var) = var.filter(|_| value.is_finite()) else { return };
        if var == "volume" {
            let percent = value.clamp(0.0, 100.0).round() as u8;
            tokio::task::spawn_blocking(move || {
                if let Err(e) = system::set_volume(|old| system::Volume { percent, ..old }) {
                    crate::log!("volume gagal diatur: {e}");
                }
            });
        } else if var == brightness::VAR {
            let phone = self.phone.clone();
            tokio::task::spawn_blocking(move || {
                if let Err(e) = brightness::set(value.clamp(0.0, 100.0).round() as u8) {
                    let _ = phone.send(json!({ "t": "notice", "text": e }));
                }
            });
        } else if let Some(id) = mixer::id_of_var(&var) {
            self.hub.mix(&id, Some(value), None);
        }
        self.hub.vars.set(&var, (value.round() as i64).into());
    }
}

fn with_kept(mut sounds: Vec<Sound>, kept: &[Kept]) -> Vec<Sound> {
    let kept = kept
        .iter()
        .map(|k| Sound { label: sounds::label(Path::new(&k.path)), file: k.path.clone() });
    sounds.extend(kept);
    sounds.sort_by_cached_key(|s| s.label.to_lowercase());
    sounds
}

fn music_reports(
    push: broadcast::Sender<Arc<str>>,
    vars: Arc<Vars>,
    feeds: Arc<Feeds>,
    lyrics: Arc<Lyrics>,
) -> impl Fn(music::Report) + Send {
    move |report| match report {
        music::Report::Var(name, value) => {
            vars.set(name, value);
        }
        music::Report::Music(now) => {
            if feeds.set(music::KIND, now.clone()) {
                let message = json!({ "t": "feed", "name": music::KIND, "data": now });
                let _ = push.send(message.to_string().into());
                lyrics.look();
            }
        }
    }
}

fn mixer_reports(
    push: broadcast::Sender<Arc<str>>,
    vars: Arc<Vars>,
    feeds: Arc<Feeds>,
) -> impl Fn(Report) + Send {
    move |report| {
        let feed = |name: &str, data: Value| {
            let changed = feeds.set(name, data.clone());
            changed.then(|| json!({ "t": "feed", "name": name, "data": data }))
        };
        let message = match report {
            Report::Board(board) => feed("mixer", board),
            Report::Icons(icons) => feed("icons", icons),
            Report::Levels(levels) => Some(json!({ "t": "levels", "set": levels })),
            Report::Problem(text) => Some(json!({ "t": "notice", "text": text })),
            Report::Var(name, value) => {
                vars.set(&name, value);
                None
            }
        };
        if let Some(message) = message {
            let _ = push.send(message.to_string().into());
        }
    }
}

/// `flow` berarti HP menata sendiri tombolnya sesuai lebar layar.
fn sound_folder(sounds: &[Sound], own: &BTreeMap<String, Args>) -> Value {
    let tiles: Vec<_> = sounds
        .iter()
        .map(|s| {
            let mut props = own.get(&s.file).cloned().unwrap_or_default();
            props.entry("label").or_insert_with(|| s.label.clone().into());
            json!({
                "id": format!("{}{}", sounds::PREFIX, s.file),
                "kind": "sound",
                "x": 0, "y": 0, "w": 1, "h": 1,
                "props": props,
                "triggers": ["down"],
            })
        })
        .collect();
    json!({ "id": deck::SOUNDBOARD, "name": "Soundboard", "props": { "flow": true }, "tiles": tiles })
}

/// Selama nilai ini hidup, HP dihitung tersambung.
pub struct Presence(Arc<Hub>);

impl Drop for Presence {
    fn drop(&mut self) {
        self.0.count(|n| n - 1);
    }
}

/// Selama nilai ini hidup, ada jendela editor yang melihat nilai PC.
pub struct Viewer(Arc<Hub>);

impl Drop for Viewer {
    fn drop(&mut self) {
        self.0.viewers.fetch_sub(1, Ordering::Relaxed);
    }
}

/// Kunci baru tiap kali jalan. Hanya build debug yang boleh memakai kunci tetap.
fn editor_key() -> String {
    #[cfg(debug_assertions)]
    if let Ok(key) = std::env::var("RUSDI_KEY") {
        return key;
    }
    util::to_hex(&util::random::<16>())
}

//! Lagu yang sedang diputar di aplikasi mana pun, lewat kontrol media Windows.
//! Berjalan di satu thread yang tidur total selama tidak ada yang melihatnya.

use crate::{helper, util};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    path::PathBuf,
    sync::{
        Arc, Mutex,
        mpsc::{Receiver, RecvTimeoutError, Sender, channel},
    },
    time::Duration,
};
use windows::{
    Media::{
        Control::{
            GlobalSystemMediaTransportControlsSession as Session,
            GlobalSystemMediaTransportControlsSessionManager as Manager,
            GlobalSystemMediaTransportControlsSessionMediaProperties as Track,
            GlobalSystemMediaTransportControlsSessionPlaybackStatus as Status,
        },
        MediaPlaybackAutoRepeatMode as Repeat,
    },
    Storage::Streams::{Buffer, DataReader, InputStreamOptions},
    core::Result,
};

pub const KIND: &str = "music";
pub const TITLE: &str = "lagu_judul";
pub const ARTIST: &str = "lagu_artis";
pub const PLAYING: &str = "lagu_main";
/// Awalan nama sampul. Hanya yang terakhir yang disimpan, dan hanya di memori.
pub const COVER: &str = "lagu-";

const REREAD: Duration = Duration::from_millis(700);
/// Waktu untuk aplikasi pemutarnya menjalankan perintah sebelum keadaannya dibaca lagi.
const SETTLE: Duration = Duration::from_millis(150);
/// Selisih posisi yang masih dianggap lagu berjalan normal.
const DRIFT: i64 = 900;
/// Sampul dari browser sering menyusul beberapa saat setelah judulnya.
const COVER_TRIES: u8 = 4;
const LARGE: usize = 400_000;
const LARGEST: u64 = 12_000_000;

#[derive(Clone, Debug, Deserialize, PartialEq)]
#[serde(tag = "do", content = "value", rename_all = "snake_case")]
pub enum Command {
    Toggle,
    Next,
    Previous,
    /// Pindah ke detik tertentu.
    Seek(f64),
    /// Maju atau mundur sekian detik.
    Skip(f64),
    Shuffle,
    Repeat,
    /// Memilih aplikasi kalau ada lebih dari satu yang memutar.
    Use(String),
}

enum Order {
    Look(bool),
    Do(Command),
}

pub enum Report {
    Music(Value),
    Var(&'static str, Value),
}

struct Cover {
    id: String,
    data: Vec<u8>,
}

pub struct Music {
    orders: Sender<Order>,
    cover: Arc<Mutex<Option<Cover>>>,
}

impl Music {
    pub fn new(report: impl Fn(Report) + Send + 'static) -> std::io::Result<Self> {
        let (orders, receiver) = channel();
        let cover = Arc::new(Mutex::new(None));
        let kept = cover.clone();
        std::thread::Builder::new()
            .name("musik".into())
            .spawn(move || run(receiver, report, kept))?;
        Ok(Self { orders, cover })
    }

    pub fn look(&self, needed: bool) {
        let _ = self.orders.send(Order::Look(needed));
    }

    pub fn run(&self, command: Command) {
        let _ = self.orders.send(Order::Do(command));
    }

    pub fn cover(&self, id: &str) -> Option<String> {
        let cover = self.cover.lock().unwrap();
        cover.as_ref().filter(|c| c.id == id).map(|c| util::base64(&c.data))
    }
}

fn run(orders: Receiver<Order>, report: impl Fn(Report), cover: Arc<Mutex<Option<Cover>>>) {
    let mut needed = false;
    let mut watch = Watch::default();
    loop {
        let order = if needed {
            orders.recv_timeout(REREAD)
        } else {
            orders.recv().map_err(|_| RecvTimeoutError::Disconnected)
        };
        match order {
            Ok(Order::Look(on)) if on == needed => continue,
            Ok(Order::Look(on)) => needed = on,
            Ok(Order::Do(command)) => {
                if let Err(e) = watch.run(&command) {
                    crate::log!("musik: {command:?} gagal: {}", e.message());
                }
                std::thread::sleep(SETTLE);
            }
            Err(RecvTimeoutError::Timeout) => {}
            Err(RecvTimeoutError::Disconnected) => return,
        }
        if !needed {
            // Sambungan ke Windows dilepas supaya tidak memakai memori selama tidak dipakai.
            watch = Watch { chosen: watch.chosen.take(), ..Watch::default() };
            *cover.lock().unwrap() = None;
            continue;
        }
        let now = watch.read(&cover).unwrap_or_else(|e| {
            crate::log!("musik tidak terbaca: {}", e.message());
            watch = Watch { chosen: watch.chosen.take(), ..Watch::default() };
            json!({})
        });
        report(Report::Var(TITLE, now["title"].as_str().unwrap_or("").into()));
        report(Report::Var(ARTIST, now["artist"].as_str().unwrap_or("").into()));
        report(Report::Var(PLAYING, now["playing"].as_bool().unwrap_or(false).into()));
        report(Report::Music(now));
    }
}

/// Aplikasi yang terdaftar sebagai pemutar: penandanya, kendalinya, dan sedang berbunyi atau tidak.
type Players = Vec<(String, Session, bool)>;

#[derive(Default)]
struct Watch {
    manager: Option<Manager>,
    /// Aplikasi pilihan pengguna.
    chosen: Option<String>,
    /// Aplikasi yang terakhir tampil, supaya tidak berpindah saat lagunya dijeda.
    last: Option<String>,
    song: String,
    cover: Option<String>,
    cover_tries: u8,
    start: i64,
    sought: Option<Sought>,
}

/// Posisi yang baru diminta. Dipakai sampai aplikasinya sendiri melaporkan posisi barunya.
#[derive(Clone, Copy)]
struct Sought {
    at: i64,
    position: i64,
}

impl Watch {
    fn sessions(&mut self) -> Result<Players> {
        if self.manager.is_none() {
            self.manager = Some(Manager::RequestAsync()?.join()?);
        }
        let mut all = Vec::new();
        for session in self.manager.as_ref().unwrap().GetSessions()? {
            let id = session.SourceAppUserModelId()?.to_string_lossy();
            let playing = session
                .GetPlaybackInfo()
                .and_then(|info| info.PlaybackStatus())
                .is_ok_and(|status| status == Status::Playing);
            all.push((id, session, playing));
        }
        Ok(all)
    }

    fn current(&mut self) -> Result<(Players, Option<usize>)> {
        let all = self.sessions()?;
        let found = pick(
            &all.iter().map(|(id, _, playing)| (id.as_str(), *playing)).collect::<Vec<_>>(),
            self.chosen.as_deref(),
            self.last.as_deref(),
        );
        self.last = found.map(|i| all[i].0.clone());
        Ok((all, found))
    }

    fn run(&mut self, command: &Command) -> Result<()> {
        if let Command::Use(id) = command {
            self.chosen = Some(id.clone());
            return Ok(());
        }
        let (all, Some(at)) = self.current()? else { return Ok(()) };
        let session = &all[at].1;
        let mut sought = None;
        let mut seek = |position: i64| {
            sought = Some(Sought { at: util::now_ms(), position });
            session.TryChangePlaybackPositionAsync(position * 10_000)?.join()
        };
        let taken = match command {
            Command::Toggle => session.TryTogglePlayPauseAsync()?.join()?,
            Command::Next => session.TrySkipNextAsync()?.join()?,
            Command::Previous => session.TrySkipPreviousAsync()?.join()?,
            Command::Seek(to) => seek((to.max(0.0) * 1000.0) as i64)?,
            Command::Skip(by) => {
                let (position, length) = position(session, self.sought)?;
                let end = if length > 0 { length } else { i64::MAX };
                seek((position + (by * 1000.0) as i64).clamp(0, end))?
            }
            Command::Shuffle => {
                let on = session.GetPlaybackInfo()?.IsShuffleActive().and_then(|v| v.Value());
                session.TryChangeShuffleActiveAsync(!on.unwrap_or(false))?.join()?
            }
            Command::Repeat => {
                let mode = session.GetPlaybackInfo()?.AutoRepeatMode().and_then(|v| v.Value());
                let next = match mode.unwrap_or(Repeat::None) {
                    Repeat::None => Repeat::List,
                    Repeat::List => Repeat::Track,
                    _ => Repeat::None,
                };
                session.TryChangeAutoRepeatModeAsync(next)?.join()?
            }
            Command::Use(_) => true,
        };
        // Setelah ganti lagu, posisi lama tidak berlaku lagi.
        self.sought = if taken { sought } else { None };
        if !taken {
            crate::log!("musik: {} menolak {command:?}", app_name(&all[at].0));
        }
        Ok(())
    }

    fn read(&mut self, kept: &Mutex<Option<Cover>>) -> Result<Value> {
        let (all, Some(at)) = self.current()? else { return Ok(json!({})) };
        let (id, session, playing) = &all[at];
        let track = session.TryGetMediaPropertiesAsync()?.join()?;
        let text =
            |value: Result<windows::core::HSTRING>| value.unwrap_or_default().to_string_lossy();
        let title = text(track.Title());
        let artist = text(track.Artist());
        let artist = if artist.is_empty() { text(track.AlbumArtist()) } else { artist };

        let song = format!("{id}\n{title}\n{artist}");
        let new = song != self.song;
        if new {
            (self.song, self.cover, self.cover_tries) = (song, None, COVER_TRIES);
            self.sought = None;
        }
        if self.cover_tries > 0 {
            self.cover_tries -= 1;
            self.take_cover(&track, kept);
        }

        let info = session.GetPlaybackInfo()?;
        let controls = info.Controls()?;
        let can = |value: Result<bool>| value.unwrap_or(false);
        let (position, length) = position(session, self.sought).unwrap_or_default();
        let start = util::now_ms() - position;
        if new || (start - self.start).abs() > DRIFT {
            self.start = start;
        }
        let repeat = match info.AutoRepeatMode().and_then(|v| v.Value()) {
            Ok(Repeat::Track) => "track",
            Ok(Repeat::List) => "list",
            _ => "none",
        };
        let mut now = json!({
            "app": app_name(id),
            "title": title,
            "artist": artist,
            "album": text(track.AlbumTitle()),
            "playing": playing,
            "length": length,
            "cover": self.cover,
            "shuffle": info.IsShuffleActive().and_then(|v| v.Value()).unwrap_or(false),
            "repeat": repeat,
            "can": {
                "next": can(controls.IsNextEnabled()),
                "previous": can(controls.IsPreviousEnabled()),
                "seek": can(controls.IsPlaybackPositionEnabled()),
                "shuffle": can(controls.IsShuffleEnabled()),
                "repeat": can(controls.IsRepeatEnabled()),
            },
            "apps": all.iter().map(|(id, _, playing)| {
                json!({ "id": id, "name": app_name(id), "playing": playing })
            }).collect::<Vec<_>>(),
        });
        // Selama berjalan yang dikirim waktu mulainya, jadi isinya tidak berubah tiap detik.
        if *playing {
            now["start"] = self.start.into();
        } else {
            now["position"] = position.into();
        }
        Ok(now)
    }

    fn take_cover(&mut self, track: &Track, kept: &Mutex<Option<Cover>>) {
        let Some(data) = cover_of(track).ok().filter(|data| !data.is_empty()) else { return };
        let id = format!("{COVER}{}", util::to_hex(&util::sha256(&data)[..8]));
        if self.cover.as_ref().is_some_and(|old| old.starts_with(&id)) {
            return;
        }
        let data = if data.len() > LARGE { smaller(&data).unwrap_or(data) } else { data };
        let ext = if data.starts_with(&[0xFF, 0xD8]) { "jpg" } else { "png" };
        let id = format!("{id}.{ext}");
        self.cover = Some(id.clone());
        *kept.lock().unwrap() = Some(Cover { id, data });
    }
}

/// Pilihan pengguna didahulukan, lalu yang sedang berbunyi, lalu yang terakhir tampil.
fn pick(all: &[(&str, bool)], chosen: Option<&str>, last: Option<&str>) -> Option<usize> {
    let named = |name: Option<&str>| all.iter().position(|(id, _)| Some(*id) == name);
    let loud = |at: &usize| all[*at].1;
    named(chosen)
        .or_else(|| named(last).filter(loud))
        .or_else(|| all.iter().position(|(_, playing)| *playing))
        .or_else(|| named(last))
        .or(if all.is_empty() { None } else { Some(0) })
}

/// Posisi dan panjang lagu dalam milidetik. Aplikasi hanya melaporkannya sesekali,
/// jadi waktu yang berlalu sejak laporan terakhir ditambahkan.
fn position(session: &Session, sought: Option<Sought>) -> Result<(i64, i64)> {
    let line = session.GetTimelineProperties()?;
    let info = session.GetPlaybackInfo()?;
    let length = line.EndTime()?.ticks() / 10_000;
    let rate = match info.PlaybackStatus()? {
        Status::Playing => info.PlaybackRate().and_then(|r| r.Value()).unwrap_or(1.0),
        _ => 0.0,
    };
    let told = (line.LastUpdatedTime()?.unix_millis(), line.Position()?.ticks() / 10_000);
    Ok((position_at(util::now_ms(), told, sought, rate, length), length))
}

fn position_at(now: i64, told: (i64, i64), sought: Option<Sought>, rate: f64, length: i64) -> i64 {
    let (since, position) = match sought {
        Some(sought) if told.0 < sought.at => (sought.at, sought.position),
        _ => told,
    };
    let passed = now - since;
    // Aplikasi yang tidak pernah melapor memberi tanggal tahun 1601.
    let passed = if (0..86_400_000).contains(&passed) { passed } else { 0 };
    let at = position + (passed as f64 * rate) as i64;
    if length > 0 { at.min(length) } else { at }
}

fn cover_of(track: &Track) -> Result<Vec<u8>> {
    let stream = track.Thumbnail()?.OpenReadAsync()?.join()?;
    let size = stream.Size()?.min(LARGEST) as u32;
    let buffer = Buffer::Create(size)?;
    let filled = stream.ReadAsync(&buffer, size, InputStreamOptions::None)?.join()?;
    let mut data = vec![0; filled.Length()? as usize];
    DataReader::FromBuffer(&filled)?.ReadBytes(&mut data)?;
    Ok(data)
}

fn smaller(data: &[u8]) -> Option<Vec<u8>> {
    let base: PathBuf = std::env::temp_dir().join(util::to_hex(&util::random::<8>()));
    let (from, to) = (base.with_extension("sampul"), base.with_extension("kecil"));
    let done = std::fs::write(&from, data)
        .map_err(|e| e.to_string())
        .and_then(|()| helper::shrink(&from.to_string_lossy(), &to.to_string_lossy()))
        .and_then(|()| std::fs::read(&to).map_err(|e| e.to_string()));
    let _ = std::fs::remove_file(&from);
    let _ = std::fs::remove_file(&to);
    done.inspect_err(|e| crate::log!("sampul lagu tidak bisa dikecilkan: {e}")).ok()
}

/// Nama yang dikenali orang dari penanda aplikasi milik Windows.
fn app_name(id: &str) -> String {
    let last = id.rsplit('!').next().unwrap_or(id);
    let last = last.rsplit(['\\', '/']).next().unwrap_or(last);
    let name = match last.strip_suffix(".exe").or(last.strip_suffix(".EXE")).unwrap_or(last) {
        "308046B0AF4A39CB" => "Firefox",
        "MSEdge" => "Edge",
        name if name.ends_with("ZuneMusic") => "Media Player",
        name if name.starts_with("Chrome") => "Chrome",
        name => name.rsplit('.').next().unwrap_or(name),
    };
    let mut letters = name.chars();
    letters.next().map(|c| c.to_uppercase().chain(letters).collect()).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn aplikasi_yang_berbunyi_didahulukan() {
        let all = [("spotify", false), ("chrome", true), ("vlc", true)];
        assert_eq!(pick(&all, None, None), Some(1));
        assert_eq!(pick(&all, None, Some("vlc")), Some(2));
        assert_eq!(pick(&all, None, Some("spotify")), Some(1));
        assert_eq!(pick(&all, Some("spotify"), Some("vlc")), Some(0));
        assert_eq!(pick(&all, Some("sudah ditutup"), None), Some(1));
        assert_eq!(pick(&[("spotify", false), ("vlc", false)], None, Some("vlc")), Some(1));
        assert_eq!(pick(&[], None, Some("vlc")), None);
    }

    #[test]
    fn posisi_mengikuti_laporan_terbaru() {
        let told = (10_000, 5_000);
        assert_eq!(position_at(12_000, told, None, 1.0, 0), 7_000);
        assert_eq!(position_at(12_000, told, None, 2.0, 0), 9_000);
        assert_eq!(position_at(12_000, told, None, 0.0, 0), 5_000);
        assert_eq!(position_at(12_000, told, None, 1.0, 6_000), 6_000);
        assert_eq!(position_at(200_000_000_000, told, None, 1.0, 0), 5_000);
        // Setelah digeser, laporan lama tidak dipakai lagi. Laporan yang lebih baru dipercaya.
        let sought = Some(Sought { at: 11_000, position: 60_000 });
        assert_eq!(position_at(12_000, told, sought, 1.0, 0), 61_000);
        assert_eq!(position_at(12_000, (11_500, 60_200), sought, 1.0, 0), 60_700);
    }

    #[test]
    fn nama_aplikasi_mudah_dikenali() {
        for (id, name) in [
            ("Spotify.exe", "Spotify"),
            ("SpotifyAB.SpotifyMusic_zpdnekdrzrea0!Spotify", "Spotify"),
            ("Microsoft.ZuneMusic_8wekyb3d8bbwe!Microsoft.ZuneMusic", "Media Player"),
            ("308046B0AF4A39CB", "Firefox"),
            ("Chrome.UserData.Profile1", "Chrome"),
            ("MSEdge", "Edge"),
            (r"C:\Program Files\VLC\vlc.exe", "Vlc"),
        ] {
            assert_eq!(app_name(id), name, "{id}");
        }
    }

    #[test]
    fn perintah_dari_layar_terbaca() {
        let read = |text: &str| serde_json::from_str::<Command>(text).unwrap();
        assert_eq!(read(r#"{"do":"toggle"}"#), Command::Toggle);
        assert_eq!(read(r#"{"do":"seek","value":61.5}"#), Command::Seek(61.5));
        assert_eq!(read(r#"{"do":"skip","value":-10}"#), Command::Skip(-10.0));
        assert_eq!(
            read(r#"{"do":"use","value":"Spotify.exe"}"#),
            Command::Use("Spotify.exe".into())
        );
    }

    /// Membaca lagu yang benar-benar sedang diputar di PC ini.
    /// `PEMUTAR` berisi penanda aplikasi yang juga boleh dikendalikan, misalnya `Spotify.exe`.
    #[test]
    #[ignore = "butuh pemutar musik yang terbuka"]
    fn lagu_sekarang() {
        let kept = Mutex::new(None);
        let mut watch = Watch::default();
        let look = |watch: &mut Watch, what: &str| {
            let begin = std::time::Instant::now();
            let now = watch.read(&kept).unwrap();
            println!("{what} {:?}: {now}", begin.elapsed());
            if let Some(cover) = &*kept.lock().unwrap() {
                println!("sampul {} ukuran {}", cover.id, cover.data.len());
            }
            now
        };
        look(&mut watch, "pertama");
        look(&mut watch, "berikutnya");
        let Ok(player) = std::env::var("PEMUTAR") else { return };
        watch.run(&Command::Use(player)).unwrap();
        let before = look(&mut watch, "dipilih")["playing"].clone();
        for command in [Command::Seek(60.0), Command::Skip(-10.0), Command::Toggle] {
            watch.run(&command).unwrap();
            std::thread::sleep(Duration::from_millis(600));
            look(&mut watch, &format!("{command:?}"));
        }
        assert_ne!(look(&mut watch, "akhir")["playing"], before);
    }
}

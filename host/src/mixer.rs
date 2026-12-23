//! Volume mixer: perangkat keluaran, mic, dan tiap aplikasi yang membuka suara.
//! Berjalan di satu thread yang tidur total selama tidak ada yang melihat mixer.

use crate::{
    actions::system::Volume,
    desktop::{exe_of, stem},
    icon,
    util::wide,
};
use serde_json::{Map, Value, json};
use std::{
    collections::{BTreeMap, BTreeSet, HashMap},
    ffi::c_void,
    sync::mpsc::{Receiver, RecvTimeoutError, Sender, channel},
    time::{Duration, Instant},
};
use windows::{
    Win32::{
        Devices::FunctionDiscovery::PKEY_Device_FriendlyName,
        Media::Audio::{
            AudioSessionStateExpired, DEVICE_STATE_ACTIVE, EDataFlow,
            Endpoints::{IAudioEndpointVolume, IAudioMeterInformation},
            IAudioSessionControl2, IAudioSessionManager2, IMMDevice, IMMDeviceEnumerator,
            ISimpleAudioVolume, MMDeviceEnumerator, eCapture, eCommunications, eConsole,
            eMultimedia, eRender,
        },
        System::Com::{CLSCTX_ALL, CoCreateInstance, CoTaskMemFree, STGM_READ},
    },
    core::{GUID, HRESULT, IUnknown, Interface, PCWSTR, Result},
};

const LEVELS: Duration = Duration::from_millis(120);
const REREAD: Duration = Duration::from_millis(1000);
/// Awalan nama nilai untuk volume satu aplikasi, misalnya `vol:discord`.
pub const APP_VAR: &str = "vol:";
pub const MIC: &str = "mic";
pub const MIC_MUTED: &str = "mic_bisu";

/// Apa yang sedang dibutuhkan layar dan deck dari mixer.
#[derive(Clone, Default, PartialEq)]
pub struct Need {
    pub board: bool,
    pub vars: BTreeSet<String>,
}

impl Need {
    fn none(&self) -> bool {
        !self.board && self.vars.is_empty()
    }

    pub fn is_var(name: &str) -> bool {
        name.starts_with(APP_VAR) || name == MIC || name == MIC_MUTED
    }
}

pub enum Report {
    Board(Value),
    Icons(Value),
    Levels(Map<String, Value>),
    Var(String, Value),
    Problem(String),
}

enum Order {
    Look(Need),
    Change { id: String, change: Box<dyn Fn(Volume) -> Volume + Send> },
    Default(String),
}

pub struct Mixer {
    orders: Sender<Order>,
}

impl Mixer {
    pub fn new(report: impl Fn(Report) + Send + 'static) -> std::io::Result<Self> {
        let (orders, receiver) = channel();
        std::thread::Builder::new().name("mixer".into()).spawn(move || run(receiver, report))?;
        Ok(Self { orders })
    }

    pub fn look(&self, need: Need) {
        let _ = self.orders.send(Order::Look(need));
    }

    /// `id`: `out` dan `in` untuk perangkat bawaan, `out:<id>`, `in:<id>`, atau `app:<nama>`.
    pub fn change(&self, id: &str, change: impl Fn(Volume) -> Volume + Send + 'static) {
        let _ = self.orders.send(Order::Change { id: id.into(), change: Box::new(change) });
    }

    /// Menjadikan sebuah speaker atau mic sebagai bawaan Windows.
    pub fn make_default(&self, id: &str) {
        let _ = self.orders.send(Order::Default(id.into()));
    }
}

/// Nama nilai menjadi id di mixer: `vol:discord` dan `mic`.
pub fn id_of_var(name: &str) -> Option<String> {
    match name.strip_prefix(APP_VAR) {
        Some(app) => Some(format!("app:{}", app.to_lowercase())),
        None => (name == MIC).then(|| "in".into()),
    }
}

fn run(orders: Receiver<Order>, report: impl Fn(Report)) {
    crate::audio::init_com();
    let mut need = Need::default();
    let mut board: Option<Board> = None;
    let mut known = Known::default();
    let mut sent = Sent::default();
    loop {
        let order = if need.none() {
            // Tidak ada yang melihat: semua sambungan ke perangkat suara dilepas.
            board = None;
            sent = Sent::default();
            match orders.recv() {
                Ok(order) => Some(order),
                Err(_) => return,
            }
        } else {
            match orders.recv_timeout(LEVELS) {
                Ok(order) => Some(order),
                Err(RecvTimeoutError::Timeout) => None,
                Err(RecvTimeoutError::Disconnected) => return,
            }
        };
        let mut fresh = false;
        if let Some(order) = order {
            if let Order::Look(next) = order {
                need = next;
                sent = Sent::default();
            } else {
                let result = match board.take().map_or_else(|| Board::read(&mut known), Ok) {
                    Ok(now) => {
                        let result = now.obey(&order);
                        board = Some(now);
                        result
                    }
                    Err(e) => Err(e.message()),
                };
                if let Err(e) = result {
                    report(Report::Problem(e));
                }
                fresh = matches!(order, Order::Default(_));
            }
        }
        if need.none() {
            continue;
        }
        if fresh || board.as_ref().is_none_or(|b| b.at.elapsed() >= REREAD) {
            board = Board::read(&mut known).inspect_err(|e| crate::log!("mixer: {e}")).ok();
        }
        if let Some(board) = &board {
            sent.send(board, &need, &known, &report);
        }
    }
}

/// Yang terakhir dilaporkan, supaya hanya perubahan yang dikirim.
#[derive(Default)]
struct Sent {
    board: Value,
    icons: usize,
    levels: Map<String, Value>,
}

impl Sent {
    fn send(&mut self, board: &Board, need: &Need, known: &Known, report: &impl Fn(Report)) {
        if need.board {
            let now = board.json();
            if now != self.board {
                report(Report::Board(now.clone()));
                self.board = now;
            }
            let icons = known.icons(board);
            if icons.len() != self.icons {
                self.icons = icons.len();
                report(Report::Icons(icons.into()));
            }
            let levels = board.levels();
            let changed: Map<_, _> = levels
                .iter()
                .filter(|(id, level)| self.levels.get(*id) != Some(level))
                .map(|(id, level)| (id.clone(), level.clone()))
                .collect();
            if !changed.is_empty() {
                report(Report::Levels(changed));
                self.levels = levels;
            }
        }
        for name in &need.vars {
            let value = match name.as_str() {
                MIC_MUTED => board.volume("in").map(|v| json!(v.muted)),
                name => id_of_var(name).and_then(|id| board.volume(&id)).map(|v| json!(v.percent)),
            };
            report(Report::Var(name.clone(), value.unwrap_or_default()));
        }
    }
}

struct Board {
    at: Instant,
    devices: Vec<Device>,
    apps: BTreeMap<String, App>,
}

struct Device {
    id: String,
    name: String,
    mic: bool,
    default: bool,
    volume: IAudioEndpointVolume,
    meter: IAudioMeterInformation,
}

/// Satu aplikasi bisa membuka beberapa jalur suara sekaligus, misalnya peramban.
struct App {
    name: String,
    path: String,
    parts: Vec<(ISimpleAudioVolume, IAudioMeterInformation)>,
}

impl Board {
    fn read(known: &mut Known) -> Result<Self> {
        let all: IMMDeviceEnumerator =
            unsafe { CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)? };
        let mut board = Self { at: Instant::now(), devices: Vec::new(), apps: BTreeMap::new() };
        for (flow, mic) in [(eRender, false), (eCapture, true)] {
            board.read_devices(&all, flow, mic, known)?;
        }
        Ok(board)
    }

    fn read_devices(
        &mut self,
        all: &IMMDeviceEnumerator,
        flow: EDataFlow,
        mic: bool,
        known: &mut Known,
    ) -> Result<()> {
        unsafe {
            let default = all.GetDefaultAudioEndpoint(flow, eMultimedia).and_then(|d| id_of(&d));
            let default = default.unwrap_or_default();
            let found = all.EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE)?;
            for i in 0..found.GetCount()? {
                let device = found.Item(i)?;
                // Perangkat yang dicabut di tengah pembacaan dilewati, bukan menggagalkan semuanya.
                let _ = self.read_device(&device, mic, &default, known);
            }
        }
        Ok(())
    }

    unsafe fn read_device(
        &mut self,
        device: &IMMDevice,
        mic: bool,
        default: &str,
        known: &mut Known,
    ) -> Result<()> {
        unsafe {
            let id = id_of(device)?;
            let name = device
                .OpenPropertyStore(STGM_READ)?
                .GetValue(&PKEY_Device_FriendlyName)?
                .to_string();
            self.devices.push(Device {
                default: id == default,
                id: format!("{}:{id}", if mic { "in" } else { "out" }),
                name,
                mic,
                volume: device.Activate(CLSCTX_ALL, None)?,
                meter: device.Activate(CLSCTX_ALL, None)?,
            });
            if mic {
                return Ok(());
            }
            let sessions = device
                .Activate::<IAudioSessionManager2>(CLSCTX_ALL, None)?
                .GetSessionEnumerator()?;
            for i in 0..sessions.GetCount()? {
                let session: IAudioSessionControl2 = sessions.GetSession(i)?.cast()?;
                if session.GetState()? == AudioSessionStateExpired {
                    continue;
                }
                let system = session.IsSystemSoundsSession() == HRESULT(0);
                let path = if system { String::new() } else { exe_of(session.GetProcessId()?) };
                let (id, name) = if system {
                    ("app:sistem".into(), "Suara sistem".into())
                } else if path.is_empty() {
                    continue;
                } else {
                    (format!("app:{}", stem(&path).to_lowercase()), known.name(&path))
                };
                let app = self.apps.entry(id).or_insert(App { name, path, parts: Vec::new() });
                app.parts.push((session.cast()?, session.cast()?));
            }
        }
        Ok(())
    }

    fn device(&self, id: &str) -> Option<&Device> {
        self.devices.iter().find(|d| match id {
            "out" => d.default && !d.mic,
            "in" => d.default && d.mic,
            id => d.id == id,
        })
    }

    fn volume(&self, id: &str) -> Option<Volume> {
        match self.apps.get(id) {
            Some(app) => app.volume(),
            None => self.device(id)?.volume(),
        }
    }

    fn obey(&self, order: &Order) -> std::result::Result<(), String> {
        match order {
            Order::Look(_) => Ok(()),
            Order::Change { id, change } => {
                let Some(old) = self.volume(id) else {
                    let name = id.strip_prefix("app:").unwrap_or(id);
                    return Err(format!("{name} belum membuka suara"));
                };
                let new = change(old);
                match self.apps.get(id) {
                    Some(app) => app.set(old, new),
                    None => self.device(id).map_or(Ok(()), |d| d.set(old, new)),
                }
                .map_err(|e| e.message())
            }
            Order::Default(id) => {
                let raw = id.split_once(':').map_or(id.as_str(), |(_, raw)| raw);
                if self.device(id).is_none() {
                    return Err("perangkat suara itu sedang tidak ada".into());
                }
                make_default(raw).map_err(|e| e.message())
            }
        }
    }

    fn json(&self) -> Value {
        let devices = |mic| -> Vec<_> {
            self.devices
                .iter()
                .filter(|d| d.mic == mic)
                .filter_map(|d| {
                    let v = d.volume()?;
                    Some(json!({ "id": d.id, "name": d.name, "volume": v.percent,
                        "muted": v.muted, "main": d.default }))
                })
                .collect()
        };
        let apps: Vec<_> = self
            .apps
            .iter()
            .filter_map(|(id, app)| {
                let v = app.volume()?;
                Some(json!({ "id": id, "name": app.name, "volume": v.percent, "muted": v.muted }))
            })
            .collect();
        json!({ "outs": devices(false), "ins": devices(true), "apps": apps })
    }

    /// Keras suara saat ini, 0 sampai 100.
    fn levels(&self) -> Map<String, Value> {
        let peak = |meter: &IAudioMeterInformation| unsafe { meter.GetPeakValue() }.unwrap_or(0.0);
        // Akar kuadrat mendekati cara telinga mendengar, jadi suara pelan tetap terlihat.
        let shown = |peak: f32| json!((peak.clamp(0.0, 1.0).sqrt() * 100.0).round() as u8);
        let devices = self.devices.iter().filter(|d| d.default);
        devices
            .map(|d| (d.id.clone(), shown(peak(&d.meter))))
            .chain(self.apps.iter().map(|(id, app)| {
                let loudest = app.parts.iter().map(|(_, meter)| peak(meter)).fold(0.0, f32::max);
                (id.clone(), shown(loudest))
            }))
            .collect()
    }
}

fn percent(level: f32) -> u8 {
    (level * 100.0).round().clamp(0.0, 100.0) as u8
}

impl Device {
    fn volume(&self) -> Option<Volume> {
        unsafe {
            Some(Volume {
                percent: percent(self.volume.GetMasterVolumeLevelScalar().ok()?),
                muted: self.volume.GetMute().ok()?.as_bool(),
            })
        }
    }

    fn set(&self, old: Volume, new: Volume) -> Result<()> {
        unsafe {
            if new.percent != old.percent {
                let level = f32::from(new.percent.min(100)) / 100.0;
                self.volume.SetMasterVolumeLevelScalar(level, std::ptr::null())?;
            }
            if new.muted != old.muted {
                self.volume.SetMute(new.muted, std::ptr::null())?;
            }
        }
        Ok(())
    }
}

impl App {
    fn volume(&self) -> Option<Volume> {
        let (first, _) = self.parts.first()?;
        unsafe {
            Some(Volume {
                percent: percent(first.GetMasterVolume().ok()?),
                muted: first.GetMute().ok()?.as_bool(),
            })
        }
    }

    fn set(&self, _: Volume, new: Volume) -> Result<()> {
        for (part, _) in &self.parts {
            unsafe {
                part.SetMasterVolume(f32::from(new.percent.min(100)) / 100.0, std::ptr::null())?;
                part.SetMute(new.muted, std::ptr::null())?;
            }
        }
        Ok(())
    }
}

/// Nama dan ikon aplikasi, dibaca sekali per berkas .exe.
#[derive(Default)]
struct Known(HashMap<String, (String, Option<String>)>);

impl Known {
    fn name(&mut self, path: &str) -> String {
        let entry = self.0.entry(path.into());
        let read = || (icon::product_name(path).unwrap_or_else(|| stem(path)), icon::pixels(path));
        entry.or_insert_with(read).0.clone()
    }

    fn icons(&self, board: &Board) -> Map<String, Value> {
        board
            .apps
            .iter()
            .filter_map(|(id, app)| Some((id.clone(), self.0.get(&app.path)?.1.clone()?.into())))
            .collect()
    }
}

unsafe fn id_of(device: &IMMDevice) -> Result<String> {
    unsafe {
        let raw = device.GetId()?;
        let id = raw.to_string().unwrap_or_default();
        CoTaskMemFree(Some(raw.0 as *const c_void));
        Ok(id)
    }
}

/// Windows tidak menyediakan cara resmi untuk mengganti perangkat bawaan. Antarmuka ini dipakai
/// jendela setelan suara Windows sendiri dan tidak berubah sejak Windows 7.
fn make_default(id: &str) -> Result<()> {
    const POLICY: GUID = GUID::from_u128(0x870af99c_171d_4f9e_af0d_e63df40c2bc9);
    const CONFIG: GUID = GUID::from_u128(0xf8679f50_850a_41cf_9c72_430f290290c8);
    const RELEASE: usize = 2;
    const SET_DEFAULT: usize = 13;
    type SetDefault = unsafe extern "system" fn(*mut c_void, PCWSTR, i32) -> HRESULT;
    type Release = unsafe extern "system" fn(*mut c_void) -> u32;

    let id = wide(id);
    unsafe {
        let policy: IUnknown = CoCreateInstance(&POLICY, None, CLSCTX_ALL)?;
        let mut config = std::ptr::null_mut();
        policy.query(&CONFIG, &mut config).ok()?;
        let table = *config.cast::<*const usize>();
        let set: SetDefault = std::mem::transmute(*table.add(SET_DEFAULT));
        let release: Release = std::mem::transmute(*table.add(RELEASE));
        let result = [eConsole, eMultimedia, eCommunications]
            .into_iter()
            .try_for_each(|role| set(config, PCWSTR(id.as_ptr()), role.0).ok());
        release(config);
        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nama_nilai_jadi_id() {
        assert_eq!(id_of_var("vol:Discord").as_deref(), Some("app:discord"));
        assert_eq!(id_of_var("mic").as_deref(), Some("in"));
        assert_eq!(id_of_var("volume"), None);
        assert!(Need::is_var("mic_bisu") && !Need::is_var("cpu"));
    }

    #[test]
    fn perangkat_dan_aplikasi_terbaca() {
        crate::audio::init_com();
        let mut known = Known::default();
        let board = Board::read(&mut known).unwrap();
        let shown = board.json();
        let outs = shown["outs"].as_array().unwrap();
        assert_eq!(
            outs.iter().filter(|o| o["main"] == true).count(),
            usize::from(!outs.is_empty())
        );
        for app in shown["apps"].as_array().unwrap() {
            assert!(!app["name"].as_str().unwrap().is_empty());
            assert!(app["volume"].as_u64().unwrap() <= 100);
        }
        println!("{shown:#}");
        println!(
            "ikon: {:?}",
            known
                .icons(&board)
                .iter()
                .map(|(k, v)| (k, v.as_str().map(str::len)))
                .collect::<Vec<_>>()
        );
        assert!(board.levels().values().all(|l| l.as_u64().unwrap() <= 100));
    }
}

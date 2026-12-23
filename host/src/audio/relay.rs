//! Mengirim soundboard ke mic Discord atau game: mic asli dan suaranya dicampur,
//! lalu diputar ke kabel suara maya yang dipilih sebagai mic di sana.

use super::{
    input::Input,
    output::{Device, Output, init_com, microphones, speakers},
    voice::{RATE, limit},
};
use serde::{Deserialize, Serialize};
use std::{
    collections::VecDeque,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
        mpsc::{Receiver, Sender, channel},
    },
    time::Duration,
};

const REOPEN: Duration = Duration::from_secs(2);
const MS: usize = RATE as usize * 2 / 1000;

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(default)]
pub struct Route {
    pub on: bool,
    /// Ujung kabel yang diisi. Ujung lainnya dipilih sebagai mic di Discord.
    pub cable: Option<String>,
    /// `None` mengikuti mic bawaan Windows.
    pub mic: Option<String>,
    /// Keras mic dan soundboard, 1 berarti apa adanya.
    pub mic_volume: f32,
    pub sound_volume: f32,
}

impl Default for Route {
    fn default() -> Self {
        Self { on: false, cable: None, mic: None, mic_volume: 1.0, sound_volume: 0.7 }
    }
}

/// Antrean contoh suara antara dua perangkat yang jamnya tidak persis sama.
struct Ring {
    samples: VecDeque<f32>,
    /// Yang dikumpulkan dulu sebelum mulai dipakai, supaya tidak putus-putus.
    ready: usize,
    most: usize,
    flowing: bool,
}

impl Ring {
    fn new(ready: usize, most: usize) -> Self {
        Self { samples: VecDeque::new(), ready, most, flowing: false }
    }

    fn push(&mut self, samples: &[f32]) {
        self.samples.extend(samples);
        if self.samples.len() > self.most {
            // Yang tertinggal dibuang, supaya suaranya tidak makin lama makin telat.
            let extra = (self.samples.len() - self.ready) & !1;
            self.samples.drain(..extra);
        }
    }

    fn mix(&mut self, out: &mut [f32], volume: f32) {
        if !self.flowing && self.samples.len() < self.ready {
            return;
        }
        self.flowing = true;
        for out in out {
            let Some(sample) = self.samples.pop_front() else {
                self.flowing = false;
                return;
            };
            *out += sample * volume;
        }
    }
}

/// Jalan masuk untuk suara soundboard.
#[derive(Clone)]
pub struct Feed {
    on: Arc<AtomicBool>,
    ring: Arc<Mutex<Ring>>,
}

impl Feed {
    pub fn push(&self, samples: &[f32]) {
        if self.on.load(Ordering::Relaxed) {
            self.ring.lock().unwrap().push(samples);
        }
    }
}

pub struct Relay {
    pub feed: Feed,
    routes: Sender<Route>,
}

impl Relay {
    pub fn new(route: Route) -> std::io::Result<Self> {
        let (routes, receiver) = channel();
        let feed =
            Feed { on: Arc::default(), ring: Arc::new(Mutex::new(Ring::new(20 * MS, 300 * MS))) };
        let ours = feed.clone();
        std::thread::Builder::new().name("ke-mic".into()).spawn(move || run(receiver, ours))?;
        let relay = Self { feed, routes };
        relay.set(route);
        Ok(relay)
    }

    pub fn set(&self, route: Route) {
        let _ = self.routes.send(route);
    }
}

fn run(routes: Receiver<Route>, feed: Feed) {
    init_com();
    let mut route = Route::default();
    let mut problem = String::new();
    loop {
        let on = route.on && route.cable.is_some();
        feed.on.store(on, Ordering::Relaxed);
        if !on {
            *feed.ring.lock().unwrap() = Ring::new(20 * MS, 300 * MS);
            let Ok(next) = routes.recv() else { return };
            route = next;
            continue;
        }
        match carry(&route, &feed, &routes) {
            Ok(Some(next)) => {
                route = next;
                problem.clear();
            }
            Ok(None) => return,
            Err(e) => {
                if problem != e {
                    crate::log!("kirim ke mic: {e}");
                    problem = e;
                }
                // Perangkatnya mungkin sedang dicabut. Dicoba lagi sampai ada.
                if let Ok(next) = routes.recv_timeout(REOPEN) {
                    route = next;
                }
            }
        }
    }
}

/// Berjalan sampai setelannya diganti. `None` berarti aplikasinya ditutup.
fn carry(route: &Route, feed: &Feed, routes: &Receiver<Route>) -> Result<Option<Route>, String> {
    let cable = route.cable.as_deref().unwrap_or_default();
    let mut output = Output::open(Some(cable)).map_err(|e| e.message())?;
    if output.id != cable {
        return Err("kabel suaranya tidak ditemukan".into());
    }
    // Mic yang disambung ke kabelnya sendiri akan berputar terus tanpa henti.
    let end = other_end(cable).map(|mic| mic.id);
    let mic = Input::open(route.mic.as_deref(), end.as_deref()).map_err(|e| e.message())?;
    let mut voice = Ring::new(10 * MS, 80 * MS);
    loop {
        match routes.try_recv() {
            Ok(next) => return Ok(Some(next)),
            Err(std::sync::mpsc::TryRecvError::Disconnected) => return Ok(None),
            Err(std::sync::mpsc::TryRecvError::Empty) => {}
        }
        if let Some(mic) = &mic {
            mic.drain(|samples| voice.push(samples)).map_err(|e| e.message())?;
        }
        let filled = output.fill(|samples| {
            voice.mix(samples, route.mic_volume);
            feed.ring.lock().unwrap().mix(samples, route.sound_volume);
            limit(samples);
        });
        filled.map_err(|e| e.message())?;
    }
}

/// Nama pembuat kabelnya, misalnya `VB-Audio Virtual Cable` dari `CABLE Input (VB-Audio Virtual Cable)`.
fn maker(name: &str) -> &str {
    let inside = name.split_once('(').map_or(name, |(_, rest)| rest);
    let inside = inside.strip_suffix(')').unwrap_or(inside);
    // Windows memberi nomor pada perangkat yang pernah dipasang ulang: `2- Realtek(R) Audio`.
    match inside.split_once("- ") {
        Some((number, rest)) if number.bytes().all(|b| b.is_ascii_digit()) => rest,
        _ => inside,
    }
}

/// Mic yang mengeluarkan apa pun yang diputar ke `cable`.
fn other_end(cable: &str) -> Option<Device> {
    let cable = speakers().ok()?.into_iter().find(|s| s.id == cable)?;
    microphones().ok()?.into_iter().find(|mic| maker(&mic.name) == maker(&cable.name))
}

/// Kabel maya di PC ini, yang paling cocok lebih dulu: `(ujung yang diisi, ujung yang jadi mic)`.
pub fn cables() -> Vec<(Device, Device)> {
    const KNOWN: [&str; 4] =
        ["VB-Audio Virtual Cable", "Steam Streaming Microphone", "Virtual Cable", "VB-Audio"];
    let mics = microphones().unwrap_or_default();
    let mut found: Vec<_> = speakers()
        .unwrap_or_default()
        .into_iter()
        .filter_map(|speaker| {
            let rank = KNOWN.iter().position(|known| maker(&speaker.name).contains(known))?;
            let mic = mics.iter().find(|mic| maker(&mic.name) == maker(&speaker.name))?;
            Some((rank, speaker, mic.clone()))
        })
        .collect();
    found.sort_by_key(|(rank, ..)| *rank);
    found.into_iter().map(|(_, speaker, mic)| (speaker, mic)).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Instant;

    #[test]
    fn antrean_menunggu_cukup_dan_tidak_menumpuk() {
        let mut ring = Ring::new(4, 10);
        let mut out = [0.0; 4];
        ring.push(&[1.0, 1.0]);
        ring.mix(&mut out, 1.0);
        assert_eq!(out, [0.0; 4]);
        ring.push(&[1.0, 1.0, 1.0]);
        ring.mix(&mut out, 0.5);
        assert_eq!(out, [0.5; 4]);
        // Sisanya tetap keluar walau kurang dari yang dikumpulkan di awal.
        ring.mix(&mut out, 0.5);
        assert_eq!(out, [1.0, 0.5, 0.5, 0.5]);
        assert!(!ring.flowing);
        ring.push(&[2.0; 12]);
        assert_eq!(ring.samples.len(), 4);
    }

    #[test]
    fn nama_pembuat_kabel() {
        assert_eq!(maker("CABLE Input (VB-Audio Virtual Cable)"), "VB-Audio Virtual Cable");
        assert_eq!(maker("Speakers (Realtek(R) Audio)"), "Realtek(R) Audio");
        assert_eq!(maker("Headphones (2- MCN-10)"), "MCN-10");
        assert_eq!(maker("Headset"), "Headset");
    }

    /// Nada dikirim lewat jalur soundboard, lalu direkam balik dari pintu masuk kabelnya.
    #[test]
    #[ignore = "butuh speaker maya Steam atau VB-CABLE"]
    fn suara_sampai_ke_kabel() {
        init_com();
        let known = ["VB-Audio Virtual Cable", "Steam Streaming Microphone"];
        let all = speakers().unwrap();
        let cable = all.iter().find(|s| known.contains(&maker(&s.name)));
        let cable = cable.expect("tidak ada speaker maya di PC ini");
        println!("{}", cable.name);
        // Mic dibisukan supaya yang terukur nadanya saja.
        let relay = Relay::new(Route {
            on: true,
            cable: Some(cable.id.clone()),
            mic: None,
            mic_volume: 0.0,
            sound_volume: 1.0,
        })
        .unwrap();
        let ear = Input::listen(&cable.id).unwrap();
        std::thread::sleep(Duration::from_millis(400));
        ear.drain(|_| {}).unwrap();
        let (mut heard, mut frame, begin) = (Vec::<f32>::new(), 0u32, Instant::now());
        let mut first = None;
        while begin.elapsed() < Duration::from_secs(3) {
            let due = (begin.elapsed().as_millis() as u32 + 20) * (RATE / 1000);
            let tone =
                |n: u32| (n as f32 * 1000.0 * std::f32::consts::TAU / RATE as f32).sin() * 0.3;
            let samples: Vec<_> = (frame..due).flat_map(|n| [tone(n); 2]).collect();
            frame = due;
            relay.feed.push(&samples);
            std::thread::sleep(Duration::from_millis(5));
            ear.drain(|samples| {
                if first.is_none() && samples.iter().any(|s| s.abs() > 0.05) {
                    first = Some(begin.elapsed());
                }
                heard.extend(samples.iter().step_by(2));
            })
            .unwrap();
        }
        let middle = &heard[heard.len() / 3..];
        let loud = (middle.iter().map(|s| s * s).sum::<f32>() / middle.len() as f32).sqrt();
        let rises = middle.windows(2).filter(|w| w[0] <= 0.0 && w[1] > 0.0).count();
        let hertz = rises as f32 * RATE as f32 / middle.len() as f32;
        let holes = middle.windows(48).filter(|w| w.iter().all(|s| s.abs() < 0.001)).count();
        println!(
            "terdengar setelah {first:?}, keras {loud:.3} (dikirim 0.212), {hertz:.0} Hz, bolong {holes}"
        );
        assert!((loud - 0.212).abs() < 0.02 && (hertz - 1000.0).abs() < 5.0 && holes == 0);
    }
}

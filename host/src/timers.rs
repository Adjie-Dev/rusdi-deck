//! Hitung mundur dan stopwatch. Jalannya di PC, jadi semua layar menunjukkan waktu yang sama
//! dan suaranya tetap berbunyi walau HP terkunci.

use crate::{hub::Hub, util};
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::{
    collections::BTreeMap,
    io,
    sync::{Arc, Mutex},
    time::Duration,
};
use tokio::sync::Notify;
use windows::Win32::{
    System::Diagnostics::Debug::MessageBeep, UI::WindowsAndMessaging::MB_ICONASTERISK,
};

pub const KIND: &str = "timer";
/// Berubah tiap kali sebuah hitung mundur habis, jadi bisa memicu rangkaian otomatis.
pub const VAR: &str = "waktu_habis";
/// Gaya widget yang menghitung naik.
const UP: &str = "up";
const LONGEST: i64 = 7 * 24 * 3_600_000;
const MOST_LAPS: usize = 30;
const USUAL: i64 = 5 * 60_000;

#[derive(Clone, Copy, Debug, Deserialize, PartialEq)]
#[serde(rename_all = "snake_case")]
pub enum Order {
    Toggle,
    Reset,
    /// Menambah `by` milidetik ke hitung mundur.
    Add,
    Lap,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize)]
struct Run {
    /// Kapan mulai jalan. Kosong berarti sedang berhenti.
    #[serde(skip_serializing_if = "Option::is_none")]
    since: Option<i64>,
    /// Yang sudah berjalan sebelum `since`.
    spent: i64,
    extra: i64,
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    over: bool,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    laps: Vec<i64>,
}

impl Run {
    fn elapsed(&self, now: i64) -> i64 {
        self.spent + self.since.map_or(0, |since| (now - since).max(0))
    }
}

#[derive(Default)]
pub struct Timers {
    all: Mutex<BTreeMap<String, Run>>,
    wake: Notify,
}

impl Timers {
    /// Susunan deck berubah, jadi lamanya bisa ikut berubah.
    pub fn look(&self) {
        self.wake.notify_one();
    }

    fn act(&self, tile: &str, order: Order, by: i64, now: i64) {
        let mut all = self.all.lock().unwrap();
        let run = all.entry(tile.into()).or_default();
        match order {
            _ if run.over && order != Order::Add => *run = Run::default(),
            Order::Reset => *run = Run::default(),
            Order::Toggle => match run.since.take() {
                Some(since) => run.spent += (now - since).max(0),
                None => run.since = Some(now),
            },
            Order::Add => {
                // Yang sudah habis jalan lagi selama tambahannya.
                if run.over {
                    *run = Run {
                        since: Some(now),
                        extra: run.extra,
                        spent: run.spent,
                        ..Run::default()
                    };
                }
                run.extra = (run.extra + by).clamp(-LONGEST, LONGEST);
            }
            Order::Lap if run.since.is_some() && run.laps.len() < MOST_LAPS => {
                let at = run.elapsed(now);
                run.laps.push(at);
            }
            Order::Lap => {}
        }
        all.retain(|_, run| *run != Run::default());
    }

    /// Yang baru saja habis, dan berapa lama lagi sampai yang berikutnya.
    fn ended(&self, now: i64, length: impl Fn(&str) -> Option<i64>) -> (Vec<String>, Option<i64>) {
        let (mut done, mut next) = (Vec::new(), None::<i64>);
        for (tile, run) in self.all.lock().unwrap().iter_mut() {
            let Some(length) = length(tile).filter(|_| run.since.is_some()) else { continue };
            let left = length + run.extra - run.elapsed(now);
            if left <= 0 {
                *run = Run {
                    spent: length + run.extra,
                    extra: run.extra,
                    over: true,
                    ..Run::default()
                };
                done.push(tile.clone());
            } else {
                next = Some(next.map_or(left, |n| n.min(left)));
            }
        }
        (done, next)
    }
}

pub fn act(hub: &Hub, tile: &str, order: Order, by: i64) {
    if hub.tile_props(tile).is_none() {
        return;
    }
    hub.timers.act(tile, order, by, util::now_ms());
    show(hub);
    hub.timers.look();
}

fn show(hub: &Hub) {
    hub.feed(KIND, json!(*hub.timers.all.lock().unwrap()));
}

pub async fn watch(hub: Arc<Hub>) -> io::Result<()> {
    show(&hub);
    loop {
        let length = |tile: &str| {
            let (kind, props) = hub.tile_props(tile)?;
            let seconds = props.get("seconds").and_then(|s| s.as_f64());
            let down = kind == KIND && props.get("style") != Some(&UP.into());
            down.then(|| seconds.map_or(USUAL, |s| (s * 1000.0) as i64))
        };
        let (done, next) = hub.timers.ended(util::now_ms(), length);
        if !done.is_empty() {
            show(&hub);
        }
        for tile in done {
            let props = hub.tile_props(&tile).map(|(_, props)| props).unwrap_or_default();
            let text =
                |key: &str| props.get(key).and_then(|v| v.as_str()).unwrap_or_default().to_string();
            let sound = text("sound");
            if sound.is_empty() || hub.play_file(&sound).is_err() {
                let _ = unsafe { MessageBeep(MB_ICONASTERISK) };
            }
            let name = text("label");
            hub.vars.set(VAR, if name.is_empty() { "Hitung mundur".into() } else { name.into() });
        }
        match next {
            Some(left) => {
                let left = Duration::from_millis(left.max(1) as u64);
                let _ = tokio::time::timeout(left, hub.timers.wake.notified()).await;
            }
            None => hub.timers.wake.notified().await,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn state(timers: &Timers, tile: &str) -> Run {
        timers.all.lock().unwrap().get(tile).cloned().unwrap_or_default()
    }

    #[test]
    fn hitung_mundur_sampai_habis() {
        let timers = Timers::default();
        let length = |tile: &str| (tile == "mi").then_some(60_000);
        timers.act("mi", Order::Toggle, 0, 1_000);
        timers.act("lari", Order::Toggle, 0, 1_000);
        assert_eq!(timers.ended(11_000, length), (vec![], Some(50_000)));
        // Dijeda dua puluh detik, jadi habisnya ikut mundur.
        timers.act("mi", Order::Toggle, 0, 11_000);
        assert_eq!(timers.ended(100_000, length), (vec![], None));
        timers.act("mi", Order::Toggle, 0, 31_000);
        assert_eq!(timers.ended(80_999, length), (vec![], Some(1)));
        assert_eq!(timers.ended(81_000, length).0, ["mi"]);
        assert!(state(&timers, "mi").over);
        // Ditambah satu menit setelah berbunyi, lalu disentuh untuk mengulang.
        timers.act("mi", Order::Add, 60_000, 90_000);
        assert_eq!(timers.ended(90_000, length), (vec![], Some(60_000)));
        assert_eq!(timers.ended(150_000, length).0, ["mi"]);
        timers.act("mi", Order::Toggle, 0, 151_000);
        assert_eq!(state(&timers, "mi"), Run::default());
        assert_eq!(state(&timers, "lari").elapsed(151_000), 150_000);
    }

    #[test]
    fn stopwatch_dengan_putaran() {
        let timers = Timers::default();
        timers.act("lari", Order::Lap, 0, 0);
        timers.act("lari", Order::Toggle, 0, 0);
        timers.act("lari", Order::Lap, 0, 1_500);
        timers.act("lari", Order::Lap, 0, 4_000);
        timers.act("lari", Order::Toggle, 0, 5_000);
        let run = state(&timers, "lari");
        assert_eq!((run.laps.as_slice(), run.elapsed(9_000)), ([1_500, 4_000].as_slice(), 5_000));
        timers.act("lari", Order::Reset, 0, 9_000);
        assert!(timers.all.lock().unwrap().is_empty());
    }
}

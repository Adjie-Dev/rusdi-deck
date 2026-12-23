//! Kecerahan monitor lewat kabelnya sendiri (DDC/CI), sama seperti tombol di monitor.

use crate::{actions::window::monitors, hub::Hub};
use std::{
    io,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, AtomicU8, Ordering},
    },
    time::Duration,
};
use windows::Win32::Devices::Display::{
    DestroyPhysicalMonitors, GetMonitorBrightness, GetNumberOfPhysicalMonitorsFromHMONITOR,
    GetPhysicalMonitorsFromHMONITOR, PHYSICAL_MONITOR, SetMonitorBrightness,
};

pub const VAR: &str = "kecerahan";
const NONE: &str = "monitornya tidak menerima perintah kecerahan. Nyalakan DDC/CI di menu monitor";

/// Tombol di monitornya sendiri juga bisa mengubahnya, jadi sesekali dibaca ulang.
const AGAIN: Duration = Duration::from_secs(15);

/// Kabelnya lambat dan tidak boleh dipakai dua perintah sekaligus.
static CABLE: Mutex<()> = Mutex::new(());
static TARGET: AtomicU8 = AtomicU8::new(0);
static MOVING: AtomicBool = AtomicBool::new(false);

struct Screen {
    all: Vec<PHYSICAL_MONITOR>,
}

impl Screen {
    fn each() -> Vec<Self> {
        let open = |monitor| unsafe {
            let mut count = 0;
            GetNumberOfPhysicalMonitorsFromHMONITOR(monitor, &mut count).ok()?;
            let mut all = vec![PHYSICAL_MONITOR::default(); count as usize];
            GetPhysicalMonitorsFromHMONITOR(monitor, &mut all).ok()?;
            Some(Self { all })
        };
        monitors().into_iter().filter_map(open).collect()
    }

    /// Paling kecil, sekarang, dan paling besar.
    fn range(monitor: &PHYSICAL_MONITOR) -> Option<(u32, u32, u32)> {
        let (mut low, mut now, mut high) = (0, 0, 0);
        let done = unsafe {
            GetMonitorBrightness(monitor.hPhysicalMonitor, &mut low, &mut now, &mut high)
        };
        (done != 0 && high > low).then_some((low, now, high))
    }
}

impl Drop for Screen {
    fn drop(&mut self) {
        let _ = unsafe { DestroyPhysicalMonitors(&self.all) };
    }
}

/// Kecerahan monitor pertama yang bisa dibaca, dalam persen.
pub fn read() -> Option<u8> {
    let _cable = CABLE.lock().unwrap();
    let screens = Screen::each();
    let (low, now, high) = screens.iter().flat_map(|s| &s.all).find_map(Screen::range)?;
    Some(((now.clamp(low, high) - low) * 100 / (high - low)) as u8)
}

fn write(percent: u8) -> Result<(), String> {
    let _cable = CABLE.lock().unwrap();
    let screens = Screen::each();
    let mut done = 0;
    for monitor in screens.iter().flat_map(|s| &s.all) {
        if let Some((low, _, high)) = Screen::range(monitor) {
            let value = low + (high - low) * u32::from(percent.min(100)) / 100;
            done += unsafe { SetMonitorBrightness(monitor.hPhysicalMonitor, value) };
        }
    }
    if done > 0 { Ok(()) } else { Err(NONE.into()) }
}

/// Mengatur semua monitor. Selama digeser, hanya nilai terakhir yang dikirim.
pub fn set(percent: u8) -> Result<(), String> {
    TARGET.store(percent, Ordering::Relaxed);
    if MOVING.swap(true, Ordering::AcqRel) {
        return Ok(());
    }
    let mut result;
    loop {
        let now = TARGET.load(Ordering::Relaxed);
        result = write(now);
        if result.is_err() || TARGET.load(Ordering::Relaxed) == now {
            break;
        }
    }
    MOVING.store(false, Ordering::Release);
    result
}

pub async fn watch(hub: Arc<Hub>) -> io::Result<()> {
    let mut tick = tokio::time::interval(AGAIN);
    loop {
        tick.tick().await;
        if hub.uses(VAR)
            && let Ok(Some(now)) = tokio::task::spawn_blocking(read).await
        {
            hub.vars.set(VAR, now.into());
        }
    }
}

#[cfg(test)]
mod tests {
    /// Hanya membaca, tidak mengubah layar.
    #[test]
    #[ignore = "membaca kecerahan monitor di PC ini"]
    fn kecerahan_terbaca() {
        let start = std::time::Instant::now();
        println!("{:?} dalam {:?}", super::read(), start.elapsed());
    }
}

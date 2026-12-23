use crate::actions::system;
use std::collections::HashMap;
use windows::{
    Win32::{
        Foundation::FILETIME,
        System::{
            Performance::{
                PDH_CSTATUS_NEW_DATA, PDH_CSTATUS_VALID_DATA, PDH_FMT_COUNTERVALUE_ITEM_W,
                PDH_FMT_DOUBLE, PDH_HCOUNTER, PDH_HQUERY, PDH_MORE_DATA, PdhAddEnglishCounterW,
                PdhCloseQuery, PdhCollectQueryData, PdhGetFormattedCounterArrayW, PdhOpenQueryW,
            },
            SystemInformation::{GlobalMemoryStatusEx, MEMORYSTATUSEX},
            Threading::GetSystemTimes,
        },
    },
    core::w,
};

/// Pengukur beban PC. Pemakaian CPU dihitung dari selisih dua pembacaan.
#[derive(Default)]
pub struct Metrics {
    last: Option<Times>,
    /// Baru dibuka saat ada yang menampilkan beban GPU.
    gpu: Option<Gpu>,
}

#[derive(Clone, Copy)]
struct Times {
    idle: u64,
    /// Waktu kernel sudah mencakup waktu diam.
    total: u64,
}

impl Metrics {
    pub fn cpu(&mut self) -> Option<u8> {
        let (mut idle, mut kernel, mut user) = Default::default();
        unsafe { GetSystemTimes(Some(&mut idle), Some(&mut kernel), Some(&mut user)) }.ok()?;
        let now = Times { idle: ticks(idle), total: ticks(kernel) + ticks(user) };
        let last = self.last.replace(now)?;
        busy(last, now)
    }

    pub fn ram() -> Option<u8> {
        let mut status =
            MEMORYSTATUSEX { dwLength: size_of::<MEMORYSTATUSEX>() as u32, ..Default::default() };
        unsafe { GlobalMemoryStatusEx(&mut status) }.ok()?;
        Some(status.dwMemoryLoad as u8)
    }

    pub fn gpu(&mut self) -> Option<u8> {
        if self.gpu.is_none() {
            self.gpu = Gpu::open();
        }
        self.gpu.as_ref()?.read()
    }

    pub fn volume() -> Option<system::Volume> {
        system::volume().ok()
    }
}

/// Penghitung beban GPU milik Windows, sumber yang sama dengan Task Manager.
struct Gpu {
    query: PDH_HQUERY,
    counter: PDH_HCOUNTER,
}

// Hanya dipakai dari satu tugas, tidak pernah dari dua thread sekaligus.
unsafe impl Send for Gpu {}

impl Gpu {
    fn open() -> Option<Self> {
        let mut gpu = Self { query: PDH_HQUERY::default(), counter: PDH_HCOUNTER::default() };
        unsafe {
            if PdhOpenQueryW(None, 0, &mut gpu.query) != 0 {
                return None;
            }
            let path = w!("\\GPU Engine(*)\\Utilization Percentage");
            let added = PdhAddEnglishCounterW(gpu.query, path, 0, &mut gpu.counter);
            (added == 0 && PdhCollectQueryData(gpu.query) == 0).then_some(gpu)
        }
    }

    fn read(&self) -> Option<u8> {
        unsafe {
            if PdhCollectQueryData(self.query) != 0 {
                return None;
            }
            let (mut bytes, mut count) = (0, 0);
            let status = PdhGetFormattedCounterArrayW(
                self.counter,
                PDH_FMT_DOUBLE,
                &mut bytes,
                &mut count,
                None,
            );
            if status != PDH_MORE_DATA {
                return None;
            }
            // Nama mesin disimpan Windows di ruang yang sama setelah barisnya.
            let mut items = vec![
                PDH_FMT_COUNTERVALUE_ITEM_W::default();
                (bytes as usize).div_ceil(size_of::<PDH_FMT_COUNTERVALUE_ITEM_W>())
            ];
            let status = PdhGetFormattedCounterArrayW(
                self.counter,
                PDH_FMT_DOUBLE,
                &mut bytes,
                &mut count,
                Some(items.as_mut_ptr()),
            );
            if status != 0 {
                return None;
            }
            let read = items.iter().take(count as usize).filter_map(|item| {
                let valid =
                    [PDH_CSTATUS_VALID_DATA, PDH_CSTATUS_NEW_DATA].contains(&item.FmtValue.CStatus);
                Some((item.szName.to_string().ok()?, item.FmtValue.Anonymous.doubleValue))
                    .filter(|_| valid)
            });
            Some(busiest(read))
        }
    }
}

impl Drop for Gpu {
    fn drop(&mut self) {
        unsafe { PdhCloseQuery(self.query) };
    }
}

/// Beban semua proses dijumlah per mesin GPU, lalu diambil mesin yang paling sibuk.
fn busiest(read: impl Iterator<Item = (String, f64)>) -> u8 {
    let mut engines = HashMap::<String, f64>::new();
    for (name, load) in read {
        let engine = name.split_once("_luid_").map_or(name.as_str(), |(_, engine)| engine);
        *engines.entry(engine.into()).or_default() += load;
    }
    engines.into_values().fold(0.0, f64::max).round().clamp(0.0, 100.0) as u8
}

fn busy(last: Times, now: Times) -> Option<u8> {
    let total = now.total.checked_sub(last.total).filter(|t| *t > 0)?;
    let idle = now.idle.saturating_sub(last.idle).min(total);
    Some(((total - idle) * 100 / total) as u8)
}

fn ticks(time: FILETIME) -> u64 {
    u64::from(time.dwHighDateTime) << 32 | u64::from(time.dwLowDateTime)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn beban_gpu_dari_mesin_tersibuk() {
        let read = [
            ("pid_10_luid_0x0_0x1_phys_0_eng_0_engtype_3D", 20.0),
            ("pid_22_luid_0x0_0x1_phys_0_eng_0_engtype_3D", 15.4),
            ("pid_22_luid_0x0_0x1_phys_0_eng_1_engtype_Copy", 30.0),
        ];
        assert_eq!(busiest(read.into_iter().map(|(name, load)| (name.into(), load))), 35);
        assert_eq!(busiest(std::iter::empty()), 0);
    }

    #[test]
    fn beban_gpu_terbaca_dari_windows() {
        let mut metrics = Metrics::default();
        assert!(metrics.gpu().is_some_and(|load| load <= 100));
    }

    #[test]
    fn beban_dari_selisih() {
        let at = |idle, total| Times { idle, total };
        assert_eq!(busy(at(0, 0), at(75, 100)), Some(25));
        assert_eq!(busy(at(10, 10), at(10, 10)), None);
        assert_eq!(busy(at(0, 0), at(120, 100)), Some(0));
        assert!(Metrics::ram().is_some_and(|r| r > 0 && r <= 100));
    }
}

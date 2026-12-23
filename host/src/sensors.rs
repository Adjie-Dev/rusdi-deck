//! Suhu, kipas, dan daya dari driver grafis AMD. Prosesor AMD dengan grafis bawaan
//! juga melaporkan suhu CPU lewat jalur yang sama, jadi tidak perlu hak administrator.

use std::ffi::c_void;
use windows::{
    Win32::{
        Foundation::{FreeLibrary, HMODULE},
        System::{
            Com::CoTaskMemAlloc,
            LibraryLoader::{GetProcAddress, LOAD_LIBRARY_SEARCH_SYSTEM32, LoadLibraryExW},
        },
    },
    core::{PCSTR, s, w},
};

/// Nilai yang bisa dipakai di tombol, beserta nomor sensornya di driver.
pub const VARS: [(&str, Sensor); 5] = [
    ("cpu_suhu", Sensor::Cpu),
    ("gpu_suhu", Sensor::Edge),
    ("gpu_terpanas", Sensor::HotSpot),
    ("gpu_kipas", Sensor::Fan),
    ("gpu_watt", Sensor::Power),
];

#[derive(Clone, Copy, PartialEq)]
#[repr(usize)]
pub enum Sensor {
    Edge = 8,
    Fan = 14,
    Power = 23,
    HotSpot = 27,
    Cpu = 32,
}

const MOST: usize = 256;

/// Susunan `ADLPMLogDataOutput` milik AMD.
#[repr(C)]
struct Reading {
    size: i32,
    sensors: [Value; MOST],
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Value {
    supported: i32,
    value: i32,
}

impl Reading {
    const EMPTY: Self = Self { size: 0, sensors: [Value { supported: 0, value: 0 }; MOST] };

    fn get(&self, sensor: Sensor) -> Option<i32> {
        let found = self.sensors[sensor as usize];
        (found.supported != 0 && found.value > 0).then_some(found.value)
    }
}

type Handle = *mut c_void;
type Create = unsafe extern "C" fn(extern "system" fn(i32) -> Handle, i32, *mut Handle) -> i32;
type Destroy = unsafe extern "C" fn(Handle) -> i32;
type Count = unsafe extern "C" fn(Handle, *mut i32) -> i32;
type Query = unsafe extern "C" fn(Handle, i32, *mut Reading) -> i32;

extern "system" fn allocate(size: i32) -> Handle {
    unsafe { CoTaskMemAlloc(size.max(0) as usize) }
}

pub struct Sensors {
    library: HMODULE,
    driver: Handle,
    destroy: Destroy,
    query: Query,
    /// Kartu grafis, dan yang menyatu dengan prosesor.
    card: Option<i32>,
    processor: Option<i32>,
}

// Hanya dipakai dari satu tugas, tidak pernah dari dua thread sekaligus.
unsafe impl Send for Sensors {}

impl Sensors {
    /// `None` kalau PC ini tidak memakai driver AMD.
    pub fn open() -> Option<Self> {
        unsafe {
            let library =
                LoadLibraryExW(w!("atiadlxx.dll"), None, LOAD_LIBRARY_SEARCH_SYSTEM32).ok()?;
            let opened = Self::start(library);
            if opened.is_none() {
                let _ = FreeLibrary(library);
            }
            opened
        }
    }

    unsafe fn start(library: HMODULE) -> Option<Self> {
        unsafe {
            let find = |name: PCSTR| GetProcAddress(library, name);
            let create: Create = std::mem::transmute(find(s!("ADL2_Main_Control_Create"))?);
            let destroy: Destroy = std::mem::transmute(find(s!("ADL2_Main_Control_Destroy"))?);
            let count: Count = std::mem::transmute(find(s!("ADL2_Adapter_NumberOfAdapters_Get"))?);
            let query: Query = std::mem::transmute(find(s!("ADL2_New_QueryPMLogData_Get"))?);
            let mut driver = std::ptr::null_mut();
            if create(allocate, 1, &mut driver) != 0 {
                return None;
            }
            let mut found = Self { library, driver, destroy, query, card: None, processor: None };
            let mut adapters = 0;
            count(driver, &mut adapters);
            // Satu kartu muncul beberapa kali, sekali untuk tiap colokan monitornya.
            for adapter in 0..adapters {
                let Some(reading) = found.read_from(adapter) else { continue };
                if reading.get(Sensor::Cpu).is_some() {
                    found.processor.get_or_insert(adapter);
                } else if reading.get(Sensor::Edge).is_some() {
                    found.card.get_or_insert(adapter);
                }
            }
            if found.card.is_none() && found.processor.is_none() {
                // `library` dilepas oleh pemanggil.
                (found.destroy)(found.driver);
                std::mem::forget(found);
                return None;
            }
            Some(found)
        }
    }

    fn read_from(&self, adapter: i32) -> Option<Box<Reading>> {
        let mut reading = Box::new(Reading::EMPTY);
        (unsafe { (self.query)(self.driver, adapter, &mut *reading) } == 0).then_some(reading)
    }

    /// Nilai semua sensor di [`VARS`], menurut urutannya.
    pub fn read(&self) -> [Option<i32>; VARS.len()] {
        let processor = self.processor.and_then(|at| self.read_from(at));
        let card = self.card.and_then(|at| self.read_from(at));
        VARS.map(|(_, sensor)| {
            let from = if sensor == Sensor::Cpu {
                &processor
            } else {
                card.as_ref().map_or(&processor, |_| &card)
            };
            from.as_ref()?.get(sensor)
        })
    }
}

impl Drop for Sensors {
    fn drop(&mut self) {
        unsafe {
            (self.destroy)(self.driver);
            let _ = FreeLibrary(self.library);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    #[ignore = "butuh driver AMD"]
    fn suhu_sekarang() {
        let begin = std::time::Instant::now();
        let sensors = Sensors::open().unwrap();
        println!("dibuka {:?}", begin.elapsed());
        let begin = std::time::Instant::now();
        let read = sensors.read();
        println!("dibaca {:?}", begin.elapsed());
        for ((name, _), value) in VARS.iter().zip(read) {
            println!("{name} {value:?}");
        }
        assert!(read[0].is_some_and(|t| (15..110).contains(&t)));
    }
}

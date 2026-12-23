use std::{
    fs::{File, OpenOptions},
    io::Write,
    path::Path,
    sync::{Mutex, OnceLock},
};

const MAX_BYTES: u64 = 256 * 1024;
static FILE: OnceLock<Mutex<File>> = OnceLock::new();

pub fn init(dir: &Path) {
    let path = dir.join("rusdi-deck.log");
    if path.metadata().is_ok_and(|m| m.len() > MAX_BYTES) {
        let _ = std::fs::rename(&path, dir.join("rusdi-deck.log.old"));
    }
    if let Ok(file) = OpenOptions::new().create(true).append(true).open(path) {
        let _ = FILE.set(Mutex::new(file));
    }
}

pub fn write(text: std::fmt::Arguments) {
    if let Some(file) = FILE.get() {
        let t = unsafe { windows::Win32::System::SystemInformation::GetLocalTime() };
        let _ = writeln!(
            file.lock().unwrap(),
            "{:04}-{:02}-{:02} {:02}:{:02}:{:02} {text}",
            t.wYear,
            t.wMonth,
            t.wDay,
            t.wHour,
            t.wMinute,
            t.wSecond
        );
    }
}

#[macro_export]
macro_rules! log {
    ($($arg:tt)*) => { $crate::log::write(format_args!($($arg)*)) };
}
